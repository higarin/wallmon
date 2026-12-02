import XCTest
@testable import WallmonCore

private let lanFlags: InterfaceAddress.Flags = [.up, .running]
private let tunFlags: InterfaceAddress.Flags = [.up, .running, .pointToPoint]

private func entry(_ name: String, _ addr: String, _ flags: InterfaceAddress.Flags = lanFlags) -> InterfaceAddress {
    InterfaceAddress(name: name, flags: flags, address: IPAddress(addr)!)
}

final class IPAddressTests: XCTestCase {
    func testParseAndDescribe() {
        XCTAssertEqual(IPAddress("192.168.1.34")?.description, "192.168.1.34")
        XCTAssertEqual(IPAddress("fd7a:115c:a1e0::ef29:8177")?.description, "fd7a:115c:a1e0::ef29:8177")
        XCTAssertNil(IPAddress("300.1.1.1"))
        XCTAssertNil(IPAddress("en0"))
    }

    func testPrefixMembership() {
        let cgnat = IPAddress("100.64.0.0")!
        XCTAssertTrue(IPAddress("100.64.0.1")!.isIn(cgnat, prefixLength: 10))
        XCTAssertTrue(IPAddress("100.127.255.255")!.isIn(cgnat, prefixLength: 10))
        XCTAssertFalse(IPAddress("100.128.0.1")!.isIn(cgnat, prefixLength: 10))
        XCTAssertFalse(IPAddress("100.63.255.255")!.isIn(cgnat, prefixLength: 10))
        let ts6 = IPAddress("fd7a:115c:a1e0::")!
        XCTAssertTrue(IPAddress("fd7a:115c:a1e0:ab12::1")!.isIn(ts6, prefixLength: 48))
        XCTAssertFalse(IPAddress("fd7a:115c:a1e1::1")!.isIn(ts6, prefixLength: 48))
        XCTAssertFalse(IPAddress("100.64.0.1")!.isIn(ts6, prefixLength: 48))
    }

    func testShortIPv6ByteArrayIsNeverInANetwork() {
        let ts6 = IPAddress("fd7a:115c:a1e0::")!
        let short = IPAddress.v6([0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0])
        XCTAssertFalse(short.isIn(ts6, prefixLength: 48))
        XCTAssertFalse(ts6.isIn(short, prefixLength: 48))
        XCTAssertFalse(IPAddress.v6([]).isIn(.v6([]), prefixLength: 0))
    }
}

final class LANSelectionTests: XCTestCase {
    func testPrefersEn0() {
        let list = [
            entry("en5", "10.0.0.5"),
            entry("en0", "192.168.1.34"),
            entry("en1", "10.0.0.1"),
        ]
        XCTAssertEqual(NetworkAddresses.selectLAN(list), IPAddress("192.168.1.34"))
    }

    func testExcludesLinkLocal() {
        // en8 on m1 carries a self-assigned address; it must never be chosen.
        let list = [entry("en8", "169.254.169.52")]
        XCTAssertNil(NetworkAddresses.selectLAN(list))
        let withReal = [entry("en0", "169.254.1.1"), entry("en8", "169.254.169.52"), entry("en9", "10.1.2.3")]
        XCTAssertEqual(NetworkAddresses.selectLAN(withReal), IPAddress("10.1.2.3"))
    }

    func testFallsBackToLowestNumberedEn() {
        let list = [
            entry("en10", "10.0.0.10"),
            entry("en2", "10.0.0.2"),
            entry("en8", "169.254.169.52"),
            entry("en3", "10.0.0.3"),
        ]
        // Numeric, not lexicographic: en2 < en3 < en10.
        XCTAssertEqual(NetworkAddresses.selectLAN(list), IPAddress("10.0.0.2"))
    }

    func testFirstAddressOnInterfaceWins() {
        let list = [entry("en0", "192.168.1.34"), entry("en0", "192.168.1.99")]
        XCTAssertEqual(NetworkAddresses.selectLAN(list), IPAddress("192.168.1.34"))
    }

    func testSkipsDownNotRunningLoopbackPointToPointNonEnAndIPv6() {
        let list = [
            entry("en0", "192.168.1.34", [.up]),
            entry("en1", "192.168.1.35", [.running]),
            entry("en2", "192.168.1.36", [.up, .running, .loopback]),
            entry("en3", "192.168.1.37", tunFlags),
            entry("lo0", "127.0.0.1", [.up, .running, .loopback]),
            entry("bridge0", "192.168.2.1"),
            entry("utun1", "100.78.58.99", tunFlags),
            entry("en0", "fe80::1"),
            entry("en0", "2001:db8::1"),
        ]
        XCTAssertNil(NetworkAddresses.selectLAN(list))
    }

    func testNoCandidate() {
        XCTAssertNil(NetworkAddresses.selectLAN([]))
    }
}

final class TailscaleSelectionTests: XCTestCase {
    func testUtunWithCGNATAddress() {
        // Mirrors m1: utun0 has only link-local IPv6, utun1 is Tailscale.
        let list = [
            entry("en0", "192.168.1.34"),
            entry("utun0", "fe80::49f1:bc39:e722:3867", tunFlags),
            entry("utun1", "100.78.58.99", tunFlags),
            entry("utun1", "fe80::c80d:f2c9:5aa1:44c1", tunFlags),
            entry("utun1", "fd7a:115c:a1e0::ef29:8177", tunFlags),
        ]
        XCTAssertEqual(NetworkAddresses.selectTailscale(list), IPAddress("100.78.58.99"))
    }

    func testCGNATOnNonUtunIsIgnored() {
        let list = [entry("en0", "100.70.0.1"), entry("bridge0", "100.70.0.2")]
        XCTAssertNil(NetworkAddresses.selectTailscale(list))
    }

    func testAddressOutsideCGNATIsIgnored() {
        let list = [entry("utun2", "10.8.0.2", tunFlags), entry("utun3", "100.128.0.1", tunFlags)]
        XCTAssertNil(NetworkAddresses.selectTailscale(list))
    }

    func testPrefersInterfaceWithTailscaleIPv6() {
        let list = [
            entry("utun2", "100.100.1.1", tunFlags), // another VPN using CGNAT space
            entry("utun2", "fd00::1", tunFlags),
            entry("utun5", "100.78.58.99", tunFlags),
            entry("utun5", "fd7a:115c:a1e0::ef29:8177", tunFlags),
        ]
        XCTAssertEqual(NetworkAddresses.selectTailscale(list), IPAddress("100.78.58.99"))
    }

    func testTailscaleIPv6ListedBeforeIPv4StillCounts() {
        let list = [
            entry("utun5", "fd7a:115c:a1e0::ef29:8177", tunFlags),
            entry("utun2", "100.100.1.1", tunFlags),
            entry("utun5", "100.78.58.99", tunFlags),
        ]
        XCTAssertEqual(NetworkAddresses.selectTailscale(list), IPAddress("100.78.58.99"))
    }

    func testWithoutTailscaleIPv6FirstCandidateWins() {
        let list = [
            entry("utun3", "100.100.1.1", tunFlags),
            entry("utun1", "100.78.58.99", tunFlags),
        ]
        XCTAssertEqual(NetworkAddresses.selectTailscale(list), IPAddress("100.100.1.1"))
    }

    func testNoCandidate() {
        XCTAssertNil(NetworkAddresses.selectTailscale([]))
        let list = [
            entry("utun0", "fe80::1", tunFlags),
            entry("utun1", "fd7a:115c:a1e0::ef29:8177", tunFlags), // IPv4 disabled tailnet
            entry("en0", "192.168.1.34"),
        ]
        XCTAssertNil(NetworkAddresses.selectTailscale(list))
    }
}

final class InterfaceListingTests: XCTestCase {
    func testLiveListingContainsLoopback() {
        let list = NetworkAddresses.listInterfaceAddresses()
        XCTAssertTrue(list.contains { $0.name == "lo0" && $0.address == IPAddress("127.0.0.1") && $0.flags.contains(.loopback) })
    }
}
