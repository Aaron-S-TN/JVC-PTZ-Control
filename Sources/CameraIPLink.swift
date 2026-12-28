import Foundation
import Darwin

/// One of this Mac's network connections.
struct NetInterface: Identifiable, Hashable {
    var id: String { "\(name)/\(ip)" }
    let name: String
    let ip: String
    let netmask: String
}

/// IPv4 interfaces that are up, can do multicast, and aren't loopback or VPN tunnels.
func listInterfaces() -> [NetInterface] {
    var result: [NetInterface] = []
    var ifap: UnsafeMutablePointer<ifaddrs>? = nil
    guard getifaddrs(&ifap) == 0 else { return [] }
    defer { freeifaddrs(ifap) }

    var cursor = ifap
    while let entry = cursor {
        let ifa = entry.pointee
        cursor = ifa.ifa_next
        guard let sa = ifa.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) else { continue }
        let flags = Int32(truncatingIfNeeded: ifa.ifa_flags)
        if (flags & IFF_UP) == 0 || (flags & IFF_MULTICAST) == 0 { continue }
        if (flags & IFF_LOOPBACK) != 0 || (flags & IFF_POINTOPOINT) != 0 { continue }

        let name = String(cString: ifa.ifa_name)
        let ip = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4.string($0.pointee.sin_addr) }
        var mask = ""
        if let nm = ifa.ifa_netmask {
            mask = nm.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4.string($0.pointee.sin_addr) }
        }
        if ip.hasPrefix("127.") { continue }
        result.append(NetInterface(name: name, ip: ip, netmask: mask))
    }
    return result
}

struct LinkError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func errnoText(_ code: Int32) -> String { String(cString: strerror(code)) }

private let localNetworkHint =
    "Open System Settings > Privacy & Security > Local Network and turn on \(appName), then search again."

/// Sends requests to the cameras over multicast and hands every reply to `onDatagram`
/// (called on a background thread).
final class CameraIPLink {
    let interfaces: [NetInterface]
    let clientID = CameraIP.newClientID()
    var onDatagram: ((_ text: String, _ from: String) -> Void)?

    private var cmdFD: Int32 = -1
    private var altFD: Int32 = -1
    private let lock = NSLock()
    private var running = false
    private var sentPayloads = Set<Data>()

    init(interfaces: [NetInterface]) throws {
        self.interfaces = interfaces
        cmdFD = try CameraIPLink.openListener(port: CameraIP.portCmd, group: CameraIP.groupCmd, interfaces: interfaces)
        altFD = (try? CameraIPLink.openListener(port: CameraIP.portAlt, group: CameraIP.groupAlt, interfaces: interfaces)) ?? -1
    }

    deinit {
        if cmdFD >= 0 { close(cmdFD) }
        if altFD >= 0 { close(altFD) }
    }

    private static func openListener(port: UInt16, group: String, interfaces: [NetInterface]) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_DGRAM, Int32(IPPROTO_UDP))
        guard fd >= 0 else { throw LinkError(message: "Couldn't create a network socket (\(errnoText(errno))).") }

        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = 0   // any address
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bound != 0 {
            let code = errno
            close(fd)
            throw LinkError(message: "Couldn't open UDP port \(port) (\(errnoText(code))). "
                            + "Quit any other camera tool that might be using it and try again.")
        }

        for iface in interfaces {
            var mreq = ip_mreq()
            _ = inet_pton(AF_INET, group, &mreq.imr_multiaddr)
            _ = inet_pton(AF_INET, iface.ip, &mreq.imr_interface)
            _ = setsockopt(fd, Int32(IPPROTO_IP), IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))
        }
        var ttl: UInt8 = 1
        _ = setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
        var loop: UInt8 = 1
        _ = setsockopt(fd, Int32(IPPROTO_IP), IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
        return fd
    }

    private var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    func start() {
        lock.lock(); running = true; lock.unlock()
        let thread = Thread { [weak self] in self?.receiveLoop() }
        thread.name = "Camera IP receive"
        thread.start()
    }

    func stop() {
        lock.lock(); running = false; lock.unlock()
    }

    /// Send `text` to the cameras on every chosen interface.
    func send(_ text: String) throws {
        let data = Data(text.utf8)
        lock.lock(); sentPayloads.insert(data); lock.unlock()

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = CameraIP.portCmd.bigEndian
        _ = inet_pton(AF_INET, CameraIP.groupCmd, &dest.sin_addr)

        var sentCount = 0
        var lastError: Int32 = 0
        for iface in interfaces {
            var ifaceAddr = in_addr()
            _ = inet_pton(AF_INET, iface.ip, &ifaceAddr)
            _ = setsockopt(cmdFD, Int32(IPPROTO_IP), IP_MULTICAST_IF, &ifaceAddr, socklen_t(MemoryLayout<in_addr>.size))
            let fd = cmdFD
            let n: Int = data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Int in
                withUnsafePointer(to: &dest) { destPtr in
                    destPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, buf.baseAddress, buf.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if n >= 0 { sentCount += 1 } else { lastError = errno }
        }
        if sentCount == 0 {
            var message = "Couldn't send on the network (\(errnoText(lastError)))."
            if [EHOSTUNREACH, EPERM, EACCES, ENETUNREACH].contains(lastError) {
                message += " " + localNetworkHint
            }
            throw LinkError(message: message)
        }
    }

    private func receiveLoop() {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while isRunning {
            var fds: [pollfd] = [pollfd(fd: cmdFD, events: Int16(POLLIN), revents: 0)]
            if altFD >= 0 { fds.append(pollfd(fd: altFD, events: Int16(POLLIN), revents: 0)) }
            let ready = poll(&fds, nfds_t(fds.count), 300)
            if ready <= 0 { continue }
            for entry in fds where (entry.revents & Int16(POLLIN)) != 0 {
                var from = sockaddr_in()
                var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
                let capacity = buffer.count
                let n: Int = buffer.withUnsafeMutableBytes { raw -> Int in
                    withUnsafeMutablePointer(to: &from) { fromPtr in
                        fromPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            recvfrom(entry.fd, raw.baseAddress, capacity, 0, sa, &fromLength)
                        }
                    }
                }
                if n <= 0 { continue }
                let data = Data(buffer[0..<n])
                lock.lock(); let isOurs = sentPayloads.contains(data); lock.unlock()
                if isOurs { continue }
                let text = String(decoding: data, as: UTF8.self)
                if CameraIP.isRequest(text) { continue }
                let source = "\(IPv4.string(from.sin_addr)):\(UInt16(bigEndian: from.sin_port))"
                onDatagram?(text, source)
            }
        }
    }
}
