import XCTest
@testable import MacPulseCore

final class FormattingTests: XCTestCase {
    func testSpeedFormatting() {
        XCTAssertEqual(Formatting.speed(0), "0 B/s")
        XCTAssertEqual(Formatting.speed(512), "512 B/s")
        XCTAssertEqual(Formatting.speed(1536), "1.5 KB/s")
        XCTAssertEqual(Formatting.speed(5 * 1024 * 1024), "5.0 MB/s")
        XCTAssertEqual(Formatting.speed(2.5 * 1024 * 1024 * 1024), "2.50 GB/s")
    }

    func testMemoryAndDiskFormatting() {
        XCTAssertEqual(Formatting.memoryBytes(1024 * 1024 * 1024), "1.00 GB")
        XCTAssertEqual(Formatting.diskBytes(1_000_000_000), "1.00 GB")
        XCTAssertEqual(Formatting.percent(42.6, decimals: 1), "42.6%")
        XCTAssertEqual(Formatting.percent(120, decimals: 0), "100%")
    }

    func testNetworkSpeedSmoother() {
        var smoother = NetworkSpeedSmoother(windowSize: 3, noiseFloorBytesPerSec: 1024, refreshIntervalTicks: 2)
        // Muestra inicial publica de inmediato y filtra ruido < 1 KB/s
        smoother.record(download: 500, upload: 2048)
        XCTAssertEqual(smoother.displayedDownloadBytesPerSec, 0)
        XCTAssertEqual(smoother.displayedUploadBytesPerSec, 2048)

        // Tick 1 tras publicación: no debe actualizar todavía (cadencia = 2 s)
        let changed1 = smoother.record(download: 6000, upload: 4096)
        XCTAssertFalse(changed1)
        XCTAssertEqual(smoother.displayedDownloadBytesPerSec, 0)

        // Tick 2: publica promedio de las 3 muestras (500, 6000, 5500 -> 4000)
        let changed2 = smoother.record(download: 5500, upload: 6144)
        XCTAssertTrue(changed2)
        XCTAssertEqual(smoother.displayedDownloadBytesPerSec, 4000, accuracy: 0.01)
        XCTAssertEqual(smoother.displayedUploadBytesPerSec, 4096, accuracy: 0.01)
    }
}
