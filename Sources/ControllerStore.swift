import Foundation

/// What the app knows about one camera. nil means the camera hasn't said yet.
struct CameraState: Equatable {
    var status = CameraLink.Status.connecting
    var autoFocus: Bool?
    var exposure: ExposureMode?
    var whiteBalance: WhiteBalanceMode?
    var compensationOn: Bool?
    var zoom: Int?
    var menuOpen = false
    var values: [Parameter: Int] = [:]

    var isConnected: Bool { status == .connected }
}

/// The controller itself: which camera is selected, what each key does, and what the screen says.
/// Everything here runs on the main queue.
final class ControllerStore: ObservableObject {
    static let channelCount = 5
    static let speeds = 1...7

    @Published private(set) var channels: [ChannelConfig]
    @Published private(set) var cameras: [CameraState]
    @Published private(set) var selected: Int
    @Published private(set) var speed: Int
    @Published private(set) var tenPresets: Bool
    @Published private(set) var firstPreset: Int
    @Published private(set) var notice: String?
    /// True after RESET, while the next preset key clears instead of recalling.
    @Published private(set) var clearing = false
    /// True while the camera follows the mouse.
    @Published private(set) var mouseControlOn = false
    /// True while the cameras' live video is showing above the controls.
    @Published private(set) var advancedView: Bool
    @Published var showingSetup = false { didSet { updateVideo() } }

    let video = VideoStore()
    let switcher: SwitcherStore
    let cameraIP = CameraIPStore()

    private let defaults: UserDefaults?
    private var links: [CameraLink?] = Array(repeating: nil, count: channelCount)
    private var refreshing = Array(repeating: false, count: channelCount)
    private var refreshAgain = Array(repeating: false, count: channelCount)
    private var active: Set<Motion> = []
    /// Movements whose control must return to center before it works again (after switching
    /// cameras, say).
    private var blocked: Set<Motion> = []
    private var focusPosition = 0.0
    private var switchingToManual = false
    private var recentChanges: [String: Date] = [:]
    private var noticeTimer: DispatchWorkItem?
    private var clearingTimer: DispatchWorkItem?
    private var pollTimer: DispatchSourceTimer?
    private var pollCount = 0
    private lazy var mouse = MouseControl(
        onMove: { [weak self] x, y in self?.joystick(x: x, y: y) },
        onEnd: { [weak self] in self?.endMouseControl() })

    /// Pass nil for `defaults` to keep nothing between launches (used by the tests).
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        switcher = SwitcherStore(defaults: defaults)
        var channels: [ChannelConfig] = []
        if let text = defaults?.string(forKey: "channels"), let data = text.data(using: .utf8) {
            channels = (try? JSONDecoder().decode([ChannelConfig].self, from: data)) ?? []
        }
        while channels.count < ControllerStore.channelCount { channels.append(ChannelConfig()) }
        self.channels = Array(channels.prefix(ControllerStore.channelCount))
        cameras = Array(repeating: CameraState(), count: ControllerStore.channelCount)
        selected = min(max(defaults?.integer(forKey: "selected") ?? 0, 0), ControllerStore.channelCount - 1)
        let savedSpeed = defaults?.integer(forKey: "speed") ?? 0
        speed = ControllerStore.speeds.contains(savedSpeed) ? savedSpeed : 4
        tenPresets = defaults?.bool(forKey: "tenPresets") ?? false
        let hasFirstPreset = defaults?.object(forKey: "firstPreset") != nil
        firstPreset = hasFirstPreset ? min(max(defaults?.integer(forKey: "firstPreset") ?? 1, 0), 1) : 1
        advancedView = defaults?.bool(forKey: "advancedView") ?? false
        cameraIP.onMove = { [weak self] in self?.moveKeys($0) ?? [] }
    }

    var channel: ChannelConfig { channels[selected] }
    var camera: CameraState { cameras[selected] }
    var isConnected: Bool { channel.isSetUp && camera.isConnected }
    private var link: CameraLink? { links[selected] }

    // MARK: Starting and stopping

    func start() {
        guard pollTimer == nil else { return }
        for index in channels.indices where links[index] == nil { connect(index) }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        pollTimer = timer
        updateVideo()
        switcher.start()
    }

    func apply(channels newChannels: [ChannelConfig], tenPresets: Bool, firstPreset: Int) {
        releaseControls()
        endClearing()
        let old = channels
        channels = newChannels
        self.tenPresets = tenPresets
        self.firstPreset = firstPreset
        if let data = try? JSONEncoder().encode(newChannels), let text = String(data: data, encoding: .utf8) {
            defaults?.set(text, forKey: "channels")
        }
        defaults?.set(tenPresets, forKey: "tenPresets")
        defaults?.set(firstPreset, forKey: "firstPreset")
        for index in channels.indices where channels[index] != old[index] { connect(index) }
        updateVideo()
    }

    // MARK: Camera addresses

    private func keys(at host: String?) -> [Int] {
        guard let host = host, !host.isEmpty else { return [] }
        return channels.indices.filter { channels[$0].host == host }
    }

    /// The CAM keys that control the camera at an address, for the camera IP screen.
    func keyNames(at host: String?) -> String {
        keys(at: host).map { "CAM\($0 + 1)" }.joined(separator: ", ")
    }

    func isLive(at host: String?) -> Bool {
        keys(at: host).contains { switcher.tally(camera: $0) == .live }
    }

    /// Puts a camera found on the network under a CAM key.
    func use(_ host: String, for index: Int) {
        guard channels.indices.contains(index), channels[index].host != host else { return }
        var channels = self.channels
        channels[index].host = host
        // A picture chosen for the key's last camera would now be of the wrong one.
        channels[index].videoName = ""
        apply(channels: channels, tenPresets: tenPresets, firstPreset: firstPreset)
    }

    /// Follows cameras to their new addresses. Says which keys changed.
    private func moveKeys(_ moves: [String: String]) -> [String] {
        var channels = self.channels
        var changes: [String] = []
        for index in channels.indices {
            guard let new = moves[channels[index].host] else { continue }
            channels[index].host = new
            changes.append("CAM\(index + 1) now uses \(new).")
        }
        if !changes.isEmpty { apply(channels: channels, tenPresets: tenPresets, firstPreset: firstPreset) }
        return changes
    }

    // MARK: Connecting

    private func connect(_ index: Int) {
        links[index]?.close()
        links[index] = nil
        cameras[index] = CameraState()
        refreshing[index] = false
        guard channels[index].isSetUp else { return }
        let link = CameraLink(config: channels[index])
        links[index] = link
        link.onStatus = { [weak self, weak link] status in
            guard let self = self, self.links[index] === link else { return }
            if status != .connected && index == self.selected { self.releaseControls() }
            self.update(index) { camera in
                // Forget old readings, since the camera may come back with others.
                if status != .connected { camera = CameraState() }
                camera.status = status
            }
            if status == .connected { self.refresh(index) }
        }
        link.open()
    }

    private func update(_ index: Int, _ change: (inout CameraState) -> Void) {
        var camera = cameras[index]
        change(&camera)
        if camera != cameras[index] { cameras[index] = camera }
    }

    // MARK: Selecting a camera

    func select(_ index: Int) {
        guard channels.indices.contains(index), index != selected else { return }
        releaseControls()
        endClearing()
        recentChanges = [:]
        selected = index
        defaults?.set(index, forKey: "selected")
        updateVideo()
        refresh(index)
    }

    func setAdvancedView(_ on: Bool) {
        advancedView = on
        defaults?.set(on, forKey: "advancedView")
        updateVideo()
    }

    /// Camera Setup lists the NDI sources too, so look for them there even in the basic view.
    private func updateVideo() {
        video.update(channels: channels, selected: selected,
                     searching: advancedView || showingSetup, showing: advancedView)
    }

    func setSpeed(_ value: Int) {
        speed = min(max(value, ControllerStore.speeds.lowerBound), ControllerStore.speeds.upperBound)
        defaults?.set(speed, forKey: "speed")
    }

    // MARK: Moving

    /// Joystick position, from -1 to 1 on each axis. Right and up are positive.
    func joystick(x: Double, y: Double) {
        guard begin(.panTilt, isMoving: x != 0 || y != 0) else { return }
        let share = Double(speed) / Double(ControllerStore.speeds.upperBound)
        let pan = ControllerStore.scaled(x, top: Double(Visca.maxPanSpeed) * share)
        let tilt = ControllerStore.scaled(y, top: Double(Visca.maxTiltSpeed) * share)
        link?.move(.panTilt, pan == 0 && tilt == 0 ? nil : Visca.panTilt(pan: pan, tilt: tilt))
    }

    /// Zoom key position, from -1 (WIDE) to 1 (TELE).
    func zoom(_ position: Double) {
        guard begin(.zoom, isMoving: position != 0) else { return }
        let value = ControllerStore.scaled(position, top: Double(speed) + 1)
        link?.move(.zoom, value == 0 ? nil : Visca.zoom(value))
    }

    /// Focus control position, from -1 (near) to 1 (far). Like the knob on the RM-LP5G,
    /// using it switches the camera to manual focus.
    func focus(_ position: Double) {
        focusPosition = position
        guard begin(.focus, isMoving: position != 0), !switchingToManual else { return }
        if camera.autoFocus != false {
            // The camera ignores focus movement in auto, so wait for it to switch first.
            switchingToManual = true
            setAutoFocus(false) { [weak self] in
                guard let self = self else { return }
                self.switchingToManual = false
                if self.active.contains(.focus) { self.focus(self.focusPosition) }
            }
            return
        }
        let value = ControllerStore.scaled(position, top: Double(speed) + 1)
        link?.move(.focus, value == 0 ? nil : Visca.focus(value))
    }

    /// Slow near the center and faster toward the edge, with a small dead spot in the middle.
    static func scaled(_ position: Double, top: Double) -> Int {
        let deadZone = 0.1
        let amount = min(abs(position), 1)
        guard amount > deadZone else { return 0 }
        let travel = (amount - deadZone) / (1 - deadZone)
        let value = max(1, Int((1 + (max(top, 1) - 1) * pow(travel, 1.5)).rounded()))
        return position > 0 ? value : -value
    }

    /// False when the control is centered (after stopping the movement) or isn't allowed to move.
    private func begin(_ motion: Motion, isMoving: Bool) -> Bool {
        guard isMoving else {
            blocked.remove(motion)
            active.remove(motion)
            link?.move(motion, nil)
            return false
        }
        guard isConnected, !blocked.contains(motion), !(motion == .panTilt && camera.menuOpen) else { return false }
        active.insert(motion)
        return true
    }

    /// Stops everything, and ignores controls that are still held until they return to center.
    func releaseControls() {
        blocked.formUnion(active)
        active = []
        link?.stopAll()
        endMouseControl()
    }

    // MARK: Mouse control

    func toggleMouseControl() {
        guard !mouseControlOn else {
            endMouseControl()
            return
        }
        guard isConnected, !camera.menuOpen else { return }
        mouseControlOn = true
        mouse.start()
    }

    private func endMouseControl() {
        guard mouseControlOn else { return }
        mouseControlOn = false
        mouse.stop()
    }

    func goHome() {
        command(Visca.home, notice: "Moving to home position")
    }

    // MARK: Focus

    func toggleAutoFocus() {
        setAutoFocus(!(camera.autoFocus ?? false))
    }

    private func setAutoFocus(_ on: Bool, then done: (() -> Void)? = nil) {
        guard isConnected else {
            done?()
            return
        }
        remember("autoFocus")
        update(selected) { $0.autoFocus = on }
        command(Visca.autoFocus(on), notice: on ? "Focus: Auto" : "Focus: Manual", then: done)
    }

    func onePushFocus() {
        command(Visca.onePushFocus, notice: "Focusing once")
    }

    // MARK: Exposure, white balance and knobs

    func setExposure(_ mode: ExposureMode) {
        guard isConnected else { return }
        remember("exposure")
        update(selected) { $0.exposure = mode }
        command(Visca.exposureMode(mode), notice: "Exposure: \(mode.title)")
        refresh(selected)
    }

    func setWhiteBalance(_ mode: WhiteBalanceMode) {
        guard isConnected else { return }
        remember("whiteBalance")
        update(selected) { $0.whiteBalance = mode }
        command(Visca.whiteBalance(mode), notice: "White balance: \(mode.title)")
        refresh(selected)
    }

    func onePushWhiteBalance() {
        command(Visca.onePushWhiteBalance, notice: "Setting white balance")
    }

    func adjust(_ parameter: Parameter, by change: Int) {
        guard isConnected, let link = link, let old = camera.values[parameter] else { return }
        let new = min(max(old + change, parameter.range.lowerBound), parameter.range.upperBound)
        guard new != old else { return }
        let index = selected
        remember(parameter.title)
        update(index) { $0.values[parameter] = new }

        if parameter == .exposureCompensation && camera.compensationOn != true {
            update(index) { $0.compensationOn = true }
            link.send(Visca.exposureCompensation(true))
        }
        for message in parameter.messages(from: old, to: new) {
            // Only the newest value matters, but every up or down step counts.
            link.send(message, key: parameter.changesInSteps ? nil : parameter.title) { [weak self, weak link] reply in
                guard let self = self, self.links[index] === link, case .refused = reply else { return }
                self.recentChanges[parameter.title] = nil
                self.show("The camera didn't accept \(parameter.title) in this mode")
            }
        }
    }

    // MARK: Presets

    var presetCount: Int { tenPresets ? 10 : 5 }

    func pressPreset(_ key: Int) {
        guard (1...presetCount).contains(key), isConnected else { return }
        let number = key - 1 + firstPreset
        if clearing {
            endClearing()
            command(Visca.clearPreset(number), notice: "Preset \(key) cleared")
        } else {
            command(Visca.recallPreset(number), notice: "Show Preset \(key)")
        }
    }

    func holdPreset(_ key: Int) {
        guard (1...presetCount).contains(key), isConnected else { return }
        endClearing()
        command(Visca.savePreset(key - 1 + firstPreset), notice: "Set Preset \(key)")
    }

    func toggleClearing() {
        guard !clearing else {
            endClearing()
            return
        }
        guard isConnected else { return }
        clearing = true
        // Don't leave the preset keys armed to clear.
        let timer = DispatchWorkItem { [weak self] in self?.endClearing() }
        clearingTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timer)
    }

    private func endClearing() {
        clearingTimer?.cancel()
        if clearing { clearing = false }
    }

    // MARK: Camera menu

    func toggleMenu() {
        guard isConnected else { return }
        releaseControls()
        let open = !camera.menuOpen
        remember("menu")
        update(selected) { $0.menuOpen = open }
        command(Visca.menu(open), notice: open ? "Camera menu opened" : "Camera menu closed")
    }

    func menuMove(_ direction: Direction) {
        guard isConnected, camera.menuOpen, let link = link else { return }
        link.send(Visca.menuMove(direction))
        // The same message moves the camera when no menu is open, so always follow it with
        // a stop in case the camera has closed its menu without the app knowing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak link] in
            link?.send(Motion.panTilt.stop, key: "menuStop")
        }
    }

    func menuEnter() {
        guard camera.menuOpen else { return }
        command(Visca.menuEnter, notice: nil)
    }

    func menuBack() {
        guard camera.menuOpen else { return }
        command(Visca.menuBack, notice: nil)
    }

    // MARK: The screen

    private func command(_ message: ViscaMessage, notice: String?, then done: (() -> Void)? = nil) {
        guard isConnected, let link = link else {
            done?()
            return
        }
        if let notice = notice { show(notice) }
        link.send(message) { [weak self, weak link] reply in
            defer { done?() }
            guard let self = self, self.link === link else { return }
            switch reply {
            case .refused(0x03): self.show("The camera was busy. Try again.")
            case .refused: self.show("The camera didn't accept that")
            case .noAnswer: self.show("The camera didn't answer. Try again.")
            case .accepted, .value: break
            }
        }
    }

    private func show(_ text: String) {
        noticeTimer?.cancel()
        notice = text
        let timer = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timer)
    }

    // MARK: Keeping up with the camera

    /// Someone may also be using the RM-LP5G or the camera's remote, so keep asking.
    private func poll() {
        pollCount += 1
        if pollCount % 2 == 0 { refresh(selected) }
        if pollCount % 5 == 0 {
            for index in channels.indices where index != selected { links[index]?.send(Visca.askPower) }
        }
    }

    /// Notes that the person just changed something, so an older answer doesn't undo it on screen.
    private func remember(_ key: String) {
        recentChanges[key] = Date()
    }

    private func ask(_ index: Int, _ link: CameraLink, _ message: ViscaMessage, key: String,
                     _ apply: @escaping (inout CameraState, Int) -> Void) {
        link.send(message) { [weak self, weak link] reply in
            guard let self = self, self.links[index] === link, case .value(let answer) = reply else { return }
            if index == self.selected, let changed = self.recentChanges[key],
               Date().timeIntervalSince(changed) < 1.5 { return }
            self.update(index) { apply(&$0, Visca.number(answer)) }
        }
    }

    private func refresh(_ index: Int) {
        guard let link = links[index], link.isReady else { return }
        guard !refreshing[index] else {
            refreshAgain[index] = true
            return
        }
        refreshing[index] = true
        refreshAgain[index] = false
        ask(index, link, Visca.askFocusMode, key: "autoFocus") { $0.autoFocus = $1 == 2 }
        ask(index, link, Visca.askMenu, key: "menu") { [weak self] camera, answer in
            // If someone opened the menu elsewhere, stop: a control still held here can no longer
            // move the camera, so it couldn't stop it either.
            if answer == 2 && !camera.menuOpen && index == self?.selected { self?.releaseControls() }
            camera.menuOpen = answer == 2
        }
        ask(index, link, Visca.askZoom, key: "zoom") { $0.zoom = $1 }
        ask(index, link, Visca.askWhiteBalance, key: "whiteBalance") {
            $0.whiteBalance = WhiteBalanceMode(rawValue: UInt8(clamping: $1))
        }
        ask(index, link, Visca.askExposureMode, key: "exposure") {
            $0.exposure = ExposureMode(rawValue: UInt8(clamping: $1))
        }
        // By the time this one is answered, the modes are known, and they decide which values to ask for.
        link.send(Visca.askExposureCompensation) { [weak self, weak link] reply in
            guard let self = self, let link = link, self.links[index] === link else { return }
            if case .value(let answer) = reply {
                self.update(index) { $0.compensationOn = Visca.number(answer) == 2 }
            }
            self.refreshValues(index, link)
        }
    }

    private func refreshValues(_ index: Int, _ link: CameraLink) {
        var wanted = (cameras[index].exposure?.knobs ?? []).compactMap { $0 }
        if cameras[index].whiteBalance == .manual { wanted += [.redGain, .blueGain] }
        for parameter in wanted {
            ask(index, link, parameter.question, key: parameter.title) { $0.values[parameter] = $1 }
        }
        link.send(Visca.askPower) { [weak self, weak link] _ in
            guard let self = self, self.links[index] === link else { return }
            self.refreshing[index] = false
            if self.refreshAgain[index] { self.refresh(index) }
        }
    }
}
