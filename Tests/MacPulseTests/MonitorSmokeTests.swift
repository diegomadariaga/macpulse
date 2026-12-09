import XCTest
@testable import MacPulseCore

final class MonitorSmokeTests: XCTestCase {
    func testCPUMonitorReturnsValidUsageAndCores() {
        let monitor = CPUMonitor()
        let first = monitor.sample()
        XCTAssertGreaterThan(first.cores.count, 0)

        Thread.sleep(forTimeInterval: 0.15)
        let second = monitor.sample()
        XCTAssertGreaterThanOrEqual(second.totalUsage, 0)
        XCTAssertLessThanOrEqual(second.totalUsage, 100)
        XCTAssertEqual(second.cores.count, first.cores.count)
    }

    func testGPUMonitorReadsIOAccelerator() throws {
        let monitor = GPUMonitor()
        let metrics = monitor.sample()
        if ProcessInfo.processInfo.environment["CI"] != nil && !metrics.isAvailable {
            throw XCTSkip("IOAccelerator GPU counters are not exposed on virtualized CI runners")
        }
        XCTAssertTrue(metrics.isAvailable)
        XCTAssertGreaterThanOrEqual(metrics.deviceUtilization, 0)
        XCTAssertLessThanOrEqual(metrics.deviceUtilization, 100)
    }

    func testMemoryMonitorReturnsPhysicalMemory() {
        let monitor = MemoryMonitor()
        let metrics = monitor.sample()
        XCTAssertGreaterThan(metrics.totalBytes, 0)
        XCTAssertGreaterThan(metrics.usedBytes, 0)
        XCTAssertLessThanOrEqual(metrics.usedBytes, metrics.totalBytes)
        XCTAssertGreaterThan(metrics.usagePercent, 0)
        XCTAssertLessThanOrEqual(metrics.usagePercent, 100)
    }

    func testNetworkMonitorSamplesWithoutError() {
        let monitor = NetworkMonitor()
        let first = monitor.sample()
        Thread.sleep(forTimeInterval: 0.1)
        let second = monitor.sample()
        XCTAssertGreaterThanOrEqual(first.downloadBytesPerSec, 0)
        XCTAssertGreaterThanOrEqual(second.downloadBytesPerSec, 0)
        XCTAssertGreaterThanOrEqual(second.uploadBytesPerSec, 0)
    }

    func testProcessMonitorListsProcesses() {
        let monitor = ProcessMonitor()
        _ = monitor.sample(topCount: 5)
        Thread.sleep(forTimeInterval: 0.15)
        let (topCPU, topMem) = monitor.sample(topCount: 5)
        XCTAssertFalse(topMem.isEmpty)
        XCTAssertGreaterThan(topMem[0].memoryBytes, 0)
        XCTAssertLessThanOrEqual(topCPU.count, 5)
    }

    func testStorageMonitorFindsRootVolume() {
        let monitor = StorageMonitor()
        let metrics = monitor.sample(forceVolumeRefresh: true)
        XCTAssertNotNil(metrics.rootVolume)
        XCTAssertGreaterThan(metrics.rootVolume?.totalBytes ?? 0, 0)
        XCTAssertGreaterThanOrEqual(metrics.readBytesPerSec, 0)
        XCTAssertGreaterThanOrEqual(metrics.writeBytesPerSec, 0)
    }

    func testDiskScannerScansTempDirectoryAndUpdatesOnRemoval() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-scanner-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let subDir = tempDir.appendingPathComponent("big-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let bigFile = subDir.appendingPathComponent("payload.bin")
        let smallFile = tempDir.appendingPathComponent("small.txt")
        try Data(repeating: 0xAB, count: 128 * 1024).write(to: bigFile)
        try Data("hola".utf8).write(to: smallFile)

        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: tempDir) { _ in }

        XCTAssertGreaterThanOrEqual(result.root.sizeBytes, 128 * 1024)
        XCTAssertEqual(result.root.children.first?.name, "big-folder")

        var mutableRoot = result.root
        let freed = mutableRoot.removeNode(at: subDir)
        XCTAssertNotNil(freed)
        XCTAssertGreaterThanOrEqual(freed ?? 0, 128 * 1024)
        XCTAssertFalse(mutableRoot.children.contains(where: { $0.name == "big-folder" }))
    }
}
