import Foundation

/// Something that can be put on program or preview.
struct SwitcherSource: Equatable, Identifiable {
    enum Kind: Int {
        case external = 0, black, bars, color, mediaPlayer, mediaPlayerKey, superSource
        case other = 255
    }

    let id: Int
    var name: String
    var shortName: String
    var kind: Kind

    /// The order of the keys: the inputs first, then black, the media player, and the rest.
    fileprivate var order: Int {
        switch kind {
        case .external: return id
        case .black: return 1000
        case .mediaPlayer: return 2000 + id % 1000
        case .superSource: return 3000
        case .color: return 4000 + id % 1000
        case .bars: return 5000
        case .mediaPlayerKey, .other: return 6000
        }
    }
}

/// What the switcher says about itself. Every light on the switcher panel comes from here, so it
/// shows what the switcher is really doing, whoever told it to.
struct SwitcherState: Equatable {
    enum Tally { case live, next }
    enum Activity { case off, starting, on, stopping }

    struct Key: Equatable {
        var isOnAir = false
        var isFading = false
    }

    struct Output: Equatable {
        var activity = Activity.off
        var problem: String?
        var time = ""
    }

    /// False until the switcher has sent everything once.
    private(set) var isComplete = false
    private(set) var product = ""
    private(set) var version = ""
    private(set) var sources: [SwitcherSource] = []
    private(set) var program: Int?
    private(set) var preview: Int?
    private(set) var tallies: [Int: Tally] = [:]

    private(set) var style: TransitionStyle?
    private(set) var layers = TransitionLayers.background
    private(set) var rates: [TransitionStyle: Int] = [:]
    private(set) var inTransition = false
    private(set) var hasDVE = false

    /// nil when the switcher doesn't have one.
    private(set) var key: Key?
    private(set) var downstreamKey: Key?
    private(set) var recording: Output?
    private(set) var streaming: Output?

    private(set) var isBlack = false
    private(set) var isFadingToBlack = false

    var styles: [TransitionStyle] { TransitionStyle.allCases.filter { $0 != .dve || hasDVE } }

    func name(of source: Int?) -> String? {
        source.map { id in sources.first { $0.id == id }?.name ?? "Source \(id)" }
    }

    mutating func apply(_ message: AtemMessage) {
        // Every message used here has at least 4 bytes, and the first says which M/E or key it's about.
        guard message.body.count >= 4 else { return }
        let isFirst = message.byte(0) == 0

        switch message.name {
        case "_ver":
            version = "\(message.number(0)).\(message.number(2))"
        case "_pin":
            product = message.text(0, length: 40)
        case "_top":
            hasDVE = message.byte(9) > 0
            if message.byte(2) > 0 { downstreamKey = downstreamKey ?? Key() }
        case "_MeC":
            if isFirst && message.byte(1) > 0 { key = key ?? Key() }
        case "InPr":
            applySource(message)
        case "InCm":
            isComplete = true

        case "PrgI":
            if isFirst { program = message.number(2) }
        case "PrvI":
            if isFirst { preview = message.number(2) }
        case "TlSr":
            tallies = [:]
            for index in 0..<message.number(0) {
                let bits = message.byte(4 + index * 3)
                if bits & 3 != 0 { tallies[message.number(2 + index * 3)] = bits & 1 != 0 ? .live : .next }
            }

        case "TrSS":
            guard isFirst else { return }
            style = TransitionStyle(rawValue: message.byte(3))
            layers = TransitionLayers(rawValue: UInt8(message.byte(4)))
        case "TrPs":
            if isFirst { inTransition = message.flag(1) }
        case "TMxP":
            if isFirst { rates[.mix] = message.byte(1) }
        case "TDpP":
            if isFirst { rates[.dip] = message.byte(1) }
        case "TWpP":
            if isFirst { rates[.wipe] = message.byte(1) }
        case "TDvP":
            if isFirst { rates[.dve] = message.byte(1) }

        case "KeOn":
            if isFirst && message.byte(1) == 0 { key = Key(isOnAir: message.flag(2)) }
        case "DskS":
            if isFirst { downstreamKey = Key(isOnAir: message.flag(1), isFading: message.flag(2)) }
        case "FtbS":
            guard isFirst else { return }
            isBlack = message.flag(1)
            isFadingToBlack = message.flag(2)

        case "RTMS":
            applyRecording(message.number(0))
        case "RTMR":
            recording = recording ?? Output()
            recording?.time = SwitcherState.time(message)
        case "StRS":
            applyStreaming(message.number(0))
        case "SRST":
            streaming = streaming ?? Output()
            streaming?.time = SwitcherState.time(message)
        default:
            break
        }
    }

    private mutating func applySource(_ message: AtemMessage) {
        guard message.body.count >= 36 else { return }
        let id = message.number(0)
        sources.removeAll { $0.id == id }
        // The last byte says whether the first M/E can show this source.
        guard message.byte(35) & 1 != 0 else { return }
        sources.append(SwitcherSource(id: id, name: message.text(2, length: 20), shortName: message.text(22, length: 4),
                                      kind: SwitcherSource.Kind(rawValue: message.byte(32)) ?? .other))
        sources.sort { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    private mutating func applyRecording(_ bits: Int) {
        var output = recording ?? Output()
        output.activity = bits & 0x80 != 0 ? .stopping : bits & 0x01 != 0 ? .on : .off
        if bits & 0x04 != 0 {
            output.problem = "The recording disk is full"
        } else if bits & 0x08 != 0 {
            output.problem = "The recording disk has an error"
        } else if bits & 0x10 != 0 {
            output.problem = "The recording disk isn't formatted"
        } else if bits & 0x20 != 0 {
            output.problem = "The recording disk is too slow"
        } else if bits & 0x8000 != 0 {
            output.problem = "The switcher reports a recording problem"
        } else if bits & 0x02 == 0 {
            output.problem = "No recording disk"
        } else {
            output.problem = nil
        }
        recording = output
    }

    private mutating func applyStreaming(_ bits: Int) {
        var output = streaming ?? Output()
        output.activity = bits & 0x20 != 0 ? .stopping : bits & 0x02 != 0 ? .starting : bits & 0x04 != 0 ? .on : .off
        output.problem = bits & 0x8010 != 0 ? "The switcher reports a streaming problem" : nil
        streaming = output
    }

    private static func time(_ message: AtemMessage) -> String {
        String(format: "%02d:%02d:%02d", message.byte(0), message.byte(1), message.byte(2))
    }
}
