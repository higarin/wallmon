import Darwin

/// An IPv4 address as a host-order integer, or an IPv6 address as its 16 raw bytes in network order.
public enum IPAddress: Equatable, Hashable, Sendable, CustomStringConvertible {
    case v4(UInt32) // host byte order
    case v6([UInt8]) // 16 bytes

    /// Parses dotted-quad IPv4 or textual IPv6 notation.
    public init?(_ text: String) {
        var a4 = in_addr()
        if inet_pton(AF_INET, text, &a4) == 1 {
            self = .v4(UInt32(bigEndian: a4.s_addr))
            return
        }
        var a6 = in6_addr()
        if inet_pton(AF_INET6, text, &a6) == 1 {
            self = .v6(withUnsafeBytes(of: &a6) { Array($0) })
            return
        }
        return nil
    }

    public var description: String {
        switch self {
        case .v4(let v):
            return "\(v >> 24 & 0xFF).\(v >> 16 & 0xFF).\(v >> 8 & 0xFF).\(v & 0xFF)"
        case .v6(let bytes):
            var a6 = in6_addr()
            withUnsafeMutableBytes(of: &a6) { $0.copyBytes(from: bytes.prefix(16)) }
            var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &a6, &buf, socklen_t(buf.count)) != nil else { return "?" }
            return String(cString: buf)
        }
    }

    /// Whether the address lies in `network/prefixLength` of the same family.
    public func isIn(_ network: IPAddress, prefixLength: Int) -> Bool {
        switch (self, network) {
        case let (.v4(a), .v4(n)):
            guard prefixLength > 0 else { return true }
            let mask = UInt32.max << UInt32(32 - min(32, prefixLength))
            return a & mask == n & mask
        case let (.v6(a), .v6(n)):
            guard a.count >= 16, n.count >= 16 else { return false }
            var remaining = prefixLength
            for i in 0..<16 where remaining > 0 {
                let bits = min(8, remaining)
                let mask = UInt8(0xFF) << UInt8(8 - bits)
                if a[i] & mask != n[i] & mask { return false }
                remaining -= bits
            }
            return true
        default:
            return false
        }
    }
}

/// One address entry of a network interface, as listed by `getifaddrs`.
public struct InterfaceAddress: Equatable, Sendable {
    public struct Flags: OptionSet, Equatable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        public static let up = Flags(rawValue: UInt32(IFF_UP))
        public static let running = Flags(rawValue: UInt32(IFF_RUNNING))
        public static let loopback = Flags(rawValue: UInt32(IFF_LOOPBACK))
        public static let pointToPoint = Flags(rawValue: UInt32(IFF_POINTOPOINT))
    }

    public var name: String
    public var flags: Flags
    public var address: IPAddress

    public init(name: String, flags: Flags, address: IPAddress) {
        self.name = name
        self.flags = flags
        self.address = address
    }
}

/// The LAN and Tailscale addresses shown on the dashboard.
public struct NetworkAddresses: Equatable, Sendable {
    public var lan: IPAddress?
    public var tailscale: IPAddress?

    public init(lan: IPAddress?, tailscale: IPAddress?) {
        self.lan = lan
        self.tailscale = tailscale
    }

    static let linkLocalV4 = IPAddress("169.254.0.0")!
    static let cgnatV4 = IPAddress("100.64.0.0")!
    static let tailscaleV6 = IPAddress("fd7a:115c:a1e0::")!

    /// Picks both addresses from the machine's current interface list.
    public static func current() -> NetworkAddresses {
        let list = listInterfaceAddresses()
        return NetworkAddresses(lan: selectLAN(list), tailscale: selectTailscale(list))
    }

    /// Picks the LAN address: an up, running, non-loopback, non-point-to-point IPv4 address on an
    /// `en*` interface outside 169.254.0.0/16, preferring `en0` and then the lowest interface number.
    public static func selectLAN(_ list: [InterfaceAddress]) -> IPAddress? {
        let candidates = list.filter { entry in
            guard case .v4 = entry.address,
                  entry.flags.contains([.up, .running]),
                  !entry.flags.contains(.loopback), !entry.flags.contains(.pointToPoint),
                  entry.name.hasPrefix("en"),
                  !entry.address.isIn(linkLocalV4, prefixLength: 16) else { return false }
            return true
        }
        // Stable on ties, so the first address listed for an interface wins.
        let best = candidates.enumerated().min { lhs, rhs in
            let l = interfaceNumber(lhs.element.name, prefix: "en")
            let r = interfaceNumber(rhs.element.name, prefix: "en")
            return l != r ? l < r : lhs.offset < rhs.offset
        }
        return best?.element.address
    }

    /// Picks the Tailscale address: an IPv4 address in 100.64.0.0/10 on a `utun*` interface,
    /// preferring an interface that also carries a fd7a:115c:a1e0::/48 address.
    public static func selectTailscale(_ list: [InterfaceAddress]) -> IPAddress? {
        let candidates = list.filter {
            guard case .v4 = $0.address else { return false }
            return $0.name.hasPrefix("utun") && $0.address.isIn(cgnatV4, prefixLength: 10)
        }
        let tailscaleInterfaces = Set(list.filter {
            $0.name.hasPrefix("utun") && $0.address.isIn(tailscaleV6, prefixLength: 48)
        }.map(\.name))
        let preferred = candidates.first { tailscaleInterfaces.contains($0.name) }
        return (preferred ?? candidates.first)?.address
    }

    /// The numeric suffix of names like `en0`; names without one sort after every numbered name.
    static func interfaceNumber(_ name: String, prefix: String) -> Int {
        Int(name.dropFirst(prefix.count)) ?? Int.max
    }

    /// Every IPv4 and IPv6 address currently assigned, in kernel order.
    public static func listInterfaceAddresses() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var result: [InterfaceAddress] = []
        var cursor = head
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let sa = ifa.pointee.ifa_addr else { continue }
            let address: IPAddress
            switch Int32(sa.pointee.sa_family) {
            case AF_INET:
                let s = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                address = .v4(UInt32(bigEndian: s))
            case AF_INET6:
                var a6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                address = .v6(withUnsafeBytes(of: &a6) { Array($0) })
            default:
                continue
            }
            result.append(InterfaceAddress(name: String(cString: ifa.pointee.ifa_name),
                                           flags: .init(rawValue: ifa.pointee.ifa_flags),
                                           address: address))
        }
        return result
    }
}
