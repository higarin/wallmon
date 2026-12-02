import XCTest
@testable import WallmonCore

final class RingBufferTests: XCTestCase {
    func testStartsEmpty() {
        let rb = RingBuffer<Double>(capacity: 3)
        XCTAssertTrue(rb.isEmpty)
        XCTAssertFalse(rb.isFull)
        XCTAssertEqual(rb.count, 0)
        XCTAssertEqual(rb.elements, [])
        XCTAssertNil(rb.last)
    }

    func testFillsInOrder() {
        var rb = RingBuffer<Double>(capacity: 3)
        rb.append(1)
        rb.append(2)
        XCTAssertEqual(rb.elements, [1, 2])
        XCTAssertEqual(rb.last, 2)
        rb.append(3)
        XCTAssertTrue(rb.isFull)
        XCTAssertEqual(rb.elements, [1, 2, 3])
    }

    func testOverwritesOldestWhenFull() {
        var rb = RingBuffer<Double>(capacity: 3)
        for v in 1...5 { rb.append(Double(v)) }
        XCTAssertEqual(rb.count, 3)
        XCTAssertEqual(rb.elements, [3, 4, 5])
        XCTAssertEqual(rb.last, 5)
        rb.append(6)
        rb.append(7)
        XCTAssertEqual(rb.elements, [5, 6, 7]) // wrapped exactly once around
        XCTAssertEqual(rb.last, 7)
    }

    func testCapacityOne() {
        var rb = RingBuffer<Double>(capacity: 1)
        rb.append(1)
        rb.append(2)
        XCTAssertEqual(rb.elements, [2])
        XCTAssertEqual(rb.last, 2)
    }

    func testCapsAtThreeHundredSamples() {
        var rb = RingBuffer<Double>(capacity: Sampler.historyCapacity)
        for v in 0..<1000 { rb.append(Double(v)) }
        XCTAssertEqual(rb.count, 300)
        XCTAssertEqual(rb.elements.first, 700)
        XCTAssertEqual(rb.elements.last, 999)
        XCTAssertEqual(rb.elements, (700..<1000).map(Double.init))
    }

    func testRemoveAll() {
        var rb = RingBuffer<Double>(capacity: 2)
        for v in 1...3 { rb.append(Double(v)) }
        rb.removeAll()
        XCTAssertTrue(rb.isEmpty)
        rb.append(9)
        XCTAssertEqual(rb.elements, [9])
    }

    func testValueSemantics() {
        var a = RingBuffer<Double>(capacity: 2)
        a.append(1)
        var b = a
        b.append(2)
        XCTAssertEqual(a.elements, [1])
        XCTAssertEqual(b.elements, [1, 2])
    }
}
