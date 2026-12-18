import XCTest
@testable import MacPulseCore

final class RingBufferTests: XCTestCase {
    func testMaintainsCapacityOrder() {
        var buffer = RingBuffer<Int>(capacity: 3)
        buffer.append(1)
        buffer.append(2)
        buffer.append(3)
        buffer.append(4)
        buffer.append(5)

        XCTAssertEqual(buffer.elements, [3, 4, 5])
        XCTAssertEqual(buffer.latest, 5)
    }

    func testRemoveAll() {
        var buffer = RingBuffer<Double>(capacity: 5)
        buffer.append(10.0)
        buffer.append(20.0)
        buffer.removeAll()
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertNil(buffer.latest)
    }

    func testRandomAccessCollectionOrderAfterWrap() {
        var buffer = RingBuffer<Int>(capacity: 4)
        buffer.append(10)
        buffer.append(20)
        buffer.append(30)
        XCTAssertEqual(Array(buffer), [10, 20, 30])
        XCTAssertEqual(buffer[0], 10)
        XCTAssertEqual(buffer[2], 30)

        buffer.append(40)
        buffer.append(50)
        buffer.append(60)
        XCTAssertEqual(buffer.count, 4)
        XCTAssertEqual(buffer.startIndex, 0)
        XCTAssertEqual(buffer.endIndex, 4)
        XCTAssertEqual(buffer[0], 30)
        XCTAssertEqual(buffer[1], 40)
        XCTAssertEqual(buffer[2], 50)
        XCTAssertEqual(buffer[3], 60)
        XCTAssertEqual(Array(buffer), buffer.elements)
        XCTAssertEqual(buffer.reversed(), [60, 50, 40, 30])
        XCTAssertEqual(Array(buffer[1..<3]), [40, 50])

        // Exact wrap back to head == 0
        buffer.append(70)
        buffer.append(80)
        XCTAssertEqual(Array(buffer), [50, 60, 70, 80])
        XCTAssertEqual(buffer.latest, 80)

        // Single-capacity edge case
        var single = RingBuffer<Int>(capacity: 1)
        XCTAssertTrue(single.isEmpty)
        XCTAssertEqual(single.startIndex, 0)
        XCTAssertEqual(single.endIndex, 0)
        single.append(1)
        single.append(2)
        XCTAssertEqual(Array(single), [2])
        XCTAssertEqual(single[0], 2)
    }
}
