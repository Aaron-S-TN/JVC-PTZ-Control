import Darwin

enum LocalNetwork {
    /// True when one of this Mac's network connections is on the same network as the address.
    static func contains(_ host: String) -> Bool {
        var target = in_addr()
        guard inet_pton(AF_INET, host, &target) == 1 else { return false }

        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return true }
        defer { freeifaddrs(list) }

        var next = list
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = entry.ifa_netmask, ipv4(mask) != 0 else { continue }
            if ipv4(address) & ipv4(mask) == target.s_addr & ipv4(mask) { return true }
        }
        return false
    }

    private static func ipv4(_ pointer: UnsafeMutablePointer<sockaddr>) -> in_addr_t {
        pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
    }
}
