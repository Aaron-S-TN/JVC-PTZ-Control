import Foundation
import Network

/// Something the camera keeps doing until it's told to stop.
enum Motion: CaseIterable {
    case panTilt, zoom, focus

    var stop: ViscaMessage {
        switch self {
        case .panTilt: return Visca.panTilt(pan: 0, tilt: 0)
        case .zoom: return Visca.zoom(0)
        case .focus: return Visca.focus(0)
        }
    }
}

/// The network connection to one camera. Everything here runs on the main queue.
///
/// VISCA answers don't say which question they belong to, so settings and questions go out
/// one at a time and wait for their answer. Movement skips that line: a stop must never
/// wait behind anything else.
final class CameraLink {
    enum Status: Equatable {
        case connecting
        case connected
        case unreachable(String)
    }

    enum Reply {
        case accepted
        case value([UInt8])
        case refused(UInt8)
        case noAnswer
    }

    private struct Request {
        let message: ViscaMessage
        let key: String?
        let done: ((Reply) -> Void)?
    }

    private struct Pending {
        let request: Request
        let sequence: UInt32
    }

    private struct MotionState {
        var moving = false
        var last: ViscaMessage?
        var lastSent = Date.distantPast
        var delayed: DispatchWorkItem?
    }

    static let retryDelay = 3.0
    private static let answerTimeout = 0.6
    private static let motionInterval = 0.04

    let config: ChannelConfig
    var onStatus: ((Status) -> Void)?
    private(set) var status = Status.connecting {
        didSet { if status != oldValue { onStatus?(status) } }
    }
    /// True while messages can be sent, even if the camera hasn't answered one yet.
    private(set) var isReady = false

    private var connection: NWConnection?
    private var closed = false
    private var commands: [Request] = []
    private var questions: [Request] = []
    private var pending: Pending?
    private var timeout: DispatchWorkItem?
    private var unanswered = 0
    private var noQuestionsUntil = Date.distantPast
    private var buffer: [UInt8] = []
    private var sequence: UInt32 = 0
    private var motions: [Motion: MotionState] = [:]
    private var lastMotionSent = Date.distantPast

    init(config: ChannelConfig) {
        self.config = config
    }

    // MARK: Opening and closing

    func open() {
        guard !closed, connection == nil, let port = NWEndpoint.Port(rawValue: UInt16(clamping: config.port)) else { return }
        let parameters: NWParameters
        if config.transport == .tcp {
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            options.connectionTimeout = 4
            options.enableKeepalive = true
            options.keepaliveIdle = 5
            options.keepaliveInterval = 2
            options.keepaliveCount = 3
            parameters = NWParameters(tls: nil, tcp: options)
        } else {
            parameters = .udp
        }

        let connection = NWConnection(host: NWEndpoint.Host(config.host), port: port, using: parameters)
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
        tearDown()
    }

    private func becameReady(_ connection: NWConnection) {
        isReady = true
        unanswered = 0
        buffer = []
        receive(on: connection)
        if config.transport == .viscaOverIP { resetSequence() }
        // If the connection dropped while the camera was moving, stop it now.
        for (motion, state) in motions where state.moving {
            motions[motion] = MotionState()
            transmit(motion.stop)
        }
        send(Visca.askPower)
    }

    private func fail(_ reason: String) {
        tearDown()
        status = .unreachable(reason)
        DispatchQueue.main.asyncAfter(deadline: .now() + CameraLink.retryDelay) { [weak self] in
            self?.open()
        }
    }

    private func tearDown() {
        isReady = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        timeout?.cancel()
        for state in motions.values { state.delayed?.cancel() }
        let abandoned = [pending?.request].compactMap { $0 } + commands + questions
        pending = nil
        commands = []
        questions = []
        abandoned.forEach { $0.done?(.noAnswer) }
    }

    private func explain(_ error: NWError, _ connection: NWConnection) -> String {
        if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
            return "macOS is blocking the app. Turn on JVC-PTZ-Control in System Settings > Privacy & Security > Local Network."
        }
        if case .posix(let code) = error, code == .ECONNREFUSED {
            return "Something is at this address, but it refused port \(config.port). Check the port in Camera Setup."
        }
        if !LocalNetwork.contains(config.host) {
            let network = config.host.split(separator: ".").dropLast().joined(separator: ".")
            return "This Mac isn't on the camera's network. It needs an address that starts with \(network)."
        }
        return "No camera answered at \(config.host). Check that it's turned on and connected to the network."
    }

    // MARK: Sending settings and questions

    /// Sends a message and waits for the camera's answer. A waiting message with the same
    /// key is replaced, so turning a knob quickly doesn't build up a backlog.
    func send(_ message: ViscaMessage, key: String? = nil, done: ((Reply) -> Void)? = nil) {
        guard isReady else {
            done?(.noAnswer)
            return
        }
        let request = Request(message: message, key: key, done: done)
        if message.isInquiry {
            questions.append(request)
        } else if let key = key, let index = commands.firstIndex(where: { $0.key == key }) {
            let replaced = commands[index]
            commands[index] = request
            replaced.done?(.accepted)
        } else {
            commands.append(request)
        }
        sendNext()
    }

    private func sendNext() {
        guard isReady, pending == nil else { return }
        let request: Request
        if !commands.isEmpty {
            request = commands.removeFirst()
        } else if !questions.isEmpty {
            let wait = noQuestionsUntil.timeIntervalSinceNow
            guard wait <= 0 else {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.01) { [weak self] in self?.sendNext() }
                return
            }
            request = questions.removeFirst()
        } else {
            return
        }
        pending = Pending(request: request, sequence: transmit(request.message))
        let timeout = DispatchWorkItem { [weak self] in self?.timedOut() }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + CameraLink.answerTimeout, execute: timeout)
    }

    private func finish(_ reply: Reply) {
        timeout?.cancel()
        let request = pending?.request
        pending = nil
        request?.done?(reply)
        sendNext()
    }

    private func timedOut() {
        unanswered += 1
        if unanswered >= 5 {
            fail("The camera at \(config.host) isn't answering on port \(config.port) (\(config.transport.title)).")
            return
        }
        // Give a late answer time to arrive, so it isn't taken for the next one.
        noQuestionsUntil = Date().addingTimeInterval(0.2)
        finish(.noAnswer)
    }

    // MARK: Movement

    /// Starts, changes or (with nil) stops a movement.
    func move(_ motion: Motion, _ message: ViscaMessage?) {
        var state = motions[motion] ?? MotionState()
        state.delayed?.cancel()
        state.delayed = nil
        defer { motions[motion] = state }

        guard let message = message else {
            guard state.moving else { return }
            // While disconnected, leave `moving` set so the stop goes out on reconnection.
            guard isReady else { return }
            state.moving = false
            state.last = nil
            transmitMotion(motion.stop)
            // Send it again in case the network lost the first one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self = self, self.isReady, self.motions[motion]?.moving == false else { return }
                self.transmitMotion(motion.stop)
            }
            return
        }

        guard isReady, !(state.moving && state.last == message) else { return }
        state.moving = true
        let wait = CameraLink.motionInterval - Date().timeIntervalSince(state.lastSent)
        if wait <= 0 {
            state.last = message
            state.lastSent = Date()
            transmitMotion(message)
        } else {
            let delayed = DispatchWorkItem { [weak self] in
                guard let self = self, self.isReady else { return }
                self.motions[motion]?.last = message
                self.motions[motion]?.lastSent = Date()
                self.transmitMotion(message)
            }
            state.delayed = delayed
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: delayed)
        }
    }

    func stopAll() {
        Motion.allCases.forEach { move($0, nil) }
    }

    private func transmitMotion(_ message: ViscaMessage) {
        lastMotionSent = Date()
        transmit(message)
    }

    // MARK: Bytes out

    @discardableResult
    private func transmit(_ message: ViscaMessage) -> UInt32 {
        let packet = message.packet(address: config.address)
        guard config.transport == .viscaOverIP else {
            write(packet)
            return 0
        }
        let number = sequence
        sequence &+= 1
        write(header(message.isInquiry ? 0x0110 : 0x0100, length: packet.count, sequence: number) + packet)
        return number
    }

    private func resetSequence() {
        sequence = 0
        write(header(0x0200, length: 1, sequence: 0) + [0x01])
    }

    private func header(_ type: UInt16, length: Int, sequence: UInt32) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(type >> 8), UInt8(type & 0xFF), UInt8(length >> 8), UInt8(length & 0xFF)]
        for shift: UInt32 in [24, 16, 8, 0] { bytes.append(UInt8((sequence >> shift) & 0xFF)) }
        return bytes
    }

    private func write(_ bytes: [UInt8]) {
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    // MARK: Bytes in

    private func receive(on connection: NWConnection) {
        if config.transport == .tcp {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self, weak connection] data, _, ended, error in
                guard let self = self, let connection = connection, self.connection === connection else { return }
                if let data = data { self.receivedStream([UInt8](data)) }
                guard self.connection === connection else { return }
                if ended || error != nil {
                    self.fail("The camera at \(self.config.host) closed the connection.")
                } else {
                    self.receive(on: connection)
                }
            }
        } else {
            connection.receiveMessage { [weak self, weak connection] data, _, _, error in
                guard let self = self, let connection = connection, self.connection === connection else { return }
                if let data = data { self.receivedDatagram([UInt8](data)) }
                guard self.connection === connection else { return }
                if let error = error {
                    self.fail(self.explain(error, connection))
                } else {
                    self.receive(on: connection)
                }
            }
        }
    }

    private func receivedStream(_ bytes: [UInt8]) {
        buffer += bytes
        while let end = buffer.firstIndex(of: 0xFF) {
            let packet = Array(buffer[...end])
            buffer.removeSubrange(...end)
            received(packet, sequence: nil)
        }
        if buffer.count > 256 { buffer = [] }
    }

    private func receivedDatagram(_ bytes: [UInt8]) {
        var payload = bytes[...]
        var number: UInt32?
        if config.transport == .viscaOverIP {
            guard bytes.count > 8 else { return }
            number = bytes[4..<8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            payload = bytes[8...]
            if bytes[0] == 0x02 {
                // 0F 01 means the camera lost track of the message numbers.
                if payload.starts(with: [0x0F, 0x01]) { resetSequence() }
                return
            }
        }
        for part in payload.split(separator: 0xFF) {
            received(Array(part) + [0xFF], sequence: number)
        }
    }

    private func received(_ packet: [UInt8], sequence number: UInt32?) {
        guard packet.count >= 3, packet[0] >= 0x90 else { return }
        unanswered = 0
        status = .connected
        guard let pending = pending else { return }
        if let number = number, number != pending.sequence { return }

        let isInquiry = pending.request.message.isInquiry
        let content = Array(packet[2..<(packet.count - 1)])
        switch packet[1] & 0xF0 {
        case 0x40:
            if !isInquiry { finish(.accepted) }
        case 0x50:
            if content.isEmpty {
                if !isInquiry { finish(.accepted) }
            } else if isInquiry {
                let expected = pending.request.message.answerLength
                if expected == nil || expected == content.count { finish(.value(content)) }
            }
        case 0x60:
            // Without message numbers, an error right after a movement may be about the movement.
            if number == nil && Date().timeIntervalSince(lastMotionSent) < 0.4 { return }
            finish(.refused(content.first ?? 0))
        default:
            break
        }
    }
}
