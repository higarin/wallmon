import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

/// Regression tests for the vertically mirrored live dashboard.
///
/// The layout is computed in a top-left-origin space and DashboardLayers marks its root layer
/// `isGeometryFlipped`, but AppKit drives a layer-hosting view's backing layer from the view's
/// own `isFlipped`: with a non-flipped view it reset the root's flag when the layer was
/// assigned, and the window rendered the whole dashboard upside down. The offscreen PNG path
/// never caught it because it flips its bitmap context itself. These tests pin both halves of
/// the contract: the frames the layout produces, and the flipped geometry surviving into the
/// real view/window the app presents.
///
/// Only the window test can catch a flip regression, because it exercises the real view;
/// the frame tests pin the layout's top-left-origin conventions and pass either way.
@MainActor
final class DashboardOrientationTests: XCTestCase {
    private let size = CGSize(width: 1728, height: 1117)

    private func liveView(position: PanelPosition = .bottomLeft) -> DashboardView {
        var config = Config()
        config.position = position
        let view = DashboardView(frame: NSRect(origin: .zero, size: size), scale: 2, config: config)
        view.dashboard.apply(snapshot: .sample())
        return view
    }

    func testBackingLayerStaysGeometryFlippedInWindow() {
        let view = liveView()
        XCTAssertTrue(view.isFlipped)
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped,
                      "AppKit must not reset the dashboard root's flipped geometry")
        let window = DesktopWindow(frame: NSRect(origin: .zero, size: size), background: .black)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped)
        // The flag must also survive the window being shown, resized, and its backing
        // properties changing: AppKit re-derives the hosted layer's geometry at those
        // moments too, not only when the layer is first assigned.
        window.orderFrontRegardless()
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped, "after the window is shown")
        window.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped, "after the window is resized")
        view.viewDidChangeBackingProperties()
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped, "after backing properties change")
        view.dashboard.setSize(CGSize(width: 1280, height: 800), scale: 1)
        XCTAssertTrue(view.dashboard.root.isGeometryFlipped, "after the dashboard resizes")
    }

    func testTitleSitsAtTheTopOfATopAnchoredPanel() {
        let d = liveView(position: .topLeft).dashboard
        let H = size.height
        XCTAssertEqual(d.title.frame.minY, 64, accuracy: 1, "title must start at the panel's top edge")
        XCTAssertLessThan(d.rule.frame.minY, H * 0.35, "accent rule must be in the top region")
        XCTAssertLessThan(d.title.frame.minX, size.width * 0.1, "title must hug the left edge")
        XCTAssertGreaterThan(d.load.frame.minY, d.diskTrack.frame.maxY, "load average must sit below the disk bar")
        XCTAssertGreaterThan(d.timestamp.frame.minY, d.load.frame.maxY, "timestamp must sit below the load average")
        XCTAssertGreaterThan(d.timestampIcon.frame.minY, d.load.frame.maxY, "update icon must sit below the load average")
        XCTAssertEqual(d.timestampIcon.frame.minX, 90, accuracy: 1, "update icon must start at the panel's left edge")
        XCTAssertGreaterThan(d.timestamp.frame.minX, d.timestampIcon.frame.maxX, "timestamp must follow the update icon")
    }

    func testTimestampSitsAtTheBottomOfABottomAnchoredPanel() {
        let H = size.height, W = size.width
        for position in [PanelPosition.bottomLeft, .bottomRight] {
            let d = liveView(position: position).dashboard
            XCTAssertEqual(max(d.timestamp.frame.maxY, d.timestampIcon.frame.maxY), H - 64, accuracy: 1,
                           "timestamp row closes the panel at \(position)")
            XCTAssertGreaterThan(d.load.frame.minY, H * 0.75, "load average must be in the bottom region at \(position)")
            XCTAssertLessThan(d.title.frame.minY, d.rule.frame.minY, "title must sit above the rule at \(position)")
            let panelMaxX = position == .bottomLeft ? 90 + 780 : W - 90
            XCTAssertEqual(d.timestampIcon.frame.minX, panelMaxX - 780, accuracy: 1,
                           "update icon must start at the panel's left edge at \(position)")
            XCTAssertGreaterThan(d.timestamp.frame.minX, d.timestampIcon.frame.maxX, "timestamp must follow the update icon")
            XCTAssertEqual(d.cpuChart.frame.maxX, panelMaxX, accuracy: 1)
        }
    }

    func testRowsStackInOrderFromTheTop() {
        for position in [PanelPosition.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let d = liveView(position: position).dashboard
            let order: [(String, CALayer)] = [
                ("title", d.title), ("rule", d.rule),
                ("tailscale", d.tailscale), ("lan", d.lan),
                ("cpuChart", d.cpuChart), ("memoryChart", d.memoryChart), ("diskTrack", d.diskTrack),
                ("load", d.load), ("timestamp", d.timestamp),
            ]
            for (a, b) in zip(order, order.dropFirst()) {
                XCTAssertLessThanOrEqual(a.1.frame.minY, b.1.frame.minY,
                                         "\(a.0) must not start below \(b.0) at \(position)")
            }
            // Each label and value sits on the same row as its chart or bar, to its left.
            for (name, texts, graphic) in [("CPU", [d.cpuLabel, d.cpuValue], d.cpuChart),
                                           ("MEMORY", [d.memoryLabel, d.memoryValue], d.memoryChart),
                                           ("DISK", [d.diskLabel, d.diskValue], d.diskTrack)] as [(String, [CALayer], CALayer)] {
                for t in texts {
                    // The glyphs are cap-height centered, so the frame (which includes descenders) sits a little low.
                    XCTAssertLessThanOrEqual(abs(t.frame.midY - graphic.frame.midY), 10,
                                             "\(name) text must be centered on its row at \(position)")
                    XCTAssertLessThanOrEqual(t.frame.maxX, graphic.frame.minX, "\(name) text left of its chart at \(position)")
                }
            }
        }
    }

    func testChartGeometryIsZeroAtBottomFullAtTopNewestAtRight() {
        let pts = ChartGeometry.points(series: [0, 100], capacity: 2, width: 780, height: 74)
        XCTAssertEqual(pts.count, 2)
        XCTAssertEqual(pts[0].y, 0, accuracy: 0.001)    // 0% sits on the bottom axis
        XCTAssertEqual(pts[1].y, 74, accuracy: 0.001)   // 100% reaches the top
        XCTAssertEqual(pts[1].x, 780, accuracy: 0.001)  // newest sample at the right edge
    }

    /// The pure geometry above is y-up; the layer is what actually decides the orientation
    /// the user sees, by mapping points with `h - y`. Pin that mapping at the layer level.
    func testChartLayerMapsZeroToBottomFullToTopNewestToRight() throws {
        let chart = ChartLayer()
        let frame = CGRect(x: 0, y: 0, width: 780, height: 74)
        chart.setGeometry(frame: frame, u: 1, scale: 2)
        chart.setSeries([0, 100], capacity: 2)
        // The dot marks the newest sample: 100% at the top-right corner.
        XCTAssertEqual(chart.dot.position.x, frame.width, accuracy: 0.001, "newest sample at the right edge")
        XCTAssertEqual(chart.dot.position.y, 0, accuracy: 0.001, "100% at the top edge")
        // The stroke starts at the oldest sample: 0% on the bottom edge.
        var firstPoint: CGPoint?
        chart.line.path?.applyWithBlock { element in
            if firstPoint == nil { firstPoint = element.pointee.points[0] }
        }
        let start = try XCTUnwrap(firstPoint, "line path must have a first point")
        XCTAssertEqual(start.y, frame.height, accuracy: 0.001, "0% on the bottom edge")
        // The filled area reaches the bottom edge.
        let areaBox = try XCTUnwrap(chart.area.path?.boundingBoxOfPath, "area path must exist")
        XCTAssertEqual(areaBox.maxY, frame.height, accuracy: 0.001,
                       "area fill must touch the bottom edge")
    }
}
