import XCTest
@testable import WallmonCore

final class SamplerTests: XCTestCase {
    func testPublishesSnapshotsWithHistory() {
        let queue = DispatchQueue(label: "sampler-test")
        var snapshots: [Snapshot] = []
        let gotTwo = expectation(description: "two snapshots")
        let sampler = Sampler(interval: 1, handlerQueue: queue) { snap in
            snapshots.append(snap)
            if snapshots.count == 2 { gotTwo.fulfill() }
        }
        sampler.start()
        wait(for: [gotTwo], timeout: 5)
        sampler.stop()

        queue.sync {
            let first = snapshots[0], second = snapshots[1]
            // The first CPU reading only records a baseline.
            XCTAssertNil(first.cpuPercent)
            XCTAssertEqual(first.cpuHistory, [])
            XCTAssertNotNil(second.cpuPercent)
            XCTAssertEqual(second.cpuHistory.count, 1)
            XCTAssertEqual(second.memoryHistory.count, 2)
            XCTAssertEqual(second.historyCapacity, 300)
            XCTAssertEqual(second.interval, 1)
            // Slow values are present from the very first snapshot.
            XCTAssertNotNil(first.disk)
            XCTAssertFalse(first.computerName.isEmpty)
            XCTAssertLessThan(first.timestamp, second.timestamp)
        }
    }
}
