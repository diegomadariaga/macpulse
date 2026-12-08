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
}
