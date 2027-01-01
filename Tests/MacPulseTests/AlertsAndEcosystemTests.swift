import Carbon.HIToolbox
import Foundation
import XCTest
@testable import MacPulseCore

final class AlertsAndEcosystemTests: XCTestCase {
    // MARK: - FEAT-07: AlertEngine Hysteresis, Sustained CPU, and Cooldown

    func testAlertEngineDisabledProducesNoAlerts() {
        var engine = AlertEngine()
        let config = AlertConfig(isEnabled: false)
        let criticalMemory = MemoryMetrics(
            totalBytes: 16_000_000_000,
            usedBytes: 15_500_000_000,
            appBytes: 10_000_000_000,
            wiredBytes: 3_000_000_000,
            compressedBytes: 2_500_000_000,
            freeBytes: 500_000_000,
            swapUsedBytes: 12_000_000_000,
            swapTotalBytes: 16_000_000_000,
            pressure: .critical
        )
        let alerts = engine.evaluate(snapshot: AlertMetricsSnapshot(memory: criticalMemory), config: config)
        XCTAssertTrue(alerts.isEmpty)
    }

    func testAlertEngineMemoryHysteresisAndCooldown() {
        var engine = AlertEngine()
        let config = AlertConfig(isEnabled: true, cooldownSeconds: 300, swapThresholdGB: 8.0)
        let t0 = Date(timeIntervalSince1970: 1_000)

        let criticalMem = MemoryMetrics(
            totalBytes: 16_000_000_000,
            usedBytes: 15_000_000_000,
            appBytes: 10_000_000_000,
            wiredBytes: 3_000_000_000,
            compressedBytes: 2_000_000_000,
            freeBytes: 1_000_000_000,
            swapUsedBytes: 2_000_000_000,
            swapTotalBytes: 4_000_000_000,
            pressure: .critical
        )
        let normalMem = MemoryMetrics(
            totalBytes: 16_000_000_000,
            usedBytes: 8_000_000_000,
            appBytes: 5_000_000_000,
            wiredBytes: 2_000_000_000,
            compressedBytes: 1_000_000_000,
            freeBytes: 8_000_000_000,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            pressure: .normal
        )

        // First trigger fires
        let first = engine.evaluate(snapshot: AlertMetricsSnapshot(memory: criticalMem), config: config, now: t0)
        XCTAssertEqual(first.map(\.kind), [.memoryPressure])

        // Still critical without recovery -> disarmed, does not re-fire even after cooldown
        let stillCritical = engine.evaluate(
            snapshot: AlertMetricsSnapshot(memory: criticalMem),
            config: config,
            now: t0.addingTimeInterval(600)
        )
        XCTAssertTrue(stillCritical.isEmpty)

        // Recovers to normal -> re-arms
        _ = engine.evaluate(snapshot: AlertMetricsSnapshot(memory: normalMem), config: config, now: t0.addingTimeInterval(610))

        // Critical again after recovery and cooldown -> fires again
        let second = engine.evaluate(
            snapshot: AlertMetricsSnapshot(memory: criticalMem),
            config: config,
            now: t0.addingTimeInterval(620)
        )
        XCTAssertEqual(second.map(\.kind), [.memoryPressure])

        // Recover immediately and spike within cooldown -> blocked by cooldown
        _ = engine.evaluate(snapshot: AlertMetricsSnapshot(memory: normalMem), config: config, now: t0.addingTimeInterval(630))
        let blockedByCooldown = engine.evaluate(
            snapshot: AlertMetricsSnapshot(memory: criticalMem),
            config: config,
            now: t0.addingTimeInterval(700)
        )
        XCTAssertTrue(blockedByCooldown.isEmpty)
    }

    func testAlertEngineSustainedHighCPURequiresFullDuration() {
        var engine = AlertEngine()
        let config = AlertConfig(isEnabled: true, cooldownSeconds: 600, cpuThresholdPercent: 90, cpuSustainedSeconds: 180)
        let t0 = Date(timeIntervalSince1970: 5_000)

        // Spike starts at t0
        XCTAssertTrue(engine.evaluate(snapshot: AlertMetricsSnapshot(cpuUsage: 95), config: config, now: t0).isEmpty)
        // Still high at +120s (< 180s)
        XCTAssertTrue(
            engine.evaluate(snapshot: AlertMetricsSnapshot(cpuUsage: 94), config: config, now: t0.addingTimeInterval(120)).isEmpty
        )
        // Drops well below threshold at +130s -> resets sustained timer
        XCTAssertTrue(
            engine.evaluate(snapshot: AlertMetricsSnapshot(cpuUsage: 40), config: config, now: t0.addingTimeInterval(130)).isEmpty
        )
        // New spike at +140s
        XCTAssertTrue(
            engine.evaluate(snapshot: AlertMetricsSnapshot(cpuUsage: 92), config: config, now: t0.addingTimeInterval(140)).isEmpty
        )
        // At +319s (179s elapsed) -> still not triggered
        XCTAssertTrue(
            engine.evaluate(snapshot: AlertMetricsSnapshot(cpuUsage: 93), config: config, now: t0.addingTimeInterval(319)).isEmpty
        )
        // At +320s (180s elapsed) -> triggers!
        let triggered = engine.evaluate(
            snapshot: AlertMetricsSnapshot(cpuUsage: 93),
            config: config,
            now: t0.addingTimeInterval(320)
        )
        XCTAssertEqual(triggered.map(\.kind), [.sustainedHighCPU])
    }

    func testAlertEngineDiskThermalAndBatteryRules() {
        var engine = AlertEngine()
        let config = AlertConfig(isEnabled: true, cooldownSeconds: 300, diskFreeThresholdGB: 10, batteryThresholdPercent: 15)
        let t0 = Date(timeIntervalSince1970: 10_000)

        let lowDisk = VolumeSnapshot(
            name: "Macintosh HD",
            mountPath: "/",
            totalBytes: 500_000_000_000,
            availableBytes: 7_000_000_000,
            strictFreeBytes: 7_000_000_000,
            purgeableBytes: 0,
            usedBytes: 493_000_000_000,
            isInternal: true,
            isRemovable: false,
            isRoot: true
        )
        let hotLowBattery = PowerThermalMetrics(
            hasBattery: true,
            chargePercent: 12,
            chargingState: .discharging,
            externalConnected: false,
            isCharging: false,
            isFullyCharged: false,
            timeRemainingMinutes: 25,
            cycleCount: 100,
            designCycleCount: 1000,
            healthPercent: 94,
            nominalCapacitymAh: 5000,
            designCapacitymAh: 5300,
            voltageVolts: 11.4,
            amperageAmps: -1.5,
            batteryPowerWatts: -17.1,
            systemPowerWatts: 17.1,
            adapterWatts: nil,
            adapterPowerInWatts: nil,
            adapterName: nil,
            batteryTemperatureC: 37,
            thermalState: .serious,
            socTemperatureC: 88,
            socMaxTemperatureC: 92,
            fans: [],
            sensors: []
        )

        let alerts = engine.evaluate(
            snapshot: AlertMetricsSnapshot(rootVolume: lowDisk, powerThermal: hotLowBattery),
            config: config,
            now: t0
        )
        let kinds = Set(alerts.map(\.kind))
        XCTAssertEqual(kinds, [.lowDiskSpace, .thermalState, .lowBattery])
    }

    // MARK: - FEAT-09: Localization (ES / EN)

    func testLocalizationResolvesSpanishAndEnglishExplicitly() {
        let original = L10n.currentLanguage
        defer { L10n.setLanguage(original) }

        XCTAssertEqual(AppLanguage.spanish.resolved(preferredLanguages: ["en-US"]), .spanish)
        XCTAssertEqual(AppLanguage.english.resolved(preferredLanguages: ["es-CL"]), .english)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["es-ES", "en-US"]), .spanish)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["en-US", "es-ES"]), .english)

        L10n.setLanguage(.spanish)
        XCTAssertEqual(L10n.tr("tab.overview"), "Resumen")
        XCTAssertEqual(MenuBarMetric.memory.displayName, "Memoria RAM")

        L10n.setLanguage(.english)
        XCTAssertEqual(L10n.tr("tab.overview"), "Overview")
        XCTAssertEqual(MenuBarMetric.memory.displayName, "RAM Memory")
    }

    // MARK: - FEAT-10: Global Hotkey Config

    func testGlobalHotkeyDisplayAndValidation() {
        let def = GlobalHotkeyConfig.defaultShortcut
        XCTAssertTrue(def.isEnabled)
        XCTAssertTrue(def.isValid)
        XCTAssertEqual(def.displayString, "⌥⌘M")

        let noModifier = GlobalHotkeyConfig(isEnabled: true, keyCode: UInt32(kVK_ANSI_M), carbonModifiers: 0)
        XCTAssertFalse(noModifier.isValid)

        let shiftOnly = GlobalHotkeyConfig(isEnabled: true, keyCode: UInt32(kVK_ANSI_P), carbonModifiers: UInt32(shiftKey))
        XCTAssertFalse(shiftOnly.isValid)

        let ctrlShiftP = GlobalHotkeyConfig(
            isEnabled: true,
            keyCode: UInt32(kVK_ANSI_P),
            carbonModifiers: UInt32(controlKey | shiftKey)
        )
        XCTAssertTrue(ctrlShiftP.isValid)
        XCTAssertEqual(ctrlShiftP.displayString, "⌃⇧P")
    }

    // MARK: - FEAT-11: Shared Widget Snapshot Store & Health Calculation

    func testSystemSnapshotStoreRoundTripAndHealthCalculation() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-snapshot-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = SystemSnapshotStore(storageURL: tempURL)
        XCTAssertNil(store.load())

        let snapshot = SystemWidgetSnapshot(
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            cpuUsagePercent: 22.5,
            gpuUsagePercent: 11.0,
            memoryUsedBytes: 8_000_000_000,
            memoryTotalBytes: 16_000_000_000,
            memoryUsagePercent: 50.0,
            memoryPressureRaw: MemoryPressureLevel.normal.rawValue,
            diskName: "Macintosh HD",
            diskAvailableBytes: 150_000_000_000,
            diskTotalBytes: 500_000_000_000,
            diskUsagePercent: 70.0,
            hasBattery: true,
            batteryPercent: 80.0,
            isCharging: false,
            systemPowerWatts: 9.2,
            thermalStateRaw: ThermalPressureLevel.nominal.rawValue,
            networkDownloadBytesPerSec: 2_500_000,
            networkUploadBytesPerSec: 400_000,
            primaryInterfaceDisplayName: "Wi-Fi",
            localIPAddress: "192.168.1.25",
            healthLevel: .optimal
        )

        store.save(snapshot)
        let loaded = store.load()
        XCTAssertEqual(loaded, snapshot)
        XCTAssertTrue(snapshot.formattedStatusSummary().contains("MacPulse"))
        XCTAssertTrue(snapshot.formattedNetworkSummary().contains("192.168.1.25"))

        let criticalHealth = SystemWidgetSnapshot.computeHealth(
            cpuUsage: 40,
            memoryPressure: .critical,
            diskUsagePercent: 50,
            diskAvailableBytes: 200_000_000_000,
            thermalState: .nominal,
            hasBattery: false,
            batteryPercent: 0,
            isCharging: false
        )
        XCTAssertEqual(criticalHealth, .critical)
    }

    @MainActor
    func testAppStatePersistsLanguageHotkeyAndAlertsConfig() {
        let suiteName = "macpulse.ecosystem.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state1 = AppState(defaults: defaults)
        state1.appLanguage = .english
        state1.globalHotkeyConfig = GlobalHotkeyConfig(
            isEnabled: true,
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(controlKey | optionKey)
        )
        state1.alerts.config.isEnabled = true
        state1.alerts.config.cooldownSeconds = 1800

        let state2 = AppState(defaults: defaults)
        XCTAssertEqual(state2.appLanguage, .english)
        XCTAssertEqual(state2.globalHotkeyConfig.displayString, "⌃⌥K")
        XCTAssertTrue(state2.alerts.config.isEnabled)
        XCTAssertEqual(state2.alerts.config.cooldownSeconds, 1800)

        // Reset global L10n state back to system
        L10n.setLanguage(.system)
    }
}
