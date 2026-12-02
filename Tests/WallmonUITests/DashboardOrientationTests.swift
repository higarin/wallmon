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
@MainActor
final class DashboardOrientationTests: XCTestCase {
    private let size = CGSize(width: 1728, height: 1117)

    private func liveView() -> DashboardView {
        let view = DashboardView(frame: NSRect(origin: .zero, size: size), scale: 2, config: Config())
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
    }

    func testTitleSitsInTopRegionAndLoadInBottomRegion() {
        let d = liveView().dashboard
        let H = size.height
        XCTAssertLessThan(d.title.frame.minY, H * 0.2, "title must be in the top region")
        XCTAssertLessThan(d.rule.frame.minY, H * 0.35, "accent rule must be in the top region")
        XCTAssertGreaterThan(d.load.frame.minY, H * 0.75, "load average must be in the bottom region")
        XCTAssertGreaterThan(d.timestamp.frame.minY, H * 0.75, "timestamp must be in the bottom region")
        XCTAssertGreaterThan(d.timestamp.frame.maxX, size.width * 0.9, "timestamp must hug the right edge")
    }

    func testRowsStackInOrderFromTheTop() {
        let d = liveView().dashboard
        let order: [(String, CALayer)] = [
            ("title", d.title), ("rule", d.rule),
            ("tailscale", d.tailscale), ("lan", d.lan),
            ("cpuLabel", d.cpuLabel), ("cpuChart", d.cpuChart),
            ("memoryLabel", d.memoryLabel), ("memoryChart", d.memoryChart),
            ("diskLabel", d.diskLabel), ("diskTrack", d.diskTrack),
            ("load", d.load),
        ]
        for (a, b) in zip(order, order.dropFirst()) {
            XCTAssertLessThanOrEqual(a.1.frame.minY, b.1.frame.minY,
                                     "\(a.0) must not start below \(b.0)")
        }
    }

    func testChartGeometryIsZeroAtBottomFullAtTopNewestAtRight() {
        let pts = ChartGeometry.points(series: [0, 100], capacity: 2, width: 780, height: 74)
        XCTAssertEqual(pts.count, 2)
        XCTAssertEqual(pts[0].y, 0, accuracy: 0.001)    // 0% sits on the bottom axis
        XCTAssertEqual(pts[1].y, 74, accuracy: 0.001)   // 100% reaches the top
        XCTAssertEqual(pts[1].x, 780, accuracy: 0.001)  // newest sample at the right edge
    }
}
