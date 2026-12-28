import Foundation

/// Modes that run without the window, from Terminal:
///   --check <camera IP> [port] [tcp|udp|viscaOverIP]   reads a camera's settings and changes nothing
///   --drive <port> [tcp|udp|viscaOverIP]               uses every control on the pretend camera on this Mac
///   --video [camera IP...]                             lists NDI sources, and receives each one for a few seconds
///   --switcher <switcher IP> [port]                    reads what an ATEM switcher is doing and changes nothing
///   --drive-switcher <port>                            uses every switcher key on the pretend switcher on this Mac
///   --find-cameras                                     lists the cameras on the network and changes nothing
///   --drive-camera-ip                                  changes the addresses of the pretend cameras on this Mac
enum CommandLineTools {
    static func run(_ arguments: [String]) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        if let index = arguments.firstIndex(of: "--check") {
            return check(Array(arguments[(index + 1)...]))
        }
        if let index = arguments.firstIndex(of: "--drive") {
            return drive(Array(arguments[(index + 1)...]))
        }
        if let index = arguments.firstIndex(of: "--video") {
            return video(Array(arguments[(index + 1)...]))
        }
        if let index = arguments.firstIndex(of: "--switcher") {
            return switcher(Array(arguments[(index + 1)...]))
        }
        if let index = arguments.firstIndex(of: "--drive-switcher") {
            return driveSwitcher(Array(arguments[(index + 1)...]))
        }
        if arguments.contains("--find-cameras") { return findCameras() }
        if arguments.contains("--drive-camera-ip") { return driveCameraIP() }
        return 2
    }

    private static func wait(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private static func connect(_ config: ChannelConfig) -> ControllerStore? {
        let store = ControllerStore(defaults: nil)
        var channels = store.channels
        channels[0] = config
        store.apply(channels: channels, tenPresets: true, firstPreset: 1)
        store.start()
        for _ in 0..<80 {
            wait(0.1)
            if store.isConnected && store.camera.exposure != nil { break }
            if case .unreachable = store.camera.status { break }
        }
        if case .unreachable(let reason) = store.camera.status { print("Not connected: \(reason)") }
        guard store.isConnected else {
            print("No answer from \(config.host) port \(config.port) (\(config.transport.title)).")
            return nil
        }
        wait(1.5)
        return store
    }

    private static func describe(_ store: ControllerStore) {
        let camera = store.camera
        print("focus: \(camera.autoFocus.map { $0 ? "Auto" : "Manual" } ?? "no answer")")
        print("exposure: \(camera.exposure?.title ?? "no answer")")
        print("white balance: \(camera.whiteBalance?.title ?? "no answer")")
        print("menu: \(camera.menuOpen ? "open" : "closed")")
        print("zoom: \(camera.zoom.map { String($0) } ?? "no answer")")
        for parameter in Parameter.allCases {
            if let value = camera.values[parameter] { print("\(parameter.title): \(parameter.text(value)) [\(value)]") }
        }
    }

    private static func check(_ arguments: [String]) -> Int32 {
        guard let host = arguments.first, ChannelConfig.isValidHost(host) else {
            print("Usage: --check <camera IP> [port] [tcp|udp|viscaOverIP]")
            return 2
        }
        var config = ChannelConfig()
        config.host = host
        config.transport = arguments.compactMap { Transport(rawValue: $0) }.first ?? .tcp
        config.port = arguments.dropFirst().compactMap { Int($0) }.first ?? config.transport.defaultPort
        guard let store = connect(config) else { return 1 }
        print("connected: \(config.host) port \(config.port) (\(config.transport.title))")
        describe(store)
        return 0
    }

    private static func video(_ arguments: [String]) -> Int32 {
        guard let library = NDILibrary.shared else {
            print("No NDI library on this Mac. Install NDI Tools from https://ndi.video/tools/.")
            return 1
        }
        print("library: \(library.path)")
        guard let finder = library.makeFinder(addresses: arguments.filter(ChannelConfig.isValidHost)) else { return 1 }
        wait(6)
        let sources = library.sources(finder)
        print("sources: \(sources.count)")
        for source in sources {
            print("source: \(source.name) at \(source.address)")
            for fullQuality in [false, true] {
                let feed = VideoFeed(source: source, fullQuality: fullQuality, library: library)
                feed.start()
                wait(4)
                let (frames, size) = feed.progress
                feed.stop()
                wait(0.5)
                print("    \(fullQuality ? "full" : "small"): \(frames) pictures, \(Int(size.width))x\(Int(size.height))")
            }
        }
        library.destroyFinder(finder)
        return sources.isEmpty ? 1 : 0
    }

    /// Always uses this Mac's own address, so it can't move a real camera or change its presets.
    private static func drive(_ arguments: [String]) -> Int32 {
        guard let port = arguments.compactMap({ Int($0) }).first else {
            print("Usage: --drive <port> [tcp|udp|viscaOverIP]")
            return 2
        }
        var config = ChannelConfig()
        config.host = "127.0.0.1"
        config.port = port
        config.transport = arguments.compactMap { Transport(rawValue: $0) }.first ?? .tcp
        guard let store = connect(config) else { return 1 }

        func step(_ name: String, _ action: () -> Void) {
            print("step: \(name)")
            action()
            wait(0.25)
        }

        store.setSpeed(7)
        step("joystick right") { store.joystick(x: 1, y: 0) }
        step("joystick up and left") { store.joystick(x: -1, y: 1) }
        step("joystick center") { store.joystick(x: 0, y: 0) }
        store.setSpeed(1)
        step("joystick down, lowest speed") { store.joystick(x: 0, y: -1) }
        step("joystick center") { store.joystick(x: 0, y: 0) }
        store.setSpeed(7)
        step("zoom tele") { store.zoom(1) }
        step("zoom release") { store.zoom(0) }
        step("zoom wide, light press") { store.zoom(-0.2) }
        step("zoom release") { store.zoom(0) }
        step("focus near") { store.focus(-1) }
        step("focus release") { store.focus(0) }
        step("auto focus on") { store.toggleAutoFocus() }
        step("one push focus") { store.onePushFocus() }
        step("save preset 1") { store.holdPreset(1) }
        step("recall preset 1") { store.pressPreset(1) }
        step("clear preset 10") {
            store.toggleClearing()
            store.pressPreset(10)
        }
        step("recall preset 10") { store.pressPreset(10) }
        step("exposure manual") { store.setExposure(.manual) }
        wait(1.5)
        step("shutter up") { store.adjust(.shutter, by: 1) }
        step("iris down") { store.adjust(.iris, by: -1) }
        step("gain up 2") { store.adjust(.gain, by: 2) }
        step("exposure bright") { store.setExposure(.bright) }
        wait(1.5)
        step("bright down 3") { store.adjust(.bright, by: -3) }
        step("exposure auto") { store.setExposure(.auto) }
        wait(1.5)
        step("compensation up") { store.adjust(.exposureCompensation, by: 1) }
        step("white balance manual") { store.setWhiteBalance(.manual) }
        wait(1.5)
        step("red up 5") { store.adjust(.redGain, by: 5) }
        step("blue down 5") { store.adjust(.blueGain, by: -5) }
        step("white balance one push") { store.setWhiteBalance(.onePush) }
        step("set white balance") { store.onePushWhiteBalance() }
        step("menu open") { store.toggleMenu() }
        step("joystick is ignored while the menu is open") { store.joystick(x: 1, y: 0) }
        step("joystick center") { store.joystick(x: 0, y: 0) }
        for direction in Direction.allCases { step("menu \(direction)") { store.menuMove(direction) } }
        step("menu enter") { store.menuEnter() }
        step("menu back") { store.menuBack() }
        step("menu close") { store.toggleMenu() }
        step("home") { store.goHome() }
        step("switch camera while moving") {
            store.joystick(x: 1, y: 0)
            wait(0.2)
            store.select(1)
        }
        step("back to camera 1 with the joystick still held") {
            store.select(0)
            store.joystick(x: 0.9, y: 0)
        }
        step("joystick center") { store.joystick(x: 0, y: 0) }
        wait(4)
        print("final state")
        describe(store)
        return 0
    }

    // MARK: The switcher

    private static func connect(_ store: SwitcherStore, host: String) -> Bool {
        store.apply(SwitcherConfig(host: host, inputs: [1, 2, 3, 4, 0], showsPreview: true))
        store.start()
        for _ in 0..<80 {
            wait(0.1)
            if store.isConnected { return true }
            if case .unreachable = store.status { break }
        }
        if case .unreachable(let reason) = store.status { print("Not connected: \(reason)") }
        return false
    }

    private static func describe(_ state: SwitcherState) {
        print("switcher: \(state.product), protocol \(state.version)")
        print("sources: " + state.sources.map { "\($0.id) \($0.name) [\($0.shortName)]" }.joined(separator: ", "))
        print("live: \(state.name(of: state.program) ?? "no answer")")
        print("next: \(state.name(of: state.preview) ?? "no answer")")
        print("lit: " + state.tallies.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        print("transition: \(state.style?.title ?? "other")")
        for style in state.styles { print("\(style.title) length: \(state.rates[style].map { "\($0) frames" } ?? "no answer")") }
        print("CUT and AUTO change: " + [(TransitionLayers.background, "picture"), (.key1, "key 1")]
            .filter { state.layers.contains($0.0) }.map(\.1).joined(separator: " and "))
        print("key 1: \(state.key.map { $0.isOnAir ? "on" : "off" } ?? "none")")
        print("downstream key 1: \(state.downstreamKey.map { $0.isOnAir ? "on" : "off" } ?? "none")")
        print("black: \(state.isBlack ? "yes" : "no")")
        for (name, output) in [("recording", state.recording), ("streaming", state.streaming)] {
            guard let output = output else {
                print("\(name): none")
                continue
            }
            print("\(name): \(output.activity)" + (output.problem.map { " (\($0))" } ?? ""))
        }
    }

    private static func switcher(_ arguments: [String]) -> Int32 {
        guard let host = arguments.first, ChannelConfig.isValidHost(host) else {
            print("Usage: --switcher <switcher IP> [port]")
            return 2
        }
        let store = SwitcherStore(defaults: nil, port: arguments.dropFirst().compactMap { Int($0) }.first ?? Atem.port)
        guard connect(store, host: host), let state = store.state else { return 1 }
        print("connected: \(host)")
        describe(state)
        return 0
    }

    /// Always uses this Mac's own address, so it can't change what a real switcher is showing.
    private static func driveSwitcher(_ arguments: [String]) -> Int32 {
        guard let port = arguments.compactMap({ Int($0) }).first else {
            print("Usage: --drive-switcher <port>")
            return 2
        }
        let store = SwitcherStore(defaults: nil, port: port)
        guard connect(store, host: "127.0.0.1") else { return 1 }

        func step(_ name: String, _ action: () -> Void) {
            action()
            wait(0.5)
            guard let state = store.state else {
                print("step: \(name): not connected")
                return
            }
            let cameras = (0..<ControllerStore.channelCount).map { index -> String in
                switch store.tally(camera: index) {
                case .live: return "live"
                case .next: return "next"
                case nil: return "-"
                }
            }
            print("step: \(name): live \(state.program ?? -1), next \(state.preview ?? -1), cameras \(cameras.joined(separator: " "))")
        }

        step("connected") {}
        step("preview 3") { store.setPreview(3) }
        step("cut") { store.cut() }
        step("preview black") { store.setPreview(0) }
        step("program 2") { store.setProgram(2) }
        step("preview 4") { store.setPreview(4) }
        for style in TransitionStyle.allCases.reversed() {
            step(style.title) { store.setStyle(style) }
            step("\(style.title) length") { store.setRate(10 + style.rawValue) }
        }
        step("auto") { store.auto() }
        step("next transition: key 1 too") { store.toggleLayer(.key1) }
        step("next transition: key 1 only") { store.toggleLayer(.background) }
        step("next transition: can't be nothing") { store.toggleLayer(.key1) }
        step("next transition: picture too") { store.toggleLayer(.background) }
        step("next transition: picture only") { store.toggleLayer(.key1) }

        store.setUsesAuto(true)
        step("straight to 2") { store.take(2) }
        step("straight to 4, then 3 during the transition") {
            store.take(4)
            store.take(3)
            wait(0.5)
        }
        step("straight to 3, which is already live") { store.take(3) }
        step("next transition: key 1 too, again") { store.toggleLayer(.key1) }
        step("next transition: key 1 only, again") { store.toggleLayer(.background) }
        step("straight to 1, with the picture left out") { store.take(1) }
        store.setUsesAuto(false)
        step("cut straight to 2") { store.take(2) }
        step("cut straight to the still") { store.take(3010) }
        step("cut straight to 4") { store.take(4) }
        step("preview 2") { store.setPreview(2) }

        step("key 1 on") { store.toggleKey() }
        step("key 1 off") { store.toggleKey() }
        step("downstream key on") { store.toggleDownstreamKey() }
        step("fade to black") { store.fadeToBlack() }
        step("fade back") { store.fadeToBlack() }
        step("fade to black again") { store.fadeToBlack() }
        step("record") { store.toggleRecording() }
        step("stream") { store.toggleStreaming() }
        wait(2.5)
        print("recording time: \(store.state?.recording?.time ?? "")")
        print("streaming time: \(store.state?.streaming?.time ?? "")")
        step("stop recording") { store.toggleRecording() }
        print("final state")
        if let state = store.state { describe(state) }

        // The pretend switcher now goes quiet for a while and then comes back.
        var sawLoss = false
        for _ in 0..<150 {
            wait(0.1)
            if !store.isConnected { sawLoss = true }
            if sawLoss && store.isConnected { break }
        }
        print("connection lost: \(sawLoss ? "yes" : "no")")
        print("connected again: \(store.isConnected ? "yes" : "no")")
        return 0
    }

    // MARK: Camera addresses

    private static func finish(_ store: CameraIPStore) {
        repeat { wait(0.1) } while store.isSearching || store.isApplying
    }

    private static func findCameras() -> Int32 {
        let store = CameraIPStore()
        print("networks: " + store.interfaces.map { "\($0.name) \($0.ip)" }.joined(separator: ", "))
        store.search()
        finish(store)
        for camera in store.cameras {
            print("camera: " + [camera.ipText, camera.modeText, camera.netmaskText, camera.gatewayText,
                                camera.macText, camera.modelText, camera.versionText].joined(separator: "  "))
        }
        print(store.status?.text ?? "cameras: \(store.cameras.count)")
        store.close()
        return store.cameras.isEmpty ? 1 : 0
    }

    /// Only touches the pretend cameras. Their MAC addresses start with 02, which a real camera's never does.
    private static func driveCameraIP() -> Int32 {
        let controller = ControllerStore(defaults: nil)
        let store = controller.cameraIP
        store.search()
        finish(store)
        let found = (1...3).compactMap { number in store.cameras.first { $0.mac == "02:00:00:00:00:0\(number)" } }
        guard found.count == 3 else {
            print("Start Tests/fake_ip_camera.py first. \(store.status?.text ?? "")")
            return 1
        }
        var channels = controller.channels
        for index in found.indices { channels[index].host = found[index].ipText }
        controller.apply(channels: channels, tenPresets: false, firstPreset: 1)

        func step(_ name: String, _ action: () -> Void) {
            action()
            wait(0.3)
            finish(store)
            let keys = controller.channels.map { $0.host.isEmpty ? "-" : $0.host }.joined(separator: " ")
            print("step: \(name): \(keys): \(store.status?.text ?? "")")
        }
        /// As the last search found it.
        func camera(_ number: Int) -> FoundCamera {
            store.cameras.first { $0.id == found[number - 1].id } ?? found[number - 1]
        }
        func change(_ camera: FoundCamera, _ edit: (inout NetSettings) -> Void) {
            var settings = camera.currentSettings
            edit(&settings)
            store.apply(settings, to: camera)
        }

        step("found") {}
        step("blink camera 1") { store.toggleBlink(camera(1)) }
        step("blink camera 2 instead") { store.toggleBlink(camera(2)) }
        step("stop blinking") { store.toggleBlink(camera(2)) }
        step("move camera 1") { change(camera(1)) { $0.ip = "192.0.2.21" } }
        step("move camera 3") { change(camera(3)) { $0.ip = "192.0.2.23" } }
        step("move camera 2") { change(camera(2)) { $0.ip = "192.0.2.22" } }
        step("restart camera 2") { store.reboot(camera(2)) }
        step("search") { store.search() }
        step("camera 3 as CAM5") { controller.use(camera(3).ipText, for: 4) }
        step("camera 1 on DHCP") { change(camera(1)) { $0.dhcp = true } }
        step("search again") { store.search() }
        step("blink camera 3") { store.toggleBlink(camera(3)) }
        step("close") { store.close() }
        return 0
    }
}
