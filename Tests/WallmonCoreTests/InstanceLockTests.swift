import XCTest
@testable import WallmonCore

final class InstanceLockTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("wallmon-lock-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testCreatesMissingDirectory() throws {
        let path = dir.appendingPathComponent("nested/wallmon.lock").path
        let lock = try InstanceLock(path: path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        withExtendedLifetime(lock) {}
    }

    func testSecondAcquireFailsWhileHeld() throws {
        let path = dir.appendingPathComponent("wallmon.lock").path
        let first = try InstanceLock(path: path)
        XCTAssertThrowsError(try InstanceLock(path: path)) { error in
            XCTAssertEqual(error as? InstanceLock.Failure, .held)
        }
        withExtendedLifetime(first) {}
    }

    func testReleasedOnDeinit() throws {
        let path = dir.appendingPathComponent("wallmon.lock").path
        var first: InstanceLock? = try InstanceLock(path: path)
        XCTAssertNotNil(first)
        first = nil
        XCTAssertNoThrow(try InstanceLock(path: path))
    }
}
