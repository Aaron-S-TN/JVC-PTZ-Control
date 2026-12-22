import Foundation

/// One VISCA message, without the address byte at the front and the FF at the end.
/// The bytes come from JVC's "Standard Command support table V002", which covers the
/// KY-PZ200N, KY-PZ400N and KY-PZ510 series.
struct ViscaMessage: Equatable {
    let body: [UInt8]
    /// For questions: how many bytes the answer holds. nil accepts any length.
    var answerLength: Int? = nil

    var isInquiry: Bool { body.first == 0x09 }

    func packet(address: Int) -> [UInt8] {
        [0x80 | UInt8(clamping: address)] + body + [0xFF]
    }
}

enum Direction: CaseIterable {
    case up, down, left, right
}

enum Visca {
    static let maxPanSpeed = 0x18
    static let maxTiltSpeed = 0x14

    /// Positive pan is right and positive tilt is up. Zero on both axes is a stop.
    static func panTilt(pan: Int, tilt: Int) -> ViscaMessage {
        let panSpeed = UInt8(min(max(abs(pan), 1), maxPanSpeed))
        let tiltSpeed = UInt8(min(max(abs(tilt), 1), maxTiltSpeed))
        let panWay: UInt8 = pan == 0 ? 0x03 : (pan > 0 ? 0x02 : 0x01)
        let tiltWay: UInt8 = tilt == 0 ? 0x03 : (tilt > 0 ? 0x01 : 0x02)
        return ViscaMessage(body: [0x01, 0x06, 0x01, panSpeed, tiltSpeed, panWay, tiltWay])
    }

    static let home = ViscaMessage(body: [0x01, 0x06, 0x04])

    /// 1...8 zooms in (tele), -1...-8 zooms out (wide), 0 stops.
    static func zoom(_ speed: Int) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x07, driveByte(speed)])
    }

    /// 1...8 focuses farther away, -1...-8 focuses nearer, 0 stops.
    static func focus(_ speed: Int) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x08, driveByte(speed)])
    }

    private static func driveByte(_ speed: Int) -> UInt8 {
        guard speed != 0 else { return 0x00 }
        return (speed > 0 ? 0x20 : 0x30) | UInt8(min(abs(speed), 8) - 1)
    }

    static func autoFocus(_ on: Bool) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x38, on ? 0x02 : 0x03])
    }

    static let onePushFocus = ViscaMessage(body: [0x01, 0x04, 0x18, 0x01])

    static func clearPreset(_ number: Int) -> ViscaMessage { preset(0x00, number) }
    static func savePreset(_ number: Int) -> ViscaMessage { preset(0x01, number) }
    static func recallPreset(_ number: Int) -> ViscaMessage { preset(0x02, number) }

    private static func preset(_ action: UInt8, _ number: Int) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x3F, action, UInt8(min(max(number, 0), 0xFE))])
    }

    static func exposureMode(_ mode: ExposureMode) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x39, mode.rawValue])
    }

    static func whiteBalance(_ mode: WhiteBalanceMode) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x35, mode.rawValue])
    }

    static let onePushWhiteBalance = ViscaMessage(body: [0x01, 0x04, 0x10, 0x05])

    static func exposureCompensation(_ on: Bool) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x04, 0x3E, on ? 0x02 : 0x03])
    }

    static func menu(_ open: Bool) -> ViscaMessage {
        ViscaMessage(body: [0x01, 0x06, 0x06, open ? 0x02 : 0x03])
    }

    static let menuBack = ViscaMessage(body: [0x01, 0x06, 0x06, 0x04])
    static let menuEnter = ViscaMessage(body: [0x01, 0x06, 0x06, 0x05])

    /// The camera moves its menu cursor with the same message that moves the camera.
    static func menuMove(_ direction: Direction) -> ViscaMessage {
        let way: [UInt8]
        switch direction {
        case .up: way = [0x03, 0x01]
        case .down: way = [0x03, 0x02]
        case .left: way = [0x01, 0x03]
        case .right: way = [0x02, 0x03]
        }
        return ViscaMessage(body: [0x01, 0x06, 0x01, 0x0E, 0x0E] + way)
    }

    // Questions

    static let askPower = ViscaMessage(body: [0x09, 0x04, 0x00], answerLength: 1)
    static let askVersion = ViscaMessage(body: [0x09, 0x00, 0x02])
    static let askFocusMode = ViscaMessage(body: [0x09, 0x04, 0x38], answerLength: 1)
    static let askExposureMode = ViscaMessage(body: [0x09, 0x04, 0x39], answerLength: 1)
    static let askWhiteBalance = ViscaMessage(body: [0x09, 0x04, 0x35], answerLength: 1)
    static let askExposureCompensation = ViscaMessage(body: [0x09, 0x04, 0x3E], answerLength: 1)
    static let askMenu = ViscaMessage(body: [0x09, 0x06, 0x06], answerLength: 1)
    static let askZoom = ViscaMessage(body: [0x09, 0x04, 0x47], answerLength: 4)

    static let maxZoom = 0x4000

    /// Joins the low halves of the answer's bytes: 00 00 0p 0q becomes pq.
    static func number(_ answer: [UInt8]) -> Int {
        answer.reduce(0) { ($0 << 4) | Int($1 & 0x0F) }
    }
}

/// In the order the RM-LP5G's AE MODE key steps through them.
enum ExposureMode: UInt8, CaseIterable, Identifiable {
    case auto = 0x00
    case manual = 0x03
    case shutterPriority = 0x0A
    case irisPriority = 0x0B
    case bright = 0x0D

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .manual: return "Manual"
        case .shutterPriority: return "Shutter Priority"
        case .irisPriority: return "Iris Priority"
        case .bright: return "Bright"
        }
    }

    /// What knobs 1, 2 and 3 do. This follows Table 1 in the RM-LP5G manual, except in
    /// Bright mode, where the camera only offers its Bright setting.
    var knobs: [Parameter?] {
        switch self {
        case .auto: return [nil, nil, .exposureCompensation]
        case .manual: return [.shutter, .iris, .gain]
        case .shutterPriority: return [.shutter, nil, .exposureCompensation]
        case .irisPriority: return [.iris, nil, .exposureCompensation]
        case .bright: return [.bright, nil, .exposureCompensation]
        }
    }
}

enum WhiteBalanceMode: UInt8, CaseIterable, Identifiable {
    case auto = 0x00
    case indoor = 0x01
    case outdoor = 0x02
    case onePush = 0x03
    case manual = 0x05

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .indoor: return "Indoor"
        case .outdoor: return "Outdoor"
        case .onePush: return "One Push"
        case .manual: return "Manual"
        }
    }
}

/// A camera setting that a knob changes.
enum Parameter: CaseIterable {
    case shutter, iris, gain, bright, exposureCompensation, redGain, blueGain

    var title: String {
        switch self {
        case .shutter: return "Shutter"
        case .iris: return "Iris"
        case .gain: return "Gain"
        case .bright: return "Bright"
        case .exposureCompensation: return "Exp Comp"
        case .redGain: return "Red Gain"
        case .blueGain: return "Blue Gain"
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .shutter: return 1...17
        case .iris: return 0...12
        case .gain: return 0...15
        case .bright: return 0...17
        case .exposureCompensation: return 0...14
        case .redGain, .blueGain: return 0...255
        }
    }

    private static let shutterSpeeds = [
        "1/30", "1/60", "1/90", "1/100", "1/125", "1/180", "1/250", "1/350", "1/500",
        "1/725", "1/1000", "1/1500", "1/2000", "1/3000", "1/4000", "1/6000", "1/10000",
    ]
    private static let irisStops = [
        "Closed", "F11", "F9.6", "F8.0", "F6.8", "F5.6", "F4.8", "F4.0", "F3.4", "F2.8",
        "F2.4", "F2.0", "F1.8",
    ]

    /// The value as the camera's own menu shows it.
    func text(_ value: Int) -> String {
        guard range.contains(value) else { return "\(value)" }
        switch self {
        case .shutter: return Parameter.shutterSpeeds[value - 1]
        case .iris: return Parameter.irisStops[value]
        case .exposureCompensation: return value > 7 ? "+\(value - 7)" : "\(value - 7)"
        case .gain, .bright, .redGain, .blueGain: return "\(value)"
        }
    }

    var question: ViscaMessage {
        let code: UInt8
        switch self {
        case .shutter: code = 0x4A
        case .iris: code = 0x4B
        case .gain: code = 0x4C
        case .bright: code = 0x4D
        case .exposureCompensation: code = 0x4E
        case .redGain: code = 0x43
        case .blueGain: code = 0x44
        }
        return ViscaMessage(body: [0x09, 0x04, code], answerLength: 4)
    }

    /// True when the setting is changed one step at a time. JVC's table gives gain and
    /// bright an unusual "set to this value" message, so the app uses their up and down
    /// messages, which are unambiguous.
    var changesInSteps: Bool { self == .gain || self == .bright }

    func messages(from old: Int, to new: Int) -> [ViscaMessage] {
        if changesInSteps {
            let code: UInt8 = self == .gain ? 0x0C : 0x0D
            let step = ViscaMessage(body: [0x01, 0x04, code, new > old ? 0x02 : 0x03])
            return Array(repeating: step, count: abs(new - old))
        }
        let code = question.body[2]
        return [ViscaMessage(body: [0x01, 0x04, code, 0x00, 0x00, UInt8(new >> 4 & 0x0F), UInt8(new & 0x0F)])]
    }
}
