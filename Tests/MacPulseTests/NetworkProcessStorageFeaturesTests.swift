import CoreGraphics
import Foundation
import XCTest
@testable import MacPulseCore

final class NetworkProcessStorageFeaturesTests: XCTestCase {

    // MARK: - FEAT-04: Red (Latencia, IP, Wi-Fi, Acumulado histórico)

    func testLatencyTrackerComputesAverageJitterAndReachability() {
        var tracker = LatencyTracker(capacity: 10)
        tracker.record(latencyMs: 10.0)
        tracker.record(latencyMs: 14.0)
        tracker.record(latencyMs: 12.0)

        let stats = tracker.stats(target: "1.1.1.1", label: "DNS")
        XCTAssertEqual(stats.latestMs ?? -1, 12.0, accuracy: 0.001)
        XCTAssertEqual(stats.averageMs ?? -1, 12.0, accuracy: 0.001)
        XCTAssertEqual(stats.minMs ?? -1, 10.0, accuracy: 0.001)
        XCTAssertEqual(stats.maxMs ?? -1, 14.0, accuracy: 0.001)
        // |14 - 10| = 4, |12 - 14| = 2 => avg jitter = 3.0
        XCTAssertEqual(stats.jitterMs ?? -1, 3.0, accuracy: 0.001)
        XCTAssertTrue(stats.isReachable)

        tracker.record(latencyMs: nil)
        tracker.record(latencyMs: nil)
        tracker.record(latencyMs: nil)
        let unreachable = tracker.stats(target: "1.1.1.1", label: "DNS")
        XCTAssertNil(unreachable.latestMs)
        XCTAssertFalse(unreachable.isReachable)

        tracker.reset()
        XCTAssertTrue(tracker.stats(target: "1.1.1.1", label: "DNS").samples.isEmpty)
    }

    func testIPAddressValidation() {
        XCTAssertTrue(NetworkDiagnosticsMonitor.isValidIPAddress("1.1.1.1"))
        XCTAssertTrue(NetworkDiagnosticsMonitor.isValidIPAddress("203.0.113.42"))
        XCTAssertTrue(NetworkDiagnosticsMonitor.isValidIPAddress("2001:4860:4860::8888"))
        XCTAssertFalse(NetworkDiagnosticsMonitor.isValidIPAddress(""))
        XCTAssertFalse(NetworkDiagnosticsMonitor.isValidIPAddress("not-an-ip"))
        XCTAssertFalse(NetworkDiagnosticsMonitor.isValidIPAddress("<html>error</html>"))
    }

    func testWiFiDetailsSNRAndQualityLabels() {
        let strong = WiFiDetails(
            interfaceName: "en0",
            phyMode: "Wi-Fi 6E (802.11ax)",
            band: "6 GHz",
            channelNumber: 37,
            channelWidthMHz: 160,
            rssiDbm: -50,
            noiseDbm: -92,
            transmitRateMbps: 1200
        )
        XCTAssertEqual(strong.snrDb, 42)
        XCTAssertEqual(strong.signalQualityLabel, "Excelente")

        let weak = WiFiDetails(
            interfaceName: "en0",
            phyMode: "Wi-Fi 5 (802.11ac)",
            band: "5 GHz",
            channelNumber: 36,
            channelWidthMHz: 80,
            rssiDbm: -82,
            noiseDbm: -90,
            transmitRateMbps: 54
        )
        XCTAssertEqual(weak.snrDb, 8)
        XCTAssertEqual(weak.signalQualityLabel, "Débil")
    }

    func testNetworkUsageStorePersistsAndResets() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "macpulse-net-usage-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("usage.json")
        let fixedDate = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01 00:00:00 UTC

        let store = NetworkUsageStore(storageURL: fileURL, flushIntervalSeconds: 0)
        store.record(
            deltas: [
                "en0": (download: 1_000_000, upload: 250_000),
                "utun3": (download: 500_000, upload: 100_000)
            ],
            now: fixedDate
        )

        let summary = store.summary(for: fixedDate)
        // Solo interfaces físicas (en0) en el total global cuando existen físicas
        XCTAssertEqual(summary.todayDownloadBytes, 1_000_000)
        XCTAssertEqual(summary.todayUploadBytes, 250_000)
        XCTAssertEqual(summary.monthDownloadBytes, 1_000_000)
        XCTAssertEqual(summary.todayByInterface.count, 2)

        // Recargar desde disco
        let reloaded = NetworkUsageStore(storageURL: fileURL, flushIntervalSeconds: 0)
        let reloadedSummary = reloaded.summary(for: fixedDate)
        XCTAssertEqual(reloadedSummary.todayDownloadBytes, 1_000_000)
        XCTAssertEqual(reloadedSummary.monthUploadBytes, 250_000)

        reloaded.reset()
        XCTAssertEqual(reloaded.summary(for: fixedDate).todayDownloadBytes, 0)
    }

    // MARK: - FEAT-05: Explorador de Procesos

    func testExtractOuterAppBundleHandlesNestedHelpers() {
        let chromeHelper =
            "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/120/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        let extracted = ProcessGrouping.extractOuterAppBundle(from: chromeHelper)
        XCTAssertEqual(extracted?.bundlePath, "/Applications/Google Chrome.app")
        XCTAssertEqual(extracted?.appName, "Google Chrome")

        let cliTool = "/usr/bin/swift"
        XCTAssertNil(ProcessGrouping.extractOuterAppBundle(from: cliTool))
    }

    func testProcessGroupingConsolidatesHelpersAndFilters() {
        let chromeMain = ProcessSample(
            pid: 100,
            name: "Google Chrome",
            path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            cpuPercent: 12.5,
            memoryBytes: 300 * 1024 * 1024
        )
        let chromeHelper1 = ProcessSample(
            pid: 101,
            name: "Google Chrome Helper (Renderer)",
            path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper (Renderer).app"
                + "/Contents/MacOS/Google Chrome Helper (Renderer)",
            cpuPercent: 25.0,
            memoryBytes: 500 * 1024 * 1024
        )
        let chromeHelper2 = ProcessSample(
            pid: 102,
            name: "Google Chrome Helper (GPU)",
            path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper (GPU).app"
                + "/Contents/MacOS/Google Chrome Helper (GPU)",
            cpuPercent: 8.5,
            memoryBytes: 200 * 1024 * 1024
        )
        let swiftProc = ProcessSample(
            pid: 200,
            name: "swift-frontend",
            path: "/usr/bin/swift-frontend",
            cpuPercent: 40.0,
            memoryBytes: 150 * 1024 * 1024
        )

        let all = [chromeMain, chromeHelper1, chromeHelper2, swiftProc]

        let groupedByCPU = ProcessGrouping.group(all, sortBy: .cpu)
        XCTAssertEqual(groupedByCPU.count, 2)
        XCTAssertEqual(groupedByCPU[0].displayName, "Google Chrome")
        XCTAssertEqual(groupedByCPU[0].processCount, 3)
        XCTAssertEqual(groupedByCPU[0].totalCPUPercent, 46.0, accuracy: 0.001)
        XCTAssertEqual(groupedByCPU[0].totalMemoryBytes, 1000 * 1024 * 1024)
        XCTAssertEqual(groupedByCPU[0].processes.first?.pid, 101)

        let filteredByPID = ProcessGrouping.filter(all, query: "200")
        XCTAssertEqual(filteredByPID.map(\.pid), [200])

        let filteredByApp = ProcessGrouping.filter(all, query: "chrome")
        XCTAssertEqual(filteredByApp.count, 3)
    }

    func testProcessTerminationProtectsSystemAndSelf() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        if case .failure(let err) = ProcessActions.sendSignal(.terminate, to: 1) {
            XCTAssertEqual(err, .protectedProcess)
        } else {
            XCTFail("Se esperaba protectedProcess para PID 1")
        }
        if case .failure(let err) = ProcessActions.sendSignal(.terminate, to: 0) {
            XCTAssertEqual(err, .protectedProcess)
        } else {
            XCTFail("Se esperaba protectedProcess para PID 0")
        }
        if case .failure(let err) = ProcessActions.sendSignal(.forceKill, to: selfPID) {
            XCTAssertEqual(err, .protectedProcess)
        } else {
            XCTFail("Se esperaba protectedProcess para el PID actual")
        }
    }

    @MainActor
    func testAppStatePersistsDiagnosticsAndProcessTerminationOptIn() {
        let suiteName = "macpulse.tests.feat456.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("No se pudo crear UserDefaults de prueba")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = AppState(defaults: defaults)
        XCTAssertFalse(state.allowProcessTermination)
        XCTAssertEqual(state.latencyDNSTarget, "1.1.1.1")

        // Con opt-in desactivado, finalizar proceso debe ser denegado
        if case .failure(let err) = state.terminateProcess(pid: 999_999, signal: .terminate) {
            XCTAssertEqual(err, .permissionDenied)
        } else {
            XCTFail("Se esperaba permissionDenied cuando allowProcessTermination es false")
        }

        state.allowProcessTermination = true
        state.latencyDNSTarget = "8.8.8.8"

        let reloaded = AppState(defaults: defaults)
        XCTAssertTrue(reloaded.allowProcessTermination)
        XCTAssertEqual(reloaded.latencyDNSTarget, "8.8.8.8")
    }

    // MARK: - FEAT-06: Treemap, Presets de limpieza y Salud SMART NVMe

    func testTreemapLayoutCoversBoundsProportionallyWithoutOverlap() {
        let baseURL = URL(fileURLWithPath: "/tmp")
        let nodes = [
            DiskNode(url: baseURL.appendingPathComponent("A"), name: "A", isDirectory: true, sizeBytes: 500),
            DiskNode(url: baseURL.appendingPathComponent("B"), name: "B", isDirectory: true, sizeBytes: 300),
            DiskNode(url: baseURL.appendingPathComponent("C"), name: "C", isDirectory: false, sizeBytes: 150),
            DiskNode(url: baseURL.appendingPathComponent("D"), name: "D", isDirectory: false, sizeBytes: 50),
            DiskNode(url: baseURL.appendingPathComponent("Zero"), name: "Zero", isDirectory: false, sizeBytes: 0)
        ]

        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let tiles = TreemapLayout.layout(nodes: nodes, in: bounds)
        XCTAssertEqual(tiles.count, 4)

        let totalBoundsArea = Double(bounds.width * bounds.height)
        let summedTileArea = tiles.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        XCTAssertEqual(summedTileArea, totalBoundsArea, accuracy: 2.0)

        for tile in tiles {
            XCTAssertGreaterThan(tile.rect.width, 0)
            XCTAssertGreaterThan(tile.rect.height, 0)
            XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(tile.rect))
        }

        // El bloque A (50%) debe ocupar ~50% del área total
        let tileA = tiles.first(where: { $0.node.name == "A" })
        XCTAssertNotNil(tileA)
        if let tileA {
            let areaA = Double(tileA.rect.width * tileA.rect.height)
            XCTAssertEqual(areaA / totalBoundsArea, 0.5, accuracy: 0.02)
        }
    }

    func testStorageCleanupPresetsAnalyzeAndEmptyTrash() async throws {
        let fakeHome = FileManager.default.temporaryDirectory.appendingPathComponent(
            "macpulse-presets-\(UUID().uuidString)",
            isDirectory: true
        )
        let cachesDir = fakeHome.appendingPathComponent("Library/Caches", isDirectory: true)
        let trashDir = fakeHome.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: cachesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        let payload = Data(repeating: 0xAB, count: 16_384)
        try payload.write(to: cachesDir.appendingPathComponent("cache.bin"))
        try payload.write(to: trashDir.appendingPathComponent("old.log"))

        let presets = StorageCleanupPresets.defaultPresets(homeDirectory: fakeHome)
        let analyzed = try await StorageCleanupPresets.analyzePresets(presets, using: DiskScanner())

        let cachesPreset = analyzed.first(where: { $0.id == .userCaches })
        let trashPreset = analyzed.first(where: { $0.id == .trash })
        XCTAssertGreaterThan(cachesPreset?.sizeBytes ?? 0, 0)
        XCTAssertGreaterThan(trashPreset?.sizeBytes ?? 0, 0)

        let removed = try StorageCleanupPresets.emptyTrash(homeDirectory: fakeHome)
        XCTAssertEqual(removed, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashDir.path))
        let remaining = try FileManager.default.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testNVMeSMARTParserDecodesStandard512ByteLogPage() {
        var bytes = [UInt8](repeating: 0, count: 512)
        bytes[0] = 0 // criticalWarning = 0
        // Temperature = 313 K => 39.85 °C
        let tempK: UInt16 = 313
        bytes[1] = UInt8(tempK & 0xFF)
        bytes[2] = UInt8(tempK >> 8)
        bytes[3] = 100 // availableSpare = 100%
        bytes[4] = 10 // availableSpareThreshold = 10%
        bytes[5] = 4 // percentageUsed = 4% => healthRemaining = 96%

        func writeUInt64LE(_ value: UInt64, at offset: Int) {
            for i in 0..<8 {
                bytes[offset + i] = UInt8((value >> (UInt64(i) * 8)) & 0xFF)
            }
        }

        // 10_000_000 data units * 512_000 bytes = 5.12 TB
        writeUInt64LE(10_000_000, at: 32) // dataUnitsRead
        // 20_000_000 data units * 512_000 bytes = 10.24 TB
        writeUInt64LE(20_000_000, at: 48) // dataUnitsWritten
        writeUInt64LE(42, at: 112) // powerCycles
        writeUInt64LE(1234, at: 128) // powerOnHours
        writeUInt64LE(2, at: 144) // unsafeShutdowns
        writeUInt64LE(0, at: 160) // mediaErrors

        let parsed = NVMeSMARTMonitor.parseSMARTData(
            bytes,
            id: "test-ssd",
            modelName: "APPLE SSD AP1024Z",
            firmwareRevision: "241.60.3"
        )

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.healthRemainingPercent, 96)
        XCTAssertEqual(parsed?.percentageUsed, 4)
        XCTAssertEqual(parsed?.availableSparePercent, 100)
        XCTAssertEqual(parsed?.temperatureCelsius ?? 0, 39.85, accuracy: 0.05)
        XCTAssertEqual(parsed?.terabytesRead ?? 0, 5.12, accuracy: 0.01)
        XCTAssertEqual(parsed?.terabytesWritten ?? 0, 10.24, accuracy: 0.01)
        XCTAssertEqual(parsed?.powerOnHours, 1234)
        XCTAssertEqual(parsed?.powerCycles, 42)
        XCTAssertEqual(parsed?.statusLabel, "Saludable")
        XCTAssertTrue(parsed?.isHealthy ?? false)

        // Verificar detección de advertencia crítica
        bytes[0] = 0x01
        let critical = NVMeSMARTMonitor.parseSMARTData(bytes, id: "test-ssd", modelName: "SSD", firmwareRevision: nil)
        XCTAssertEqual(critical?.statusLabel, "Crítico")
        XCTAssertFalse(critical?.isHealthy ?? true)
    }

    func testNVMeSMARTMonitorLiveSmokeDoesNotCrash() {
        let monitor = NVMeSMARTMonitor()
        let devices = monitor.sample(force: true)
        for device in devices {
            XCTAssertFalse(device.modelName.isEmpty)
            if let temp = device.temperatureCelsius {
                XCTAssertGreaterThan(temp, -20)
                XCTAssertLessThan(temp, 130)
            }
        }
    }
}
