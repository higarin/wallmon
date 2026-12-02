import XCTest
@testable import WallmonCore

final class CPUUsageCalculatorTests: XCTestCase {
    func testFirstSampleOnlyRecordsBaseline() {
        var calc = CPUUsageCalculator()
        XCTAssertNil(calc.update(CPUTicks(user: 100, system: 50, idle: 800, nice: 0)))
    }

    func testDeltaUsage() throws {
        var calc = CPUUsageCalculator()
        _ = calc.update(CPUTicks(user: 100, system: 50, idle: 800, nice: 10))
        // Δuser 30, Δsystem 10, Δidle 50, Δnice 10 → Δtotal 100, busy 50%
        let pct = try XCTUnwrap(calc.update(CPUTicks(user: 130, system: 60, idle: 850, nice: 20)))
        XCTAssertEqual(pct, 50, accuracy: 1e-9)
        // Next delta is measured from the previous reading, not the first.
        let next = try XCTUnwrap(calc.update(CPUTicks(user: 140, system: 60, idle: 940, nice: 20)))
        XCTAssertEqual(next, 10, accuracy: 1e-9)
    }

    func testFullyIdleAndFullyBusy() {
        var calc = CPUUsageCalculator()
        _ = calc.update(CPUTicks(user: 0, system: 0, idle: 0, nice: 0))
        XCTAssertEqual(calc.update(CPUTicks(user: 0, system: 0, idle: 100, nice: 0)), 0)
        XCTAssertEqual(calc.update(CPUTicks(user: 60, system: 40, idle: 100, nice: 0)), 100)
    }

    func testTickRegressionGivesNoValueAndRebaselines() throws {
        var calc = CPUUsageCalculator()
        _ = calc.update(CPUTicks(user: 1000, system: 500, idle: 8000, nice: 0))
        XCTAssertNil(calc.update(CPUTicks(user: 10, system: 5, idle: 80, nice: 0)))
        // The regressed reading becomes the new baseline.
        let pct = try XCTUnwrap(calc.update(CPUTicks(user: 20, system: 5, idle: 170, nice: 0)))
        XCTAssertEqual(pct, 10, accuracy: 1e-9)
    }

    func testSingleCounterRegressionGivesNoValue() {
        var calc = CPUUsageCalculator()
        _ = calc.update(CPUTicks(user: 100, system: 100, idle: 100, nice: 100))
        XCTAssertNil(calc.update(CPUTicks(user: 500, system: 500, idle: 500, nice: 99)))
    }

    func testNoElapsedTicksGivesNoValue() {
        var calc = CPUUsageCalculator()
        let t = CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
        _ = calc.update(t)
        XCTAssertNil(calc.update(t))
    }

    func testResetMakesNextSampleBaselineOnly() throws {
        var calc = CPUUsageCalculator()
        _ = calc.update(CPUTicks(user: 0, system: 0, idle: 0, nice: 0))
        calc.reset()
        XCTAssertNil(calc.update(CPUTicks(user: 50, system: 0, idle: 50, nice: 0)))
        let pct = try XCTUnwrap(calc.update(CPUTicks(user: 75, system: 0, idle: 125, nice: 0)))
        XCTAssertEqual(pct, 25, accuracy: 1e-9)
    }
}

final class HostStatsTests: XCTestCase {
    func testMemoryPercentFormula() throws {
        let pct = try XCTUnwrap(memoryUsedPercent(activePages: 100, wiredPages: 50, compressorPages: 50,
                                                  pageSize: 16384, physicalMemory: 16384 * 400))
        XCTAssertEqual(pct, 50, accuracy: 1e-9)
        XCTAssertNil(memoryUsedPercent(activePages: 1, wiredPages: 1, compressorPages: 1,
                                       pageSize: 16384, physicalMemory: 0))
    }

    func testDiskUsageFormula() throws {
        let d = try XCTUnwrap(DiskUsage(blocks: 1000, availableBlocks: 250, blockSize: 4096))
        XCTAssertEqual(d.usedPercent, 75, accuracy: 1e-9)
        XCTAssertEqual(d.freeBytes, 250 * 4096)
        XCTAssertEqual(DiskUsage(usedPercent: 0, freeBytes: 2_500_000_000).freeGB, 2.5, accuracy: 1e-9)
        XCTAssertNil(DiskUsage(blocks: 0, availableBlocks: 0, blockSize: 4096))
    }

    func testLiveReadingsAreInRange() throws {
        let stats = HostStats()
        XCTAssertNotNil(stats.cpuTicks())
        let mem = try XCTUnwrap(stats.memoryPercent())
        XCTAssertTrue((0...100).contains(mem))
        let disk = try XCTUnwrap(stats.rootDisk())
        XCTAssertTrue((0...100).contains(disk.usedPercent))
        XCTAssertNotNil(stats.loadAverage())
        XCTAssertFalse(HostStats.computerName().isEmpty)
    }
}
