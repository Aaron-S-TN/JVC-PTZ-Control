import Foundation

/// How the app talks to a camera.
enum Transport: String, Codable, CaseIterable, Identifiable {
    case tcp
    case udp
    case viscaOverIP

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tcp: return "TCP"
        case .udp: return "UDP"
        case .viscaOverIP: return "VISCA over IP"
        }
    }

    var defaultPort: Int {
        switch self {
        case .tcp: return 5678
        case .udp: return 1259
        case .viscaOverIP: return 52381
        }
    }
}

/// The settings behind one of the CAM1 to CAM5 keys.
struct ChannelConfig: Codable, Equatable {
    var name = ""
    var host = ""
    var transport = Transport.tcp
    var port = Transport.tcp.defaultPort
    var address = 1
    /// The NDI source to show for this camera. Empty means the one at the camera's IP address.
    var videoName = ""

    var isSetUp: Bool { !host.isEmpty }
    var hasVideo: Bool { isSetUp || !videoName.isEmpty }

    static func isValidHost(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard (1...3).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            return Int(part)! <= 255
        }
    }
}

extension ChannelConfig {
    /// Settings saved by version 1.0 don't have every value, so use the usual one for any that's missing.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        name = try saved.decodeIfPresent(String.self, forKey: .name) ?? name
        host = try saved.decodeIfPresent(String.self, forKey: .host) ?? host
        transport = try saved.decodeIfPresent(Transport.self, forKey: .transport) ?? transport
        port = try saved.decodeIfPresent(Int.self, forKey: .port) ?? port
        address = try saved.decodeIfPresent(Int.self, forKey: .address) ?? address
        videoName = try saved.decodeIfPresent(String.self, forKey: .videoName) ?? videoName
    }
}
