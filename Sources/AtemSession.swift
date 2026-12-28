import Foundation

/// The conversation with an ATEM switcher over UDP, which can lose packets or deliver them out of
/// order. So both sides number their packets, confirm what they get, and resend what isn't
/// confirmed. This works on bytes only; SwitcherLink does the sending and receiving.
struct AtemSession {
    enum Phase: Equatable {
        case opening
        case open
        /// The switcher only takes a few connections at a time.
        case full
        case lost
    }

    private struct Flags: OptionSet {
        let rawValue: UInt8
        static let confirmThis = Flags(rawValue: 0x01)
        static let hello = Flags(rawValue: 0x02)
        static let resendRequest = Flags(rawValue: 0x08)
        static let confirmation = Flags(rawValue: 0x10)
    }

    private struct Unconfirmed {
        let number: Int
        let packet: [UInt8]
        var sent: TimeInterval
        var resent = 0
    }

    private static let headerLength = 12
    private static let numberLimit = 1 << 15
    private static let resendDelay = 0.06
    private static let resendLimit = 10
    private static let silenceLimit = 3.0
    /// How many packets to keep while waiting for a missing one.
    private static let earlyLimit = 256

    private(set) var phase = Phase.opening
    private var id: [UInt8] = [0x53, 0xAB]
    private var nextNumber = 1
    private var lastReceived = 0
    private var early: [Int: [UInt8]] = [:]
    private var unconfirmed: [Unconfirmed] = []
    private var lastHeard: TimeInterval
    private var lastProgress: TimeInterval

    init(at now: TimeInterval) {
        lastHeard = now
        lastProgress = now
    }

    /// The first packet to send. Repeat it until the switcher answers.
    var hello: [UInt8] {
        packet(.hello, payload: [0x01, 0, 0, 0, 0, 0, 0, 0])
    }

    // MARK: Out

    /// Returns the packet that carries a message. It's resent until the switcher confirms it.
    mutating func send(_ message: AtemMessage, at now: TimeInterval) -> [UInt8]? {
        guard phase == .open else { return nil }
        let packet = self.packet(.confirmThis, number: nextNumber, payload: message.bytes)
        unconfirmed.append(Unconfirmed(number: nextNumber, packet: packet, sent: now))
        nextNumber = (nextNumber + 1) % AtemSession.numberLimit
        return packet
    }

    /// Call this often. Returns packets to send again, and notices when the switcher has gone quiet.
    mutating func check(at now: TimeInterval) -> [[UInt8]] {
        guard phase == .opening || phase == .open else { return [] }
        if now - lastHeard > AtemSession.silenceLimit || (!early.isEmpty && now - lastProgress > AtemSession.silenceLimit) {
            phase = .lost
            return []
        }
        guard let first = unconfirmed.first, now - first.sent > AtemSession.resendDelay else { return [] }
        return resend(from: first.number, at: now)
    }

    private mutating func resend(from number: Int, at now: TimeInterval) -> [[UInt8]] {
        guard let start = unconfirmed.firstIndex(where: { $0.number == number }),
              unconfirmed[start].resent < AtemSession.resendLimit else {
            phase = .lost
            return []
        }
        for index in start..<unconfirmed.count {
            unconfirmed[index].sent = now
            unconfirmed[index].resent += 1
        }
        return unconfirmed[start...].map(\.packet)
    }

    private func packet(_ flags: Flags, confirming: Int = 0, number: Int = 0, payload: [UInt8] = []) -> [UInt8] {
        let length = AtemSession.headerLength + payload.count
        return [flags.rawValue << 3 | UInt8(length >> 8), UInt8(length & 0xFF)] + id
            + [UInt8(confirming >> 8), UInt8(confirming & 0xFF), 0, 0, 0, 0, UInt8(number >> 8), UInt8(number & 0xFF)]
            + payload
    }

    // MARK: In

    /// Takes a packet from the switcher. Returns the messages in it, and packets to send back.
    mutating func receive(_ data: [UInt8], at now: TimeInterval) -> (messages: [AtemMessage], replies: [[UInt8]]) {
        guard phase == .opening || phase == .open, data.count >= AtemSession.headerLength,
              Int(data[0] & 0x07) << 8 | Int(data[1]) == data.count else { return ([], []) }
        func number(_ index: Int) -> Int { Int(data[index]) << 8 | Int(data[index + 1]) }

        let flags = Flags(rawValue: data[0] >> 3)
        let payload = Array(data[AtemSession.headerLength...])
        lastHeard = now
        id = Array(data[2..<4])

        if flags.contains(.hello) {
            // 3 means every connection is taken.
            guard payload.first != 3 else {
                phase = .full
                return ([], [])
            }
            // A second answer after the messages have started means the switcher has started over.
            guard phase == .opening || (lastReceived == 0 && early.isEmpty) else {
                phase = .lost
                return ([], [])
            }
            phase = .open
            lastReceived = number(10)
            return ([], [packet(.confirmation, confirming: lastReceived)])
        }
        guard phase == .open else { return ([], []) }

        var messages: [AtemMessage] = []
        var replies: [[UInt8]] = []
        if flags.contains(.confirmation) {
            let confirmed = number(4)
            unconfirmed.removeAll { AtemSession.steps(from: $0.number, to: confirmed) < AtemSession.numberLimit / 2 }
        }
        if flags.contains(.resendRequest) {
            replies += resend(from: number(6) % AtemSession.numberLimit, at: now)
        }
        if flags.contains(.confirmThis), number(10) < AtemSession.numberLimit {
            let steps = AtemSession.steps(from: lastReceived, to: number(10))
            if steps == 0 || steps > AtemSession.numberLimit / 2 {
                // Already have it, so the switcher must have missed the confirmation.
                replies.append(packet(.confirmation, confirming: lastReceived))
            } else if steps <= AtemSession.earlyLimit {
                early[number(10)] = payload
                let before = lastReceived
                var next = (lastReceived + 1) % AtemSession.numberLimit
                while let ready = early.removeValue(forKey: next) {
                    messages += AtemMessage.split(ready)
                    lastReceived = next
                    next = (next + 1) % AtemSession.numberLimit
                }
                if lastReceived != before {
                    lastProgress = now
                    replies.append(packet(.confirmation, confirming: lastReceived))
                }
            }
        }
        return (messages, replies)
    }

    /// How far apart two packet numbers are, counting up and starting over after the last one.
    private static func steps(from: Int, to: Int) -> Int { (to - from + numberLimit) % numberLimit }
}
