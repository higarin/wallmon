import AppKit
import XCTest
@testable import WallmonUI

@MainActor
final class DesktopWindowTests: XCTestCase {
    func testWindowAttributes() {
        let w = DesktopWindow(frame: NSRect(x: 0, y: 0, width: 400, height: 300), background: .red)
        XCTAssertEqual(w.level.rawValue, Int(CGWindowLevelForKey(.desktopWindow)))
        XCTAssertLessThan(w.level.rawValue, Int(CGWindowLevelForKey(.desktopIconWindow)))
        XCTAssertEqual(w.styleMask, .borderless)
        XCTAssertTrue(w.isOpaque)
        XCTAssertFalse(w.hasShadow)
        XCTAssertTrue(w.ignoresMouseEvents)
        XCTAssertFalse(w.canBecomeKey)
        XCTAssertFalse(w.canBecomeMain)
        XCTAssertEqual(w.collectionBehavior, [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone])
        XCTAssertTrue(w.isExcludedFromWindowsMenu)
        XCTAssertFalse(w.hidesOnDeactivate)
        XCTAssertFalse(w.canHide)
        XCTAssertFalse(w.isReleasedWhenClosed)
        XCTAssertEqual(w.sharingType, .readOnly)
    }
}
