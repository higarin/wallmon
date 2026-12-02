import AppKit
import XCTest
import WallmonCore
@testable import WallmonUI

final class DisplayPlanTests: XCTestCase {
    private let a = DisplayDescriptor(id: 1, frame: NSRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2)
    private let b = DisplayDescriptor(id: 2, frame: NSRect(x: 1728, y: 0, width: 1920, height: 1080), scale: 1)

    func testAddsRemovesAndUpdates() {
        var bScaled = b
        bScaled.scale = 2
        let plan = DisplayPlan.make(current: [1: a, 3: a], desired: [a, bScaled])
        XCTAssertEqual(plan.add, [bScaled])
        XCTAssertEqual(plan.remove, [3])
        XCTAssertEqual(plan.update, [])

        let resized = DisplayPlan.make(current: [1: a, 2: b], desired: [a, bScaled])
        XCTAssertEqual(resized.update, [bScaled])
        XCTAssertTrue(DisplayPlan.make(current: [1: a, 2: b], desired: [b, a]).isEmpty)
    }

    func testZeroDisplaysRemovesEverything() {
        let plan = DisplayPlan.make(current: [1: a, 2: b], desired: [])
        XCTAssertEqual(plan.remove, [1, 2])
        XCTAssertTrue(DisplayPlan.make(current: [:], desired: []).isEmpty)
    }

    func testSnappedFrameUsesDevicePixels() {
        let d = DisplayDescriptor(id: 1, frame: NSRect(x: 0.3, y: 10.26, width: 1511.6, height: 981.9), scale: 2)
        XCTAssertEqual(d.snappedFrame, NSRect(x: 0.5, y: 10.5, width: 1511.5, height: 981.5))
        let one = DisplayDescriptor(id: 1, frame: NSRect(x: 0.3, y: 0.6, width: 100.4, height: 50), scale: 1)
        XCTAssertEqual(one.snappedFrame, NSRect(x: 0, y: 1, width: 101, height: 50))
    }
}

@MainActor
final class DisplayManagerTests: XCTestCase {
    func testFollowsDisplayChangesIncludingZeroDisplays() {
        var screens: [DisplayDescriptor] = []
        let manager = DisplayManager(config: Config()) { screens }
        manager.reconcile(reason: "test")
        XCTAssertEqual(manager.displayIDs, [])
        // Sampling continues while there are no displays; the snapshot is kept for later windows.
        manager.show(.sample())

        screens = [DisplayDescriptor(id: 7, frame: NSRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2),
                   DisplayDescriptor(id: 9, frame: NSRect(x: 1728, y: 0, width: 1920, height: 1080), scale: 1)]
        manager.reconcile(reason: "test")
        XCTAssertEqual(manager.displayIDs, [7, 9])
        let second = manager.window(for: 9)!
        XCTAssertEqual(second.window.frame, NSRect(x: 1728, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(second.window.level, DesktopWindow.desktopLevel)

        // A scale change keeps the same window and updates every layer's contentsScale.
        screens[1].scale = 2
        screens[1].frame.size = NSSize(width: 1280, height: 720)
        manager.reconcile(reason: "test")
        XCTAssertTrue(manager.window(for: 9) === second)
        XCTAssertEqual(second.window.frame.size, NSSize(width: 1280, height: 720))
        XCTAssertEqual(second.view.dashboard.scale, 2)
        XCTAssertEqual(second.view.dashboard.size, NSSize(width: 1280, height: 720))
        XCTAssertEqual(second.view.dashboard.root.sublayers?.first?.contentsScale, 2)

        screens.removeFirst()
        manager.reconcile(reason: "test")
        XCTAssertEqual(manager.displayIDs, [9])

        screens = []
        manager.reconcile(reason: "test")
        XCTAssertEqual(manager.displayIDs, [])
        XCTAssertFalse(second.window.isVisible)
    }

    func testScreenParameterBurstIsDebounced() {
        let manager = DisplayManager(config: Config()) { [] }
        for _ in 0..<5 { manager.displaysChanged() }
        XCTAssertEqual(manager.reconcileCount, 0)
        let early = expectation(description: "not yet")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            XCTAssertEqual(manager.reconcileCount, 0)
            early.fulfill()
        }
        wait(for: [early], timeout: 1)
        let done = expectation(description: "debounced")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.fulfill() }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(manager.reconcileCount, 1)
    }
}
