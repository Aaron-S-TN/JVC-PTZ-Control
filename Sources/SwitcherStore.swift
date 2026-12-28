import Foundation

/// How to reach the ATEM switcher, and which of its inputs each camera is plugged into.
struct SwitcherConfig: Codable, Equatable {
    var host = ""
    /// The switcher input for CAM1 to CAM5. 0 means the camera isn't on the switcher.
    var inputs = Array(repeating: 0, count: ControllerStore.channelCount)
    /// False for keys that go straight to air, like the switcher's own in Cut Bus mode. True for a
    /// program row, a preview row and the rest.
    var showsPreview = false

    var isSetUp: Bool { !host.isEmpty }
}

/// The switcher panel: what each key does, and what its screen says. Everything here runs on the main queue.
///
/// Keys only send messages. Their lights wait for the switcher to report the change, so a light never
/// claims something that didn't happen.
final class SwitcherStore: ObservableObject {
    @Published private(set) var config: SwitcherConfig
    @Published private(set) var status = SwitcherLink.Status.connecting
    /// nil until the switcher has said what it's doing.
    @Published private(set) var state: SwitcherState?
    @Published private(set) var notice: String?
    /// Whether the keys that go straight to air use the AUTO transition or cut.
    @Published private(set) var usesAuto: Bool
    /// The source to go to when the current transition ends.
    @Published private(set) var waiting: Int?
    /// The person's choice to see the panel, which only counts once a switcher is set up.
    @Published private(set) var wantsPanel: Bool

    private let defaults: UserDefaults?
    private let port: Int
    private var link: SwitcherLink?
    private var clock: DispatchSourceTimer?
    private var noticeTimer: DispatchWorkItem?
    /// Set from sending AUTO until the switcher reports the transition.
    private var starting: DispatchWorkItem?
    private var waitingSince = Date.distantPast

    /// Pass nil for `defaults` to keep nothing between launches (used by the tests).
    init(defaults: UserDefaults? = .standard, port: Int = Atem.port) {
        self.defaults = defaults
        self.port = port
        var config = SwitcherConfig()
        if let text = defaults?.string(forKey: "switcher"), let data = text.data(using: .utf8),
           let saved = try? JSONDecoder().decode(SwitcherConfig.self, from: data),
           saved.inputs.count == config.inputs.count {
            config = saved
        }
        self.config = config
        wantsPanel = defaults?.object(forKey: "switcherPanel") as? Bool ?? true
        usesAuto = defaults?.object(forKey: "switcherUsesAuto") as? Bool ?? true
    }

    var isConnected: Bool { state != nil }
    var showsPanel: Bool { config.isSetUp && wantsPanel }

    // MARK: Connecting

    func start() {
        guard clock == nil else { return }
        connect()
        // The switcher doesn't keep sending the recording and streaming times, so ask for them.
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.schedule(deadline: .now() + 1, repeating: 1)
        clock.setEventHandler { [weak self] in self?.askTimes() }
        clock.resume()
        self.clock = clock
    }

    func apply(_ newConfig: SwitcherConfig) {
        let isNewHost = newConfig.host != config.host
        config = newConfig
        if let data = try? JSONEncoder().encode(newConfig), let text = String(data: data, encoding: .utf8) {
            defaults?.set(text, forKey: "switcher")
        }
        if isNewHost { connect() }
    }

    private func connect() {
        link?.close()
        link = nil
        forget()
        status = .connecting
        guard config.isSetUp else { return }
        let link = SwitcherLink(host: config.host, port: port)
        self.link = link
        link.onStatus = { [weak self] status in
            self?.status = status
            if status != .connected { self?.forget() }
        }
        link.onState = { [weak self] state in
            guard let self = self else { return }
            let changedProgram = state.program != self.state?.program
            self.state = state
            if state.inTransition || changedProgram { self.endStarting() }
            self.takeWaiting()
        }
        link.open()
    }

    /// Old lights would be worse than none, and a late switch would be a surprise.
    private func forget() {
        state = nil
        waiting = nil
        endStarting()
    }

    func setPanel(_ on: Bool) {
        wantsPanel = on
        defaults?.set(on, forKey: "switcherPanel")
    }

    private func askTimes() {
        if let recording = state?.recording, recording.activity != .off { link?.send(Atem.askRecordingTime) }
        if let streaming = state?.streaming, streaming.activity != .off { link?.send(Atem.askStreamingTime) }
    }

    // MARK: Lights

    /// Whether a camera is live, or next. nil when it's neither, or when the switcher can't say.
    func tally(camera index: Int) -> SwitcherState.Tally? {
        guard config.inputs.indices.contains(index), config.inputs[index] != 0 else { return nil }
        let tally = state?.tallies[config.inputs[index]]
        // Without a preview row, "next" is only what was live before.
        return tally == .next && !config.showsPreview ? nil : tally
    }

    // MARK: Straight to air

    func setUsesAuto(_ on: Bool) {
        usesAuto = on
        defaults?.set(on, forKey: "switcherUsesAuto")
    }

    /// Goes straight to a source, at once or with the AUTO transition.
    func take(_ source: Int) {
        guard let state = state else { return }
        waiting = nil
        guard usesAuto else {
            link?.send(Atem.program(source))
            return
        }
        // The switcher does one transition at a time, so go there after this one.
        guard !state.inTransition && starting == nil else {
            waiting = source
            waitingSince = Date()
            return
        }
        guard source != state.program else { return }
        if !state.layers.contains(.background) { link?.send(Atem.layers(.background)) }
        link?.send(Atem.preview(source))
        link?.send(Atem.auto)
        let starting = DispatchWorkItem { [weak self] in
            self?.starting = nil
            self?.takeWaiting()
        }
        self.starting = starting
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: starting)
    }

    private func endStarting() {
        starting?.cancel()
        starting = nil
    }

    private func takeWaiting() {
        guard let source = waiting, let state = state, !state.inTransition, starting == nil else { return }
        waiting = nil
        // Someone may have stopped a transition halfway with the T-bar. Don't switch long after the click.
        if Date().timeIntervalSince(waitingSince) < 10 { take(source) }
    }

    // MARK: Program and preview

    /// Puts a source straight on air.
    func setProgram(_ source: Int) { link?.send(Atem.program(source)) }
    func setPreview(_ source: Int) { link?.send(Atem.preview(source)) }
    func cut() { link?.send(Atem.cut) }
    func auto() { link?.send(Atem.auto) }
    func fadeToBlack() { link?.send(Atem.fadeToBlack) }

    // MARK: Transitions and keys

    func setStyle(_ style: TransitionStyle) { link?.send(Atem.style(style)) }

    func setRate(_ frames: Int) {
        guard let style = state?.style else { return }
        link?.send(Atem.rate(frames, of: style))
    }

    func toggleLayer(_ layer: TransitionLayers) {
        guard let layers = state?.layers else { return }
        let new = layers.symmetricDifference(layer)
        guard !new.isEmpty else {
            show("CUT and AUTO need at least one")
            return
        }
        link?.send(Atem.layers(new))
    }

    func toggleKey() {
        guard let key = state?.key else { return }
        link?.send(Atem.key(!key.isOnAir))
    }

    func toggleDownstreamKey() {
        guard let key = state?.downstreamKey, !key.isFading else { return }
        link?.send(Atem.downstreamKey(!key.isOnAir))
    }

    // MARK: Recording and streaming

    func toggleRecording() {
        guard let recording = state?.recording else { return }
        link?.send(Atem.record(recording.activity == .off))
    }

    func toggleStreaming() {
        guard let streaming = state?.streaming else { return }
        link?.send(Atem.stream(streaming.activity == .off))
    }

    // MARK: The screen

    func show(_ text: String) {
        noticeTimer?.cancel()
        notice = text
        let timer = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timer)
    }
}
