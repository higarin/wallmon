import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

final class DashboardLayoutTests: XCTestCase {
    private func text(tailscale: Bool = true, lan: Bool = true) -> DashboardText {
        var cfg = Config()
        cfg.showTailscaleIP = tailscale
        cfg.showLANIP = lan
        return DashboardText(snapshot: .sample(), config: cfg)
    }

    func testUnitFollowsTheTighterDimension() {
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 1728, height: 1117)), 1)
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 3456, height: 1117)), 1)
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 864, height: 1117)), 0.5)
    }

    func testReferenceGeometry() {
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text())
        XCTAssertEqual(l.title.top, 64)
        XCTAssertEqual(l.title.anchorX, 90)
        XCTAssertEqual(l.rule, CGRect(x: 90, y: 64 + 144 + 18, width: 220, height: 6))
        XCTAssertEqual(l.cpuChart.width, 780)
        XCTAssertEqual(l.cpuChart.height, 74)
        XCTAssertEqual(l.diskTrack.height, 30)
        XCTAssertEqual(l.cpuValue.anchorX, 90 + 780)
        XCTAssertEqual(l.cpuValue.top, l.cpuLabel.top - 6)
        XCTAssertEqual(l.memoryChart.minY - l.cpuChart.maxY, l.cpuChart.minY - l.cpuLabel.top + 46)
        XCTAssertEqual(l.timestamp.anchorX, 1728 - 60)
        XCTAssertEqual(l.timestamp.alignment, .right)
    }

    func testHiddenAddressLinesMoveRowsUp() {
        let both = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text())
        let none = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text(tailscale: false, lan: false))
        XCTAssertNil(none.tailscale)
        XCTAssertNil(none.lan)
        let lineStep = DashboardLayout.lineHeight("LAN", both.fonts.address) + 16
        XCTAssertEqual(both.cpuLabel.top - none.cpuLabel.top, 2 * lineStep, accuracy: 0.001)
        // The timestamp is anchored to the bottom and does not move.
        XCTAssertEqual(both.timestamp, none.timestamp)
    }

    func testNarrowDisplayClampsBarWidth() {
        let l = DashboardLayout(size: CGSize(width: 900, height: 1117), scale: 1, text: text())
        XCTAssertEqual(l.u, 900.0 / 1728)
        XCTAssertLessThanOrEqual(l.cpuChart.maxX, 900 - 90 * l.u + 0.001)
    }

    func testTextFramesAreSnappedToPixels() {
        for scale in [1.0, 2.0] as [CGFloat] {
            let l = DashboardLayout(size: CGSize(width: 1512, height: 982), scale: scale, text: text())
            for (s, font, slot) in [("Tailscale   100.1.2.3", l.fonts.address, l.tailscale!),
                                    ("18%", l.fonts.rowValue, l.cpuValue),
                                    ("Last updated 12:34:56", l.fonts.timestamp, l.timestamp)] {
                let r = l.textFrame(s, font: font, slot: slot)
                for v in [r.minX, r.minY, r.maxX, r.maxY] {
                    XCTAssertEqual((v * scale).rounded(), v * scale, accuracy: 1e-9, "\(s) @\(scale)x")
                }
            }
        }
    }

    func testRightAlignedFrameEndsAtAnchor() {
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text())
        let r = l.textFrame("18%", font: l.fonts.rowValue, slot: l.cpuValue)
        XCTAssertEqual(r.maxX, 870, accuracy: 0.5)
        let long = l.textFrame(String(repeating: "W", count: 200), font: l.fonts.rowValue, slot: l.cpuValue)
        XCTAssertEqual(long.width, 780, accuracy: 0.5)
        XCTAssertEqual(long.minX, 90, accuracy: 0.5)
    }
}

@MainActor
final class DashboardLayersTests: XCTestCase {
    func testSnapshotOnlyReplacesChangedStrings() {
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: Config())
        let s = Snapshot.sample()
        layers.apply(snapshot: s)
        XCTAssertEqual(layers.title.string as? String, "wallmon-sample")
        XCTAssertEqual(layers.cpuValue.string as? String, "18%")
        let titleString = layers.title.string as AnyObject
        let next = Snapshot(timestamp: s.timestamp.addingTimeInterval(2), cpuPercent: 42, memoryPercent: s.memoryPercent,
                            load: s.load, disk: s.disk, computerName: s.computerName, lanIP: s.lanIP,
                            tailscaleIP: s.tailscaleIP, cpuHistory: s.cpuHistory + [42],
                            memoryHistory: s.memoryHistory, historyCapacity: s.historyCapacity, interval: 2)
        layers.apply(snapshot: next)
        XCTAssertEqual(layers.cpuValue.string as? String, "42%")
        XCTAssertTrue((layers.title.string as AnyObject) === titleString, "unchanged title must not be reassigned")
    }

    func testConfigChangesColorsAndVisibility() {
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: Config())
        layers.apply(snapshot: .sample())
        XCTAssertFalse(layers.tailscale.isHidden)
        var cfg = Config()
        cfg.background = RGBColor(red: 0x10, green: 0x20, blue: 0x30)
        cfg.showTailscaleIP = false
        cfg.label = "renamed"
        layers.apply(config: cfg)
        XCTAssertTrue(layers.tailscale.isHidden)
        XCTAssertEqual(layers.title.string as? String, "renamed")
        XCTAssertEqual(layers.root.backgroundColor?.components?.map { ($0 * 255).rounded() }, [0x10, 0x20, 0x30, 255])
    }

    func testScaleChangeUpdatesContentsScale() {
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: Config())
        layers.apply(snapshot: .sample())
        XCTAssertEqual(layers.cpuChart.line.contentsScale, 2)
        layers.setSize(CGSize(width: 1920, height: 1080), scale: 1)
        XCTAssertEqual(layers.title.contentsScale, 1)
        XCTAssertEqual(layers.cpuChart.line.contentsScale, 1)
        XCTAssertEqual(layers.cpuChart.grid.frame.height, 1)
    }
}
