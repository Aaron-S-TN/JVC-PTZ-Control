import Foundation

/// Three modes that run without the window, from Terminal:
///   --check <camera IP> [port] [tcp|udp|viscaOverIP]   reads a camera's settings and changes nothing
///   --drive <port> [tcp|udp|viscaOverIP]               uses every control on the pretend camera on this Mac
///   --video [camera IP...]                             lists NDI sources, and receives each one for a few seconds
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
}
