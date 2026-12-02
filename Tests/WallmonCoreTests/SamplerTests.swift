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

    func testResetCPUBaselineSkipsOneReadingWithoutTouchingHistory() {
        let queue = DispatchQueue(label: "sampler-reset-test")
        var snapshots: [Snapshot] = []
        let done = expectation(description: "three snapshots")
        var sampler: Sampler!
        sampler = Sampler(interval: 1, handlerQueue: queue) { snap in
            snapshots.append(snap)
            // Reset right after the first valid CPU reading, as a wake from sleep would.
            if snapshots.count == 2 { sampler.resetCPUBaseline() }
            if snapshots.count == 4 { done.fulfill() }
        }
        sampler.start()
        wait(for: [done], timeout: 8)
        sampler.stop()

        queue.sync {
            XCTAssertNotNil(snapshots[1].cpuPercent)
            XCTAssertNil(snapshots[2].cpuPercent, "first reading after a reset only records a baseline")
            XCTAssertEqual(snapshots[2].cpuHistory, snapshots[1].cpuHistory)
            XCTAssertNotNil(snapshots[3].cpuPercent)
            XCTAssertEqual(snapshots[3].cpuHistory.count, 2)
        }
    }
}
