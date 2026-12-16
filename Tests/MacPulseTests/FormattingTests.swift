import XCTest
@testable import MacPulseCore

final class FormattingTests: XCTestCase {
    func testSpeedFormatting() {
        XCTAssertEqual(Formatting.speed(0), "0 B/s")
        XCTAssertEqual(Formatting.speed(512), "512 B/s")
        XCTAssertEqual(Formatting.speed(1536), "1.5 KB/s")
        XCTAssertEqual(Formatting.speed(5 * 1024 * 1024), "5.0 MB/s")
        XCTAssertEqual(Formatting.speed(2.5 * 1024 * 1024 * 1024), "2.50 GB/s")

        XCTAssertEqual(Formatting.speed(0, unit: .bits), "0 bps")
        XCTAssertEqual(Formatting.speed(50, unit: .bits), "400 bps")
        XCTAssertEqual(Formatting.speed(1_250, unit: .bits), "10.0 Kbps")
        XCTAssertEqual(Formatting.speed(5_000_000, unit: .bits), "40.0 Mbps")
        XCTAssertEqual(Formatting.speed(125_000_000, unit: .bits), "1.00 Gbps")
        XCTAssertEqual(Formatting.compactSpeed(5_000_000, unit: .bits), "40.0 Mbps")
        XCTAssertEqual(Formatting.compactSpeed(15_000_000, unit: .bits), "120 Mbps")
    }

    func testMemoryAndDiskFormatting() {
        XCTAssertEqual(Formatting.memoryBytes(1024 * 1024 * 1024), "1.00 GB")
        XCTAssertEqual(Formatting.diskBytes(1_000_000_000), "1.00 GB")
        XCTAssertEqual(Formatting.percent(42.6, decimals: 1), "42.6%")
        XCTAssertEqual(Formatting.percent(120, decimals: 0), "100%")
    }
}
