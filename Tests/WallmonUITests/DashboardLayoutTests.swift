import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

final class DashboardLayoutTests: XCTestCase {
    private func text(tailscale: Bool = true, lan: Bool = true, title: String? = nil) -> DashboardText {
        var cfg = Config()
        cfg.label = title
        cfg.showTailscaleIP = tailscale
        cfg.showLANIP = lan
        return DashboardText(snapshot: .sample(), config: cfg)
    }

    func testUnitFollowsTheTighterDimension() {
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 1728, height: 1117)), 1)
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 3456, height: 1117)), 1)
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 864, height: 1117)), 0.5)
    }

    func testUnitNeverExceedsOneOnLargerDisplays() {
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 5120, height: 2880)), 1.0)
        XCTAssertEqual(DashboardLayout.unit(for: CGSize(width: 1728, height: 1117)), 1.0)
    }

    func testPanelFitsTheHeightCapWithFullText() {
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text(), position: .bottomLeft)
        XCTAssertNotNil(l.tailscale)
        XCTAssertNotNil(l.lan)
        XCTAssertLessThanOrEqual(l.panelFrame.height, 450)
        // Larger displays keep the reference panel size instead of scaling it up.
        for size in [CGSize(width: 2560, height: 1440), CGSize(width: 5120, height: 2880)] {
            let large = DashboardLayout(size: size, scale: 2, text: text(), position: .bottomLeft)
            XCTAssertEqual(large.panelFrame.size, l.panelFrame.size, "\(size)")
            XCTAssertEqual(large.panelFrame.minX, 90, "\(size)")
            XCTAssertEqual(large.panelFrame.maxY, size.height - 64, accuracy: 0.001, "\(size)")
        }
    }

    func testPanelHugsEachCornerWithTheRealContentHeight() {
        let W: CGFloat = 1728, H: CGFloat = 1117
        for position in [PanelPosition.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let l = DashboardLayout(size: CGSize(width: W, height: H), scale: 2, text: text(), position: position)
            let p = l.panelFrame
            switch position {
            case .topLeft, .bottomLeft: XCTAssertEqual(p.minX, 90, "\(position)")
            case .topRight, .bottomRight: XCTAssertEqual(p.maxX, W - 90, accuracy: 0.001, "\(position)")
            }
            switch position {
            case .topLeft, .topRight:
                XCTAssertEqual(p.minY, 64, "\(position)")
                XCTAssertLessThanOrEqual(p.maxY, 64 + 450, "\(position)")
            case .bottomLeft, .bottomRight:
                XCTAssertEqual(p.maxY, H - 64, accuracy: 0.001, "\(position)")
                XCTAssertGreaterThanOrEqual(p.minY, H - 64 - 450, "\(position)")
            }
            // The panel spans the content exactly: the title starts it and the timestamp closes it.
            let tsH = DashboardLayout.lineHeight("Last updated 00:00:00", l.fonts.timestamp)
            XCTAssertEqual(l.title.top, p.minY, accuracy: 0.001, "\(position)")
            XCTAssertEqual(l.timestamp.top + tsH, p.maxY, accuracy: 0.001, "\(position)")
        }
    }

    func testReferenceGeometry() {
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text(), position: .topLeft)
        XCTAssertEqual(l.position, .topLeft)
        XCTAssertEqual(l.title.top, 64)
        XCTAssertEqual(l.title.anchorX, 90)
        XCTAssertEqual(l.title.maxWidth, 1728 - 2 * 90)
        XCTAssertEqual(l.tailscale?.maxWidth, 780)
        let titleH = DashboardLayout.lineHeight("wallmon-sample", l.fonts.title)
        XCTAssertEqual(l.rule.minX, 90)
        XCTAssertEqual(l.rule.minY, 64 + titleH + 8, accuracy: 0.001)
        XCTAssertEqual(l.rule.width, 220)
        XCTAssertEqual(l.rule.height, 4)
        XCTAssertEqual(l.tailscale!.top, l.rule.minY + 18, accuracy: 0.001)
        let addressH = DashboardLayout.lineHeight("LAN", l.fonts.address)
        XCTAssertEqual(l.cpuLabel.top, l.lan!.top + addressH + 5 + 10, accuracy: 0.001)
        let headerH = DashboardLayout.lineHeight("0%", l.fonts.rowValue)
        XCTAssertEqual(l.cpuChart.minY, l.cpuLabel.top + headerH + 4, accuracy: 0.001)
        XCTAssertEqual(l.cpuChart.width, 780)
        XCTAssertEqual(l.cpuChart.height, DashboardLayout.chartHeight)
        XCTAssertEqual(l.memoryChart.height, DashboardLayout.chartHeight)
        XCTAssertEqual(l.diskTrack.height, 14)
        XCTAssertEqual(l.cpuValue.anchorX, 90 + 780)
        XCTAssertEqual(l.cpuValue.top, l.cpuLabel.top - 6)
        XCTAssertEqual(l.memoryLabel.top, l.cpuChart.maxY + 10, accuracy: 0.001)
        XCTAssertEqual(l.memoryChart.minY - l.cpuChart.maxY, l.cpuChart.minY - l.cpuLabel.top + 10, accuracy: 0.001)
        XCTAssertEqual(l.load.top, l.diskTrack.maxY + 10 + 2, accuracy: 0.001)
        // The timestamp sits inside the panel, right-aligned below the load line.
        let loadH = DashboardLayout.lineHeight("Load Average   0.00   0.00   0.00", l.fonts.load)
        let tsH = DashboardLayout.lineHeight("Last updated 00:00:00", l.fonts.timestamp)
        XCTAssertEqual(l.timestamp.anchorX, 90 + 780)
        XCTAssertEqual(l.timestamp.alignment, .right)
        XCTAssertEqual(l.timestamp.top, l.load.top + loadH + 4, accuracy: 0.001)
        XCTAssertEqual(l.panelFrame, CGRect(x: 90, y: 64, width: 780, height: l.timestamp.top + tsH - 64))
    }

    func testPanelSitsInTheConfiguredCorner() {
        let W: CGFloat = 1728, H: CGFloat = 1117
        for position in [PanelPosition.topLeft, .topRight, .bottomLeft, .bottomRight] {
            // A title narrower than the panel, so the title and rule stay inside it in every corner.
            let l = DashboardLayout(size: CGSize(width: W, height: H), scale: 2, text: text(title: "m1"), position: position)
            let p = l.panelFrame
            switch position {
            case .topLeft, .bottomLeft: XCTAssertEqual(p.minX, 90, accuracy: 1, "\(position)")
            case .topRight, .bottomRight: XCTAssertEqual(p.maxX, W - 90, accuracy: 1, "\(position)")
            }
            switch position {
            case .topLeft, .topRight: XCTAssertEqual(p.minY, 64, accuracy: 1, "\(position)")
            case .bottomLeft, .bottomRight: XCTAssertEqual(p.maxY, H - 64, accuracy: 1, "\(position)")
            }
            XCTAssertEqual(p.width, 780, "\(position)")
            for (name, r) in [("rule", l.rule), ("cpuChart", l.cpuChart), ("memoryChart", l.memoryChart),
                              ("diskTrack", l.diskTrack)] {
                XCTAssertTrue(p.contains(r), "\(name) must be inside the panel at \(position)")
            }
            XCTAssertEqual(l.title.anchorX, p.minX, "\(position)")
            XCTAssertEqual(l.rule.minX, p.minX, "\(position)")
            XCTAssertEqual(l.title.top, p.minY, "\(position)")
            XCTAssertEqual(l.timestamp.anchorX, p.maxX, "\(position)")
            let ts = l.textFrame("Last updated 12:34:56", font: l.fonts.timestamp, slot: l.timestamp)
            XCTAssertEqual(ts.maxY, p.maxY, accuracy: 1, "timestamp closes the panel at \(position)")
        }
    }

    func testLongTitleIsNotTruncatedToThePanelWidth() {
        let W: CGFloat = 1728, H: CGFloat = 1117
        let name = "Somebody's MacBook Pro in the Living Room"
        let width = ceil(NSAttributedString(string: name, attributes: [.font: DashboardFonts(u: 1).title]).size().width)
        XCTAssertGreaterThan(width, 780)
        XCTAssertLessThan(width, W - 2 * 90)
        for position in [PanelPosition.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let l = DashboardLayout(size: CGSize(width: W, height: H), scale: 2, text: text(title: name), position: position)
            let frame = l.textFrame(name, font: l.fonts.title, slot: l.title)
            XCTAssertEqual(frame.width, width, accuracy: 0.5, "the whole title must be shown at \(position)")
            XCTAssertEqual(l.rule.minX, l.title.anchorX, "the rule starts where the title starts at \(position)")
            XCTAssertEqual(l.panelFrame.width, 780, "\(position)")
            switch position {
            case .topLeft, .bottomLeft:
                XCTAssertEqual(frame.minX, 90, accuracy: 0.5, "\(position)")
            case .topRight, .bottomRight:
                XCTAssertEqual(frame.maxX, W - 90, accuracy: 0.5, "the title must end at the panel's right edge at \(position)")
            }
            XCTAssertGreaterThanOrEqual(frame.minX, 90 - 0.5, "\(position)")
            XCTAssertLessThanOrEqual(frame.maxX, W - 90 + 0.5, "\(position)")
        }
    }

    func testOverlongTitleIsTruncatedBetweenTheMargins() {
        let W: CGFloat = 1728
        let name = String(repeating: "W", count: 60)
        for position in [PanelPosition.bottomLeft, .bottomRight] {
            let l = DashboardLayout(size: CGSize(width: W, height: 1117), scale: 2, text: text(title: name), position: position)
            let frame = l.textFrame(name, font: l.fonts.title, slot: l.title)
            XCTAssertEqual(frame.minX, 90, accuracy: 0.5, "\(position)")
            XCTAssertEqual(frame.maxX, W - 90, accuracy: 0.5, "\(position)")
        }
    }

    func testDefaultPositionIsBottomLeft() {
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text())
        XCTAssertEqual(l.position, .bottomLeft)
        XCTAssertEqual(l.panelFrame.minX, 90)
        XCTAssertEqual(l.panelFrame.maxY, 1117 - 64, accuracy: 0.001)
    }

    func testPanelKeepsTheSameShapeInEveryCorner() {
        let size = CGSize(width: 1728, height: 1117)
        let ref = DashboardLayout(size: size, scale: 2, text: text(), position: .topLeft)
        for position in [PanelPosition.topRight, .bottomLeft, .bottomRight] {
            let l = DashboardLayout(size: size, scale: 2, text: text(), position: position)
            let dx = l.panelFrame.minX - ref.panelFrame.minX, dy = l.panelFrame.minY - ref.panelFrame.minY
            XCTAssertEqual(l.panelFrame.size, ref.panelFrame.size)
            XCTAssertEqual(l.cpuChart, ref.cpuChart.offsetBy(dx: dx, dy: dy))
            XCTAssertEqual(l.diskTrack, ref.diskTrack.offsetBy(dx: dx, dy: dy))
            XCTAssertEqual(l.load.top - ref.load.top, dy, accuracy: 0.001)
            XCTAssertEqual(l.timestamp.anchorX - ref.timestamp.anchorX, dx, accuracy: 0.001)
            XCTAssertEqual(l.timestamp.top - ref.timestamp.top, dy, accuracy: 0.001)
        }
    }

    func testHiddenAddressLinesMoveRowsUp() {
        let size = CGSize(width: 1728, height: 1117)
        let both = DashboardLayout(size: size, scale: 2, text: text(), position: .topLeft)
        let none = DashboardLayout(size: size, scale: 2, text: text(tailscale: false, lan: false), position: .topLeft)
        XCTAssertNil(none.tailscale)
        XCTAssertNil(none.lan)
        let lineStep = DashboardLayout.lineHeight("LAN", both.fonts.address) + 5
        XCTAssertEqual(both.cpuLabel.top - none.cpuLabel.top, 2 * lineStep, accuracy: 0.001)
        // The timestamp is part of the panel and moves up with the rows; the panel shrinks.
        XCTAssertEqual(both.timestamp.top - none.timestamp.top, 2 * lineStep, accuracy: 0.001)
        XCTAssertEqual(both.timestamp.anchorX, none.timestamp.anchorX)
        XCTAssertEqual(both.panelFrame.height - none.panelFrame.height, 2 * lineStep, accuracy: 0.001)

        // Anchored to a bottom corner, the panel keeps its bottom edge and the title moves down instead.
        let bothB = DashboardLayout(size: size, scale: 2, text: text(), position: .bottomLeft)
        let noneB = DashboardLayout(size: size, scale: 2, text: text(tailscale: false, lan: false), position: .bottomLeft)
        XCTAssertEqual(bothB.panelFrame.maxY, noneB.panelFrame.maxY, accuracy: 0.001)
        XCTAssertEqual(bothB.timestamp, noneB.timestamp)
        XCTAssertEqual(bothB.cpuLabel.top, noneB.cpuLabel.top, accuracy: 0.001)
        XCTAssertEqual(noneB.title.top - bothB.title.top, 2 * lineStep, accuracy: 0.001)
    }

    func testNarrowDisplayClampsBarWidth() {
        for position in [PanelPosition.topLeft, .bottomRight] {
            let l = DashboardLayout(size: CGSize(width: 900, height: 1117), scale: 1, text: text(), position: position)
            XCTAssertEqual(l.u, 900.0 / 1728)
            XCTAssertLessThanOrEqual(l.cpuChart.maxX, 900 - 90 * l.u + 0.001)
            XCTAssertGreaterThanOrEqual(l.panelFrame.minX, 90 * l.u - 0.001)
        }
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
        let l = DashboardLayout(size: CGSize(width: 1728, height: 1117), scale: 2, text: text(), position: .topLeft)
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

    func testPositionOnlyChangeMovesThePanel() {
        var cfg = Config()
        cfg.position = .topLeft
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: cfg)
        layers.apply(snapshot: .sample())
        XCTAssertEqual(layers.title.frame.minY, 64, accuracy: 1)
        XCTAssertEqual(layers.cpuChart.frame.minX, 90, accuracy: 1)
        let topLeftTitle = layers.title.frame
        cfg.position = .bottomRight
        layers.apply(config: cfg)
        XCTAssertEqual(layers.cpuChart.frame.maxX, 1728 - 90, accuracy: 1)
        // The sample title is narrower than the panel, so it starts at the panel's left edge.
        XCTAssertEqual(layers.title.frame.minX, 1728 - 90 - 780, accuracy: 1)
        XCTAssertEqual(layers.title.string as? String, "wallmon-sample")
        XCTAssertEqual(layers.rule.frame.minX, layers.title.frame.minX, accuracy: 1)
        XCTAssertNotEqual(layers.title.frame.minY, topLeftTitle.minY)
        XCTAssertEqual(layers.timestamp.frame.maxX, 1728 - 90, accuracy: 1)
        XCTAssertEqual(layers.timestamp.frame.maxY, 1117 - 64, accuracy: 1)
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

    func testChartGridLineMarksHalfOfTheLaidOutChartHeight() {
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: Config())
        layers.apply(snapshot: .sample())
        for chart in [layers.cpuChart, layers.memoryChart] {
            XCTAssertEqual(chart.frame.height, DashboardLayout.chartHeight, accuracy: 0.5)
            XCTAssertFalse(chart.grid.isHidden)
            // One device pixel whose bottom edge is the 50% line.
            XCTAssertEqual(chart.grid.frame.height, 0.5, accuracy: 0.001)
            XCTAssertEqual(chart.grid.frame.maxY, chart.bounds.height / 2, accuracy: 0.25)
        }
    }

    func testRuleIsAPillOfItsOwnHeight() {
        let layers = DashboardLayers(size: CGSize(width: 1728, height: 1117), scale: 2, config: Config())
        layers.apply(snapshot: .sample())
        XCTAssertEqual(layers.rule.frame.height, 4, accuracy: 0.5)
        XCTAssertEqual(layers.rule.cornerRadius, layers.rule.frame.height / 2)
    }
}
