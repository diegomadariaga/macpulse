import XCTest
@testable import MacPulseCore

final class MonitorSmokeTests: XCTestCase {
    func testCPUMonitorReturnsValidUsageAndCores() {
        let monitor = CPUMonitor()
        let first = monitor.sample()
        XCTAssertGreaterThan(first.cores.count, 0)

        Thread.sleep(forTimeInterval: 0.3)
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
        Thread.sleep(forTimeInterval: 0.3)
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

    func testProcessMonitorPopulatesFullPathsAndNames() {
        let monitor = ProcessMonitor()
        _ = monitor.sample(topCount: 8)
        Thread.sleep(forTimeInterval: 0.15)
        let (_, topMem) = monitor.sample(topCount: 8)
        XCTAssertFalse(topMem.isEmpty)
        XCTAssertTrue(topMem.contains(where: { $0.path != nil }), "Al menos un proceso debe reportar su ruta completa")
        XCTAssertTrue(topMem.allSatisfy { !$0.name.isEmpty })
    }

    func testStorageMonitorLightweightKeepsConsistentNameAndUsage() {
        let monitor = StorageMonitor()
        let full = monitor.sample(forceVolumeRefresh: true, includeDiskIO: false, includePurgeable: true)
        guard let fullRoot = full.rootVolume else {
            XCTFail("Falta volumen raíz en lectura completa")
            return
        }

        let light = monitor.sample(forceVolumeRefresh: true, includeDiskIO: false, includePurgeable: false)
        guard let lightRoot = light.rootVolume else {
            XCTFail("Falta volumen raíz en lectura ligera")
            return
        }

        XCTAssertEqual(lightRoot.name, fullRoot.name)
        XCTAssertEqual(lightRoot.usagePercent, fullRoot.usagePercent, accuracy: 1.0)
    }

    func testNetworkMonitorCounterDeltaAndIPv6Classification() {
        XCTAssertEqual(NetworkMonitor.counterDelta(current: 500, previous: 200), 300)
        XCTAssertEqual(NetworkMonitor.counterDelta(current: 200, previous: 200), 0)
        XCTAssertEqual(NetworkMonitor.counterDelta(current: 100, previous: 200), 0)
        XCTAssertEqual(NetworkMonitor.counterDelta(current: UInt64.max, previous: UInt64.max - 42), 42)
        XCTAssertEqual(NetworkMonitor.counterDelta(current: 10, previous: UInt64.max), 0)
        let largePrev: UInt64 = UInt64(UInt32.max) + 100
        let largeCurr: UInt64 = largePrev + 1_000_000_000
        XCTAssertEqual(NetworkMonitor.counterDelta(current: largeCurr, previous: largePrev), 1_000_000_000)

        var linkLocal = in6_addr()
        _ = "fe80::1".withCString { inet_pton(AF_INET6, $0, &linkLocal) }
        XCTAssertTrue(NetworkMonitor.isIPv6LinkLocal(linkLocal))

        var global = in6_addr()
        _ = "2606:4700:4700::1111".withCString { inet_pton(AF_INET6, $0, &global) }
        XCTAssertFalse(NetworkMonitor.isIPv6LinkLocal(global))

        let monitor = NetworkMonitor()
        let noDetails = monitor.sample(includeDetails: false)
        XCTAssertGreaterThanOrEqual(noDetails.downloadBytesPerSec, 0)
        Thread.sleep(forTimeInterval: 0.3)
        let withDetails = monitor.sample(includeDetails: true)
        XCTAssertGreaterThanOrEqual(withDetails.uploadBytesPerSec, 0)
    }

    func testCPUMonitorResolvesUltraInterleavedClusters() {
        // Layout típico Apple Silicon Ultra (2 dies): E0..E3, P0..P7, E4..E7, P8..P15
        var deviceTree: [Int: CoreKind] = [:]
        for i in 0..<4 { deviceTree[i] = .efficiency }
        for i in 4..<12 { deviceTree[i] = .performance }
        for i in 12..<16 { deviceTree[i] = .efficiency }
        for i in 16..<24 { deviceTree[i] = .performance }

        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 0, total: 24, deviceTreeKinds: deviceTree, performanceCoreCount: 16, efficiencyCoreCount: 8),
            .efficiency
        )
        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 5, total: 24, deviceTreeKinds: deviceTree, performanceCoreCount: 16, efficiencyCoreCount: 8),
            .performance
        )
        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 13, total: 24, deviceTreeKinds: deviceTree, performanceCoreCount: 16, efficiencyCoreCount: 8),
            .efficiency
        )
        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 20, total: 24, deviceTreeKinds: deviceTree, performanceCoreCount: 16, efficiencyCoreCount: 8),
            .performance
        )

        // Fallback heurístico si IODeviceTree no entrega entradas
        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 3, total: 12, deviceTreeKinds: [:], performanceCoreCount: 8, efficiencyCoreCount: 4),
            .efficiency
        )
        XCTAssertEqual(
            CPUMonitor.resolveCoreKind(index: 4, total: 12, deviceTreeKinds: [:], performanceCoreCount: 8, efficiencyCoreCount: 4),
            .performance
        )
    }
}
