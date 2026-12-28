import Foundation
import Network

/// The network connection to the ATEM switcher. Everything here runs on the main queue.
final class SwitcherLink {
    typealias Status = CameraLink.Status

    private static let helloInterval = 1.0
    private static let checkInterval = 0.03

    let host: String
    let port: Int
    var onStatus: ((Status) -> Void)?
    /// Called with everything the switcher has said so far, once that's complete, and after each change.
    var onState: ((SwitcherState) -> Void)?
    private(set) var status = Status.connecting {
        didSet { if status != oldValue { onStatus?(status) } }
    }

    private var connection: NWConnection?
    private var session: AtemSession?
    private var state = SwitcherState()
    private var timer: DispatchSourceTimer?
    private var lastHello: TimeInterval = 0
    private var closed = false

    init(host: String, port: Int = Atem.port) {
        self.host = host
        self.port = port
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Opening and closing

    func open() {
        guard !closed, connection == nil, let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self = self, let connection = connection, self.connection === connection else { return }
            switch state {
            case .ready:
                self.becameReady(connection)
            case .waiting(let error), .failed(let error):
                self.fail(self.explain(error, connection))
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    func close() {
        closed = true
        onStatus = nil
        onState = nil
        tearDown()
    }

    private func becameReady(_ connection: NWConnection) {
        guard session == nil else { return }
        state = SwitcherState()
        session = AtemSession(at: now)
        receive(on: connection)
        sayHello()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + SwitcherLink.checkInterval, repeating: SwitcherLink.checkInterval)
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        self.timer = timer
    }

    private func tearDown() {
        timer?.cancel()
        timer = nil
        session = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func fail(_ reason: String) {
        tearDown()
        status = .unreachable(reason)
        DispatchQueue.main.asyncAfter(deadline: .now() + CameraLink.retryDelay) { [weak self] in self?.open() }
    }

    private func explain(_ error: NWError?, _ connection: NWConnection?) -> String {
        if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied {
            return "macOS is blocking the app. Turn on JVC-PTZ-Control in System Settings > Privacy & Security > Local Network."
        }
        if case .posix(let code)? = error, code == .ECONNREFUSED {
            return "Something is at \(host), but it isn't answering as an ATEM switcher. Check the address in Camera Setup."
        }
        if !LocalNetwork.contains(host) {
            let network = host.split(separator: ".").dropLast().joined(separator: ".")
            return "This Mac isn't on the switcher's network. It needs an address that starts with \(network)."
        }
        return "No switcher answered at \(host). Check that it's turned on and connected to the network."
    }

    // MARK: Sending

    func send(_ message: AtemMessage) {
        guard status == .connected, let packet = session?.send(message, at: now) else { return }
        write(packet)
    }

    private func sayHello() {
        guard let hello = session?.hello else { return }
        lastHello = now
        write(hello)
    }

    private func check() {
        guard let packets = session?.check(at: now) else { return }
        packets.forEach(write)
        if session?.phase == .opening && now - lastHello > SwitcherLink.helloInterval { sayHello() }
        noticeTrouble()
    }

    private func write(_ packet: [UInt8]) {
        connection?.send(content: Data(packet), completion: .contentProcessed { _ in })
    }

    /// Starts over when the session has ended.
    private func noticeTrouble() {
        switch session?.phase {
        case .lost:
            fail(status == .connected ? "The connection to the switcher was lost. Trying again\u{2026}" : explain(nil, connection))
        case .full:
            fail("The switcher has no free connections. Close ATEM Software Control on a computer that isn't using it.")
        case .opening, .open, nil:
            break
        }
    }

    // MARK: Receiving

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, _, _, error in
            guard let self = self, let connection = connection, self.connection === connection else { return }
            if let data = data { self.received([UInt8](data)) }
            guard self.connection === connection else { return }
            if let error = error {
                self.fail(self.explain(error, connection))
            } else {
                self.receive(on: connection)
            }
        }
    }

    private func received(_ packet: [UInt8]) {
        guard let (messages, replies) = session?.receive(packet, at: now) else { return }
        replies.forEach(write)
        let before = state
        messages.forEach { state.apply($0) }
        if state.isComplete && state != before {
            status = .connected
            onState?(state)
        }
        noticeTrouble()
    }
}
