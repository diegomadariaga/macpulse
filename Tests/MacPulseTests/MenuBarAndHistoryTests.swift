import Foundation
import XCTest
@testable import MacPulseCore

final class MenuBarAndHistoryTests: XCTestCase {
    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "com.macpulse.tests.menubar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testMenuBarConfigNormalizesOrderAndStyles() {
        var config = MenuBarConfig(
            showNetwork: true,
            showCPU: true,
            showDisk: true,
            order: [.cpu, .cpu, .disk],
            styles: [
                .cpu: .sparkline,
                .disk: .sparkline, // disk no soporta sparkline -> debe caer a .text
                .network: .sparkline
            ],
            fixedNetworkUnit: true,
            networkDisplayMode: .activeOnly,
            enableAlertColors: true
        )

        XCTAssertEqual(config.normalizedOrder.count, MenuBarMetric.allCases.count)
        XCTAssertEqual(config.normalizedOrder[0], .cpu)
        XCTAssertEqual(config.normalizedOrder[1], .disk)
        XCTAssertEqual(config.style(for: .cpu), .sparkline)
        XCTAssertEqual(config.style(for: .disk), .text)
        XCTAssertEqual(config.style(for: .network), .sparkline)

        config.moveMetric(.network, before: .cpu)
        XCTAssertEqual(config.normalizedOrder[0], .network)
        XCTAssertEqual(config.normalizedOrder[1], .cpu)
    }

    @MainActor
    func testAdvancedMenuBarConfigPersistsAcrossAppStateInstances() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let customOrder: [MenuBarMetric] = [.cpu, .memory, .network, .gpu, .disk, .power, .battery]
        do {
            let state = AppState(defaults: defaults)
            defer { state.stop() }
            state.menuBarConfig = MenuBarConfig(
                showNetwork: true,
                showCPU: true,
                showGPU: false,
                showMemory: true,
                showDisk: false,
                showPower: true,
                showBattery: false,
                order: customOrder,
                styles: [.cpu: .sparkline, .memory: .bar, .power: .bar],
                fixedNetworkUnit: true,
                networkDisplayMode: .hideArrows,
                enableAlertColors: true
            )
        }

        let reloaded = AppState(defaults: defaults)
        defer { reloaded.stop() }
        XCTAssertEqual(reloaded.menuBarConfig.normalizedOrder, customOrder)
        XCTAssertEqual(reloaded.menuBarConfig.style(for: .cpu), .sparkline)
        XCTAssertEqual(reloaded.menuBarConfig.style(for: .memory), .bar)
        XCTAssertEqual(reloaded.menuBarConfig.style(for: .power), .bar)
        XCTAssertTrue(reloaded.menuBarConfig.fixedNetworkUnit)
        XCTAssertEqual(reloaded.menuBarConfig.networkDisplayMode, .hideArrows)
        XCTAssertTrue(reloaded.menuBarConfig.enableAlertColors)
    }

    @MainActor
    func testMenuBarTitleRespectsOrderNetworkModesAndAlertSeverities() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(defaults: defaults)
        defer { state.stop() }

        state.network = NetworkMetrics(
            downloadBytesPerSec: 512 * 1024,
            uploadBytesPerSec: 0,
            sessionDownloadBytes: 0,
            sessionUploadBytes: 0,
            primaryInterfaceName: "en0",
            primaryInterfaceDisplayName: "Wi-Fi",
            localIPAddress: "192.168.1.20",
            interfaces: []
        )
        state.cpu = CPUMetrics(
            totalUsage: 94.0,
            userUsage: 80.0,
            systemUsage: 14.0,
            idleUsage: 6.0,
            cores: [],
            performanceCoreCount: 4,
            efficiencyCoreCount: 4
        )
        state.memory = MemoryMetrics(
            totalBytes: 16_000_000_000,
            usedBytes: 14_000_000_000,
            appBytes: 8_000_000_000,
            wiredBytes: 3_000_000_000,
            compressedBytes: 3_000_000_000,
            freeBytes: 2_000_000_000,
            swapUsedBytes: 1_000_000_000,
            swapTotalBytes: 2_000_000_000,
            pressure: .critical
        )

        state.menuBarConfig = MenuBarConfig(
            showNetwork: true,
            showCPU: true,
            showMemory: true,
            order: [.cpu, .network, .memory, .gpu, .disk, .power, .battery],
            fixedNetworkUnit: true,
            networkDisplayMode: .activeOnly,
            enableAlertColors: true
        )

        let title = state.menuBarTitle ?? ""
        XCTAssertTrue(title.hasPrefix("CPU 94%"))
        XCTAssertTrue(title.contains("↓0.50 MB/s"))
        XCTAssertFalse(title.contains("↑"))
        XCTAssertEqual(state.alertSeverity(for: .cpu), .critical)
        XCTAssertEqual(state.alertSeverity(for: .memory), .critical)
        XCTAssertEqual(state.alertSeverity(for: .network), .none)
    }

    func testFixedUnitSpeedAndRelativeTimeFormatting() {
        XCTAssertEqual(Formatting.compactSpeed(0, unit: .bytes, fixedUnit: true), "0.00 MB/s")
        XCTAssertEqual(Formatting.compactSpeed(512 * 1024, unit: .bytes, fixedUnit: true), "0.50 MB/s")
        XCTAssertEqual(Formatting.compactSpeed(1_000_000, unit: .bits, fixedUnit: true), "8.00 Mbps")
        XCTAssertEqual(Formatting.relativeTimeAgo(seconds: 0), "Ahora")
        XCTAssertEqual(Formatting.relativeTimeAgo(seconds: 14), "Hace 14 s")
        XCTAssertEqual(Formatting.relativeTimeAgo(seconds: 120), "Hace 2 min")
        XCTAssertEqual(Formatting.relativeTimeAgo(seconds: 135), "Hace 2m 15s")
    }

    func testMetricHistoryBufferDownsamplesAcrossTimeWindows() {
        var buffer = MetricHistoryBuffer()
        // 300 muestras = 5 minutos a 1 Hz -> 60 en fine, 20 en coarse (cada 15 s)
        for i in 1...300 {
            buffer.append(Double(i))
        }

        let oneMin = buffer.values(for: .oneMinute)
        XCTAssertEqual(oneMin.count, 60)
        XCTAssertEqual(oneMin.first, 241)
        XCTAssertEqual(oneMin.last, 300)

        let fiveMin = buffer.values(for: .fiveMinutes)
        XCTAssertEqual(fiveMin.count, 20)
        XCTAssertEqual(fiveMin.first ?? 0, 8.0, accuracy: 0.001) // media(1...15) = 8
        XCTAssertEqual(fiveMin.last ?? 0, 293.0, accuracy: 0.001) // media(286...300) = 293

        // Agregar 3600 muestras más para cubrir > 1 hora
        for _ in 0..<3600 {
            buffer.append(50.0)
        }
        XCTAssertEqual(buffer.values(for: .fifteenMinutes).count, 60)
        XCTAssertEqual(buffer.values(for: .oneHour).count, 240)
    }

    func testDiagnosticReportExporterGeneratesValidMarkdownAndJSON() throws {
        let snapshot = DiagnosticSnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            appVersion: "1.2.3",
            system: DiagnosticSystemInfo(
                hostName: "MacBook-Pro.local",
                osVersion: "Version 15.0",
                processorCount: 12,
                physicalMemoryBytes: 32 * 1024 * 1024 * 1024,
                uptimeSeconds: 7200
            ),
            network: NetworkMetrics(
                downloadBytesPerSec: 12_500_000,
                uploadBytesPerSec: 2_500_000,
                sessionDownloadBytes: 500_000_000,
                sessionUploadBytes: 50_000_000,
                primaryInterfaceName: "en0",
                primaryInterfaceDisplayName: "Wi-Fi",
                localIPAddress: "192.168.1.50",
                interfaces: []
            ),
            networkSpeedUnit: .bits,
            cpu: CPUMetrics(
                totalUsage: 32.5,
                userUsage: 25.0,
                systemUsage: 7.5,
                idleUsage: 67.5,
                cores: [],
                performanceCoreCount: 8,
                efficiencyCoreCount: 4
            ),
            gpu: GPUMetrics(
                isAvailable: true,
                modelName: "Apple M3 Pro",
                deviceUtilization: 18.0,
                rendererUtilization: 15.0,
                tilerUtilization: 9.0,
                inUseMemoryBytes: 1_073_741_824,
                allocatedMemoryBytes: 2_147_483_648
            ),
            memory: MemoryMetrics(
                totalBytes: 34_359_738_368,
                usedBytes: 17_179_869_184,
                appBytes: 10_000_000_000,
                wiredBytes: 4_000_000_000,
                compressedBytes: 3_179_869_184,
                freeBytes: 17_179_869_184,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                pressure: .normal
            ),
            storage: StorageMetrics(
                volumes: [
                    VolumeSnapshot(
                        name: "Macintosh HD",
                        mountPath: "/",
                        totalBytes: 1_000_000_000_000,
                        availableBytes: 450_000_000_000,
                        strictFreeBytes: 400_000_000_000,
                        purgeableBytes: 50_000_000_000,
                        usedBytes: 550_000_000_000,
                        isInternal: true,
                        isRemovable: false,
                        isRoot: true
                    )
                ],
                readBytesPerSec: 10_000_000,
                writeBytesPerSec: 5_000_000
            ),
            powerThermal: .empty,
            siliconEnergy: .empty,
            topCPUProcesses: [
                ProcessSample(pid: 101, name: "Xcode", path: "/Applications/Xcode.app", cpuPercent: 45.2, memoryBytes: 2_000_000_000)
            ],
            topMemoryProcesses: [
                ProcessSample(pid: 101, name: "Xcode", path: "/Applications/Xcode.app", cpuPercent: 45.2, memoryBytes: 2_000_000_000)
            ]
        )

        let md = DiagnosticReportExporter.generate(format: .markdown, snapshot: snapshot)
        XCTAssertTrue(md.contains("# Informe de Diagnóstico — MacPulse v1.2.3"))
        XCTAssertTrue(md.contains("MacBook-Pro.local"))
        XCTAssertTrue(md.contains("Apple M3 Pro"))
        XCTAssertTrue(md.contains("Macintosh HD"))
        XCTAssertTrue(md.contains("Xcode"))

        let jsonText = DiagnosticReportExporter.generate(format: .json, snapshot: snapshot)
        let data = try XCTUnwrap(jsonText.data(using: .utf8))
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(parsed["appVersion"] as? String, "1.2.3")
        XCTAssertNotNil(parsed["cpu"])
        XCTAssertNotNil(parsed["memory"])
        XCTAssertNotNil(parsed["storage"])
        XCTAssertNotNil(parsed["network"])
    }
}
