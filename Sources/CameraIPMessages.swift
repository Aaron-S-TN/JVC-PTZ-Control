import Foundation
import Darwin

/// The messages that find cameras and change their network settings. JVC's Windows "Upgrade" tool
/// (upgrade_standard.exe v2.9.6.3) uses them. They're worked out from that program, since JVC
/// doesn't publish them.
///
///   Requests go to multicast 239.255.255.251, UDP port 8005, from local port 8005.
///   Replies are read on port 8005 (group 239.255.255.251) and 8006 (group 239.255.255.252).
enum CameraIP {
    static let groupCmd = "239.255.255.251"
    static let portCmd: UInt16 = 8005
    static let groupAlt = "239.255.255.252"
    static let portAlt: UInt16 = 8006

    /// First words of requests. Multicast loops our own requests back to us, and other
    /// copies of JVC's tool may be running, so datagrams starting with these are ignored.
    static let requestPrefixes = ["SEARCH * ", "CONFIGNET", "CAMERA_FLICKER", "CAMERA_REBOOT", "CAMERA_QUERY"]

    /// Same shape as the Windows tool: a UUID with the dashes and braces removed.
    static func newClientID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func searchMessage(clientID: String) -> String {
        "SEARCH * UPGRADE\r\nClient ID:\(clientID)"
    }

    static func configNetMessage(deviceID: String, clientID: String, settings: NetSettings, mac: String) -> String {
        "CONFIGNET\nDevice ID:\(deviceID)\nClient ID:\(clientID)"
            + "\ndhcp=\(settings.dhcp ? 1 : 0)"
            + "\nipaddr=\(settings.ip)\nnetmask=\(settings.netmask)"
            + "\ngateway=\(settings.gateway)\nfdns=\(settings.dns)"
            + "\nmacaddr=\(mac)"
    }

    static func blinkMessage(deviceID: String, clientID: String, on: Bool) -> String {
        "CAMERA_FLICKER\nDevice ID:\(deviceID)\nClient ID:\(clientID)\nstatus=\(on ? "open" : "close")"
    }

    static func rebootMessage(deviceID: String, clientID: String) -> String {
        "CAMERA_REBOOT\nDevice ID:\(deviceID)\nClient ID:\(clientID)"
    }

    static func isRequest(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard requestPrefixes.contains(where: { t.hasPrefix($0) }) else { return false }
        let upper = t.uppercased()
        // A reply that happens to repeat the command name still counts as a reply.
        return !(upper.contains("SUCCEED") || upper.contains("FAILED") || upper.contains("REPLY"))
    }

    // MARK: Parsing replies

    private static let lineRegex = try! NSRegularExpression(pattern: "^([A-Za-z_][A-Za-z0-9_ ]*?)\\s*[:=]\\s*(.*)$")
    private static let macRegex = try! NSRegularExpression(pattern: "^[0-9A-Fa-f]{2}([:-][0-9A-Fa-f]{2}){5}$")
    private static let macSearchRegex = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5}")

    /// Turn a reply into [KEY: value]. Accepts "Key:value" and "KEY=value" lines,
    /// and KEY=value pairs that share a line.
    static func parseFields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0}"))
        for rawLine in text.components(separatedBy: CharacterSet.newlines) {
            let line = rawLine.trimmingCharacters(in: trimSet)
            if line.isEmpty { continue }
            let ns = line as NSString
            if let m = lineRegex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).uppercased()
                let value = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if fields[key] == nil { fields[key] = value }
            }
        }
        let whole = text as NSString
        for key in ["DHCP", "IP", "MASK", "GATEWAY", "MAC", "FDNS", "UPTIME"] where fields[key] == nil {
            let pattern = "(?<![A-Za-z_])\(key)\\s*[=:]\\s*([^\\s,;]+)"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            if let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: whole.length)) {
                fields[key] = whole.substring(with: m.range(at: 1))
            }
        }
        return fields
    }

    static func firstToken(_ value: String?) -> String? {
        guard let value = value else { return nil }
        return value.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
    }

    static func ipOrNil(_ value: String?) -> String? {
        guard let token = firstToken(value), IPv4.isValid(token) else { return nil }
        return token
    }

    static func isMAC(_ s: String) -> Bool {
        let ns = s as NSString
        return macRegex.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    static func normalizedMAC(_ s: String) -> String {
        s.replacingOccurrences(of: "-", with: ":").lowercased()
    }

    /// A camera record from a search reply, or nil if the datagram isn't one.
    static func camera(fromReply text: String, from: String) -> FoundCamera? {
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if head.hasPrefix("SUCCEED") || head.hasPrefix("FAILED") { return nil }
        let f = parseFields(text)
        guard let deviceID = firstToken(f["DEVICE ID"]), !deviceID.isEmpty else { return nil }

        var mac = firstToken(f["MAC"])
        if let m = mac, !isMAC(m) { mac = nil }
        if mac == nil {
            let ns = text as NSString
            if let m = macSearchRegex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
                mac = ns.substring(with: m.range)
            }
        }
        var dhcp: Bool? = nil
        if let d = firstToken(f["DHCP"]) { dhcp = (d == "1") }

        return FoundCamera(
            deviceID: deviceID,
            model: f["DEVICE_MODEL"] ?? f["DEVICE MODEL"] ?? "",
            version: f["VERSION"] ?? "",
            ip: ipOrNil(f["IP"]),
            netmask: ipOrNil(f["MASK"] ?? f["NETMASK"]),
            gateway: ipOrNil(f["GATEWAY"]),
            dns: ipOrNil(f["FDNS"] ?? f["DNS"]),
            mac: mac,
            dhcp: dhcp,
            uptime: f["UPTIME"] ?? "",
            replyFrom: from,
            raw: text)
    }

    /// For a SUCCEED / FAILED answer to a change: (succeeded, deviceID, clientID), or nil.
    static func changeResult(_ text: String) -> (succeeded: Bool, deviceID: String?, clientID: String?)? {
        let upper = text.uppercased()
        let failed = upper.contains("FAILED")
        guard failed || upper.contains("SUCCEED") else { return nil }
        let f = parseFields(text)
        return (!failed, firstToken(f["DEVICE ID"]), firstToken(f["CLIENT ID"]))
    }
}

// MARK: - Models

/// A camera that answered a search.
struct FoundCamera: Identifiable, Hashable {
    var id: String { deviceID }
    var deviceID: String
    var model: String
    var version: String
    var ip: String?
    var netmask: String?
    var gateway: String?
    var dns: String?
    var mac: String?
    var dhcp: Bool?
    var uptime: String
    var replyFrom: String
    var raw: String

    var ipText: String { ip ?? "?" }
    var netmaskText: String { netmask ?? "?" }
    var gatewayText: String { gateway ?? "?" }
    var dnsText: String { dns ?? "?" }
    var macText: String { mac ?? "?" }
    var modeText: String {
        guard let d = dhcp else { return "?" }
        return d ? "DHCP" : "Static"
    }
    var modelText: String { model.isEmpty ? "?" : model }
    var versionText: String { version.isEmpty ? "?" : version }

    /// Fill in anything missing from another message about the same camera.
    mutating func merge(_ other: FoundCamera) {
        if ip == nil { ip = other.ip }
        if netmask == nil { netmask = other.netmask }
        if gateway == nil { gateway = other.gateway }
        if dns == nil { dns = other.dns }
        if mac == nil { mac = other.mac }
        if dhcp == nil { dhcp = other.dhcp }
        if model.isEmpty { model = other.model }
        if version.isEmpty { version = other.version }
        if uptime.isEmpty { uptime = other.uptime }
    }

    var currentSettings: NetSettings {
        NetSettings(dhcp: dhcp ?? false, ip: ip ?? "", netmask: netmask ?? "", gateway: gateway ?? "", dns: dns ?? "")
    }
}

/// A camera's network settings.
struct NetSettings: Equatable {
    var dhcp: Bool
    var ip: String
    var netmask: String
    var gateway: String
    var dns: String

    func trimmed() -> NetSettings {
        NetSettings(dhcp: dhcp,
                    ip: ip.trimmingCharacters(in: .whitespaces),
                    netmask: netmask.trimmingCharacters(in: .whitespaces),
                    gateway: gateway.trimmingCharacters(in: .whitespaces),
                    dns: dns.trimmingCharacters(in: .whitespaces))
    }

    /// Problems that stop the change from being sent.
    func errors() -> [String] {
        var out: [String] = []
        let fields = [("IP address", ip), ("Netmask", netmask), ("Gateway", gateway), ("DNS", dns)]
        for (label, value) in fields {
            if value.isEmpty { out.append("\(label) is empty.") }
            else if !IPv4.isValid(value) { out.append("\(label) \u{201C}\(value)\u{201D} isn't a valid IPv4 address.") }
        }
        if !out.isEmpty { return out }
        guard let mask = IPv4.value(netmask), IPv4.isContiguousMask(mask) else {
            return ["Netmask \u{201C}\(netmask)\u{201D} isn't a valid netmask."]
        }
        if !dhcp, let addr = IPv4.value(ip) {
            let network = addr & mask
            let broadcast = network | ~mask
            if mask != 0xFFFF_FFFF && mask != 0xFFFF_FFFE && (addr == network || addr == broadcast) {
                out.append("\(ip) is the network or broadcast address for this netmask. Pick another address.")
            }
        }
        return out
    }

    /// Things worth a second look that don't stop the change.
    func warnings(otherCameras: [FoundCamera]) -> [String] {
        guard !dhcp, let addr = IPv4.value(ip), let mask = IPv4.value(netmask), let gw = IPv4.value(gateway) else { return [] }
        var out: [String] = []
        if (addr & mask) != (gw & mask) { out.append("The gateway \(gateway) isn't on the same subnet as \(ip).") }
        if gw == addr { out.append("The gateway is the same as the camera's own address.") }
        if let other = otherCameras.first(where: { $0.ip == ip }) {
            out.append("Another camera (MAC \(other.macText)) already uses \(ip).")
        }
        return out
    }
}

// MARK: - IPv4 helpers

enum IPv4 {
    static func value(_ s: String) -> UInt32? {
        var addr = in_addr()
        let ok = s.withCString { inet_pton(AF_INET, $0, &addr) }
        return ok == 1 ? UInt32(bigEndian: addr.s_addr) : nil
    }

    static func isValid(_ s: String) -> Bool { value(s) != nil }

    static func isContiguousMask(_ m: UInt32) -> Bool {
        let inverted = ~m
        return (inverted & (inverted &+ 1)) == 0
    }

    static func string(_ a: in_addr) -> String {
        var addr = a
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        _ = inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buffer)
    }

    static func sortKey(_ s: String?) -> UInt32 {
        guard let s = s, let v = value(s) else { return UInt32.max }
        return v
    }
}
