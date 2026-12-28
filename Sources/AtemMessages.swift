import Foundation

/// One message to or from an ATEM switcher: a four-letter name and its contents.
///
/// Blackmagic doesn't publish these messages. They follow the open-source `atem-connection`
/// library, which is part of the Sofie TV automation system.
struct AtemMessage: Equatable {
    let name: String
    let body: [UInt8]

    init(_ name: String, _ body: [UInt8]) {
        self.name = name
        self.body = body
    }

    var bytes: [UInt8] {
        let length = body.count + 8
        return [UInt8(length >> 8), UInt8(length & 0xFF), 0, 0] + Array(name.utf8) + body
    }

    /// A packet can hold several messages, one after the other.
    static func split(_ payload: [UInt8]) -> [AtemMessage] {
        var messages: [AtemMessage] = []
        var start = 0
        while start + 8 <= payload.count {
            let length = Int(payload[start]) << 8 | Int(payload[start + 1])
            guard length >= 8, start + length <= payload.count else { break }
            let name = String(decoding: payload[(start + 4)..<(start + 8)], as: UTF8.self)
            messages.append(AtemMessage(name, Array(payload[(start + 8)..<(start + length)])))
            start += length
        }
        return messages
    }

    // MARK: Reading the contents. Anything past the end reads as 0.

    func byte(_ index: Int) -> Int { body.indices.contains(index) ? Int(body[index]) : 0 }
    func flag(_ index: Int) -> Bool { byte(index) != 0 }
    func number(_ index: Int) -> Int { byte(index) << 8 | byte(index + 1) }

    func text(_ index: Int, length: Int) -> String {
        guard index < body.count else { return "" }
        let field = body[index..<min(index + length, body.count)]
        return String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }
}

enum TransitionStyle: Int, CaseIterable, Identifiable {
    case mix = 0, dip, wipe, dve

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .mix: return "MIX"
        case .dip: return "DIP"
        case .wipe: return "WIPE"
        case .dve: return "DVE"
        }
    }
}

/// What the next CUT or AUTO changes: the picture itself, the key over it, or both.
struct TransitionLayers: OptionSet, Equatable {
    let rawValue: UInt8
    static let background = TransitionLayers(rawValue: 1)
    static let key1 = TransitionLayers(rawValue: 2)
}

/// Every message the app sends to the switcher. The first M/E (0) is the only one on the ATEM SDI models.
enum Atem {
    static let port = 9910
    static let rates = 1...250

    private static func pair(_ number: Int) -> [UInt8] { [UInt8(number >> 8 & 0xFF), UInt8(number & 0xFF)] }

    static func program(_ source: Int) -> AtemMessage { AtemMessage("CPgI", [0, 0] + pair(source)) }
    static func preview(_ source: Int) -> AtemMessage { AtemMessage("CPvI", [0, 0] + pair(source)) }
    static let cut = AtemMessage("DCut", [0, 0, 0, 0])
    static let auto = AtemMessage("DAut", [0, 0, 0, 0])
    static let fadeToBlack = AtemMessage("FtbA", [0, 0, 0, 0])

    static func style(_ style: TransitionStyle) -> AtemMessage {
        AtemMessage("CTTp", [1, 0, UInt8(style.rawValue), 0])
    }

    static func layers(_ layers: TransitionLayers) -> AtemMessage {
        AtemMessage("CTTp", [2, 0, 0, layers.rawValue])
    }

    /// Each style has its own length. The number is in frames.
    static func rate(_ frames: Int, of style: TransitionStyle) -> AtemMessage {
        let frames = UInt8(min(max(frames, rates.lowerBound), rates.upperBound))
        switch style {
        case .mix: return AtemMessage("CTMx", [0, frames, 0, 0])
        case .dip: return AtemMessage("CTDp", [1, 0, frames] + Array(repeating: 0, count: 5))
        case .wipe: return AtemMessage("CTWp", [0, 1, 0, frames] + Array(repeating: 0, count: 16))
        case .dve: return AtemMessage("CTDv", [0, 1, 0, frames] + Array(repeating: 0, count: 16))
        }
    }

    static func key(_ on: Bool) -> AtemMessage { AtemMessage("CKOn", [0, 0, on ? 1 : 0, 0]) }
    /// Fades the downstream key in or out.
    static func downstreamKey(_ on: Bool) -> AtemMessage { AtemMessage("DDsA", [1, 0, on ? 1 : 0, 0]) }

    static func record(_ on: Bool) -> AtemMessage { AtemMessage("RcTM", [on ? 1 : 0, 0, 0, 0]) }
    static func stream(_ on: Bool) -> AtemMessage { AtemMessage("StrR", [on ? 1 : 0, 0, 0, 0]) }
    static let askRecordingTime = AtemMessage("RMDR", [])
    static let askStreamingTime = AtemMessage("SRDR", [])
}
