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

final class SuspendDetectorTests: XCTestCase {
    // 1 tick = 1 ns keeps the numbers readable.
    private let timebase = mach_timebase_info_data_t(numer: 1, denom: 1)
    private let second: UInt64 = 1_000_000_000

    func testFirstReadingNeverCounts() {
        var d = SuspendDetector(timebase: timebase)
        XCTAssertFalse(d.update(continuous: 100 * second, absolute: 10 * second))
    }

    func testAwakeIntervalIsNotASuspension() {
        var d = SuspendDetector(timebase: timebase)
        _ = d.update(continuous: 100 * second, absolute: 50 * second)
        XCTAssertFalse(d.update(continuous: 102 * second, absolute: 52 * second))
        // Sub-second drift stays below the threshold.
        XCTAssertFalse(d.update(continuous: 104 * second + second / 2, absolute: 54 * second))
    }

    func testGapOfAtLeastOneSecondIsASuspension() {
        var d = SuspendDetector(timebase: timebase)
        _ = d.update(continuous: 100 * second, absolute: 50 * second)
        XCTAssertTrue(d.update(continuous: 103 * second, absolute: 52 * second))
        // The baseline moves on, so the next awake interval is clean again.
        XCTAssertFalse(d.update(continuous: 105 * second, absolute: 54 * second))
    }

    func testTimebaseIsApplied() {
        // 125/3 ns per tick, as on Apple silicon: 24_000_000 ticks = 1 s.
        var d = SuspendDetector(timebase: mach_timebase_info_data_t(numer: 125, denom: 3))
        _ = d.update(continuous: 0, absolute: 0)
        XCTAssertFalse(d.update(continuous: 23_000_000, absolute: 0))
        _ = d.update(continuous: 0, absolute: 0)
        XCTAssertTrue(d.update(continuous: 24_000_000, absolute: 0))
    }

    func testLiveClocksAreNotASuspension() {
        var d = SuspendDetector()
        _ = d.update(continuous: mach_continuous_time(), absolute: mach_absolute_time())
        XCTAssertFalse(d.update(continuous: mach_continuous_time(), absolute: mach_absolute_time()))
    }
}
