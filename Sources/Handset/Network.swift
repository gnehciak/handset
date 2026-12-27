import Foundation
import SystemConfiguration

struct Address: Hashable {
    let name: String, ip: String

    /// Every IPv4 address a phone could use, the most likely first.
    static func all() -> [Address] {
        var names: [String: String] = [:]
        for i in SCNetworkInterfaceCopyAll() as! [SCNetworkInterface] {
            if let b = SCNetworkInterfaceGetBSDName(i) as String?, let n = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? { names[b] = n }
        }
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var found: [(Int, Address)] = []
        for p in sequence(first: head, next: { $0?.pointee.ifa_next }) {
            guard let i = p?.pointee, let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  Int32(i.ifa_flags) & IFF_UP != 0, Int32(i.ifa_flags) & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host), dev = String(cString: i.ifa_name)
            if ip.hasPrefix("169.254.") { continue }
            let o = ip.split(separator: ".").compactMap { Int($0) }
            if dev.hasPrefix("en") { found.append((names[dev] == "Wi-Fi" ? 0 : 1, Address(name: names[dev] ?? dev, ip: ip))) }
            else if o.count == 4, o[0] == 100, (64...127).contains(o[1]) { found.append((2, Address(name: "Tailscale", ip: ip))) }
        }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
