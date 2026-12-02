import XCTest
@testable import WallmonCore

final class DashboardTextTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func snapshot(cpu: Double? = 12.4, mem: Double? = 61.6, disk: DiskUsage? = DiskUsage(usedPercent: 47.5, freeBytes: 512_300_000_000),
                          load: LoadAverage? = LoadAverage(one: 1.234, five: 2, fifteen: 0.005),
                          lan: IPAddress? = IPAddress("192.168.1.2"), tailscale: IPAddress? = IPAddress("100.78.58.99")) -> Snapshot {
        Snapshot(timestamp: Date(timeIntervalSince1970: 3600 * 13 + 60 * 4 + 5), cpuPercent: cpu, memoryPercent: mem,
                 load: load, disk: disk, computerName: "m1", lanIP: lan, tailscaleIP: tailscale,
                 cpuHistory: [], memoryHistory: [], historyCapacity: 300, interval: 2)
    }

    func testFormatsLikeV0() {
        let t = DashboardText(snapshot: snapshot(), config: Config(), calendar: utc)
        XCTAssertEqual(t.title, "m1")
        XCTAssertEqual(t.tailscaleLine, "Tailscale   100.78.58.99")
        XCTAssertEqual(t.lanLine, "LAN   192.168.1.2")
        XCTAssertEqual(t.cpuValue, "12%")
        XCTAssertEqual(t.memoryValue, "62%")
        XCTAssertEqual(t.diskValue, "48%  ·  Free 512 GB")
        XCTAssertEqual(t.diskFraction!, 0.475, accuracy: 1e-9)
        XCTAssertEqual(t.loadLine, "Load Average   1.23   2.00   0.01")
        XCTAssertEqual(t.timestamp, "Last updated 13:04:05")
    }

    func testMissingValuesShowDash() {
        let t = DashboardText(snapshot: snapshot(cpu: nil, mem: nil, disk: nil, load: nil, lan: nil, tailscale: nil),
                              config: Config(), calendar: utc)
        XCTAssertEqual(t.cpuValue, "-")
        XCTAssertEqual(t.memoryValue, "-")
        XCTAssertEqual(t.diskValue, "-")
        XCTAssertNil(t.diskFraction)
        XCTAssertEqual(t.loadLine, "Load Average   -")
        XCTAssertNil(t.tailscaleLine)
        XCTAssertNil(t.lanLine)
    }

    func testConfigControlsTitleAndAddressLines() {
        var cfg = Config()
        cfg.label = "build-01"
        cfg.showTailscaleIP = false
        cfg.showLANIP = false
        let t = DashboardText(snapshot: snapshot(), config: cfg, calendar: utc)
        XCTAssertEqual(t.title, "build-01")
        XCTAssertNil(t.tailscaleLine)
        XCTAssertNil(t.lanLine)
    }

    func testChartPointsAreRightAligned() {
        let p = ChartGeometry.points(series: [0, 50, 100], capacity: 5, width: 100, height: 10)
        XCTAssertEqual(p, [CGPoint(x: 50, y: 0), CGPoint(x: 75, y: 5), CGPoint(x: 100, y: 10)])
    }

    func testChartPointsClampAndKeepNewest() {
        let p = ChartGeometry.points(series: [10, 20, -5, 150], capacity: 3, width: 20, height: 100)
        XCTAssertEqual(p, [CGPoint(x: 0, y: 20), CGPoint(x: 10, y: 0), CGPoint(x: 20, y: 100)])
        XCTAssertEqual(ChartGeometry.points(series: [], capacity: 300, width: 780, height: 74), [])
    }
}
