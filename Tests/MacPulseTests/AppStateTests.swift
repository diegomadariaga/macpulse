import Foundation
import XCTest
@testable import MacPulseCore

final class AppStateTests: XCTestCase {
    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "com.macpulse.tests.appstate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @MainActor
    func testMenuBarConfigAndSpeedUnitPersistAcrossInstances() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        do {
            let state = AppState(defaults: defaults)
            defer { state.stop() }
            XCTAssertEqual(state.menuBarConfig, MenuBarConfig(showNetwork: true))
            XCTAssertEqual(state.networkSpeedUnit, .bytes)

            state.menuBarConfig = MenuBarConfig(
                showNetwork: false,
                showCPU: true,
                showGPU: true,
                showMemory: false,
                showDisk: true
            )
            state.networkSpeedUnit = .bits
        }

        let reloaded = AppState(defaults: defaults)
        defer { reloaded.stop() }
        XCTAssertEqual(
            reloaded.menuBarConfig,
            MenuBarConfig(
                showNetwork: false,
                showCPU: true,
                showGPU: true,
                showMemory: false,
                showDisk: true
            )
        )
        XCTAssertEqual(reloaded.networkSpeedUnit, .bits)
    }

    @MainActor
    func testSamplingPlanActivatesTimerOnlyWhenNeeded() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(defaults: defaults)
        defer { state.stop() }

        state.menuBarConfig = MenuBarConfig(
            showNetwork: false,
            showCPU: false,
            showGPU: false,
            showMemory: false,
            showDisk: false
        )
        state.start()
        XCTAssertFalse(state.isTimerActive, "No debe activar timer si no hay métricas en barra ni UI abierta")

        state.isPopoverVisible = true
        XCTAssertTrue(state.isTimerActive, "Debe activar timer al abrir el popover")

        state.isPopoverVisible = false
        XCTAssertFalse(state.isTimerActive, "Debe suspender timer al cerrar el popover")

        state.isDetailWindowVisible = true
        XCTAssertTrue(state.isTimerActive, "Debe activar timer al abrir la ventana detallada")

        state.isDetailWindowVisible = false
        XCTAssertFalse(state.isTimerActive)

        state.menuBarConfig.showCPU = true
        XCTAssertTrue(state.isTimerActive, "Debe activar timer cuando hay al menos una métrica visible en barra")
    }

    @MainActor
    func testMenuBarTitleFormatsEnabledMetricsAndReturnsNilWhenEmpty() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = AppState(defaults: defaults)
        defer { state.stop() }

        state.menuBarConfig = MenuBarConfig(
            showNetwork: false,
            showCPU: false,
            showGPU: false,
            showMemory: false,
            showDisk: false
        )
        XCTAssertNil(state.menuBarTitle)

        state.network = NetworkMetrics(
            downloadBytesPerSec: 2 * 1024 * 1024,
            uploadBytesPerSec: 512 * 1024,
            sessionDownloadBytes: 0,
            sessionUploadBytes: 0,
            primaryInterfaceName: "en0",
            primaryInterfaceDisplayName: "Wi-Fi",
            localIPAddress: nil,
            interfaces: []
        )
        state.cpu = CPUMetrics(
            totalUsage: 25.4,
            userUsage: 20,
            systemUsage: 5.4,
            idleUsage: 74.6,
            cores: [],
            performanceCoreCount: 0,
            efficiencyCoreCount: 0
        )
        state.gpu = GPUMetrics(
            isAvailable: true,
            modelName: "Apple Silicon",
            deviceUtilization: 10.0,
            rendererUtilization: 0,
            tilerUtilization: 0,
            inUseMemoryBytes: 0,
            allocatedMemoryBytes: 0
        )
        state.memory = MemoryMetrics(
            totalBytes: 16_000_000_000,
            usedBytes: 8_000_000_000,
            appBytes: 4_000_000_000,
            wiredBytes: 2_000_000_000,
            compressedBytes: 2_000_000_000,
            freeBytes: 8_000_000_000,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            pressure: .normal
        )
        state.storage = StorageMetrics(
            volumes: [
                VolumeSnapshot(
                    name: "Macintosh HD",
                    mountPath: "/",
                    totalBytes: 1_000_000_000,
                    availableBytes: 400_000_000,
                    strictFreeBytes: 400_000_000,
                    purgeableBytes: 0,
                    usedBytes: 600_000_000,
                    isInternal: true,
                    isRemovable: false,
                    isRoot: true
                )
            ],
            readBytesPerSec: 0,
            writeBytesPerSec: 0
        )

        state.menuBarConfig = MenuBarConfig(
            showNetwork: true,
            showCPU: true,
            showGPU: true,
            showMemory: true,
            showDisk: true
        )
        let title = state.menuBarTitle ?? ""
        XCTAssertTrue(title.contains("↓2.00 MB/s"))
        XCTAssertTrue(title.contains("↑512 KB/s"))
        XCTAssertTrue(title.contains("CPU 25%"))
        XCTAssertTrue(title.contains("GPU 10%"))
        XCTAssertTrue(title.contains("RAM 50%"))
        XCTAssertTrue(title.contains("SSD 60%"))
    }
}
