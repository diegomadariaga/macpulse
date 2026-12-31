import Foundation
import XCTest
@testable import MacPulseCore

final class PowerThermalAndSiliconTests: XCTestCase {
    func testSignedInt64DecodesUnsignedBitPatternFromIOKit() {
        // -448 mA como bit-pattern UInt64 devuelto por AppleSmartBattery
        let unsignedNegative = UInt64(bitPattern: -448)
        XCTAssertEqual(PowerThermalMonitor.signedInt64Value(NSNumber(value: unsignedNegative)), -448)
        XCTAssertEqual(PowerThermalMonitor.signedInt64Value(NSNumber(value: 1500)), 1500)
    }

    func testBuildMetricsParsesDischargingMacBookBatteryAndTelemetry() {
        let props: [String: Any] = [
            "BatteryInstalled": true,
            "ExternalConnected": false,
            "IsCharging": false,
            "FullyCharged": false,
            "CurrentCapacity": 83,
            "MaxCapacity": 100,
            "CycleCount": 277,
            "DesignCycleCount9C": 1000,
            "Voltage": 12314,
            "InstantAmperage": NSNumber(value: UInt64(bitPattern: -448)),
            "TimeRemaining": 444,
            "Temperature": 2860,
            "BatteryData": [
                "DesignCapacity": 6249,
                "NominalChargeCapacity": 5750
            ],
            "PowerTelemetryData": [
                "SystemLoad": 5394,
                "BatteryPower": NSNumber(value: UInt64(bitPattern: -5394)),
                "SystemPowerIn": 0
            ]
        ]

        let metrics = PowerThermalMonitor.buildMetrics(
            batteryProperties: props,
            thermalState: .nominal,
            socTemperatureC: 35.2,
            socMaxTemperatureC: 36.4,
            hidBatteryTemperatureC: 28.0,
            fans: [FanSnapshot(id: 0, name: "Ventilador izquierdo", currentRPM: 0, minRPM: 2317, maxRPM: 7826)],
            sensors: [TemperatureSensorReading(id: "soc-avg", name: "SoC (media)", celsius: 35.2)]
        )

        XCTAssertTrue(metrics.hasBattery)
        XCTAssertEqual(metrics.chargePercent, 83.0, accuracy: 0.01)
        XCTAssertEqual(metrics.chargingState, .discharging)
        XCTAssertEqual(metrics.timeRemainingMinutes, 444)
        XCTAssertEqual(metrics.cycleCount, 277)
        XCTAssertEqual(metrics.designCycleCount, 1000)
        XCTAssertEqual(metrics.healthPercent ?? 0, (5750.0 / 6249.0) * 100.0, accuracy: 0.05)
        XCTAssertEqual(metrics.systemPowerWatts ?? 0, 5.394, accuracy: 0.01)
        XCTAssertLessThan(metrics.batteryPowerWatts ?? 0, 0)
        XCTAssertEqual(metrics.batteryTemperatureC ?? 0, 28.6, accuracy: 0.05)
        XCTAssertEqual(metrics.socTemperatureC ?? 0, 35.2, accuracy: 0.01)
        XCTAssertEqual(metrics.fans.count, 1)
    }

    func testBuildMetricsHandlesDesktopMacWithoutBattery() {
        let metrics = PowerThermalMonitor.buildMetrics(
            batteryProperties: nil,
            thermalState: .fair,
            socTemperatureC: 42.5,
            socMaxTemperatureC: 45.0,
            hidBatteryTemperatureC: nil,
            fans: [],
            sensors: []
        )

        XCTAssertFalse(metrics.hasBattery)
        XCTAssertEqual(metrics.chargingState, .desktop)
        XCTAssertEqual(metrics.thermalState, .fair)
        XCTAssertEqual(metrics.socTemperatureC ?? 0, 42.5, accuracy: 0.01)
        XCTAssertNil(metrics.timeRemainingMinutes)
    }

    func testDecodeSMCValuesSupportsAppleSiliconFloatAndLegacyFPE2() {
        // [0, 208, 16, 69] little-endian IEEE 754 float = 2317.0 RPM
        let fltBytes: [UInt8] = [0, 208, 16, 69]
        let decodedFlt = PowerThermalMonitor.decodeSMCValue(type: PowerThermalMonitor.fourCC("flt "), bytes: fltBytes)
        XCTAssertEqual(decodedFlt ?? 0, 2317.0, accuracy: 0.1)

        // fpe2 big-endian 14.2 fixed point: 2400 RPM = 9600 = 0x2580
        let fpe2Bytes: [UInt8] = [0x25, 0x80]
        let decodedFpe2 = PowerThermalMonitor.decodeSMCValue(type: PowerThermalMonitor.fourCC("fpe2"), bytes: fpe2Bytes)
        XCTAssertEqual(decodedFpe2 ?? 0, 2400.0, accuracy: 0.01)

        let ui8Bytes: [UInt8] = [2]
        XCTAssertEqual(PowerThermalMonitor.decodeSMCValue(type: PowerThermalMonitor.fourCC("ui8 "), bytes: ui8Bytes), 2.0)
    }

    func testAggregateTemperaturesFiltersSentinelAndCalibrationSensors() {
        let raw: [(name: String, celsius: Double)] = [
            ("PMU tdev5", -9201.1),
            ("PMU tcal", 51.8),
            ("PMU tdie1", 34.0),
            ("PMU tdie8", 38.0),
            ("gas gauge battery", 28.5),
            ("GPU MTR Temp Sensor1", 39.0),
            ("NAND CH0 temp", 31.0)
        ]

        let summary: (socAverageC: Double?, socMaxC: Double?, batteryC: Double?, readings: [TemperatureSensorReading]) =
            PowerThermalMonitor.aggregateTemperatures(raw)

        XCTAssertEqual(summary.socAverageC ?? 0, 36.0, accuracy: 0.01)
        XCTAssertEqual(summary.socMaxC ?? 0, 38.0, accuracy: 0.01)
        XCTAssertEqual(summary.batteryC ?? 0, 28.5, accuracy: 0.01)
        XCTAssertEqual(summary.readings.count, 5)
    }

    func testSiliconEnergyMonitorParsesUnitsAndSubsystems() {
        let entries: [SiliconEnergyMonitor.EnergyChannelEntry] = [
            .init(name: "CPU Energy", value: 2500, unit: "mJ"),
            .init(name: "GPU Energy", value: 1_500_000_000, unit: "nJ"),
            .init(name: "ANE", value: 800_000, unit: "uJ"),
            .init(name: "AVE", value: 300, unit: "mJ"),
            .init(name: "ISP", value: 100, unit: "mJ"),
            .init(name: "DRAM", value: 500, unit: "mJ")
        ]

        let metrics = SiliconEnergyMonitor.parseChannelReadings(entries, elapsedSeconds: 0.5)
        XCTAssertTrue(metrics.isAvailable)
        XCTAssertEqual(metrics.cpuPowerWatts, 5.0, accuracy: 0.01)
        XCTAssertEqual(metrics.gpuPowerWatts, 3.0, accuracy: 0.01)
        XCTAssertEqual(metrics.anePowerWatts, 1.6, accuracy: 0.01)
        XCTAssertEqual(metrics.avePowerWatts, 0.6, accuracy: 0.01)
        XCTAssertEqual(metrics.ispPowerWatts, 0.2, accuracy: 0.01)
        XCTAssertEqual(metrics.mediaEnginePowerWatts, 0.8, accuracy: 0.01)
        XCTAssertEqual(metrics.dramPowerWatts, 1.0, accuracy: 0.01)
        XCTAssertEqual(metrics.totalPackagePowerWatts, 11.4, accuracy: 0.01)
        XCTAssertTrue(metrics.isANEActive)
        XCTAssertTrue(metrics.isMediaEngineActive)
        XCTAssertEqual(metrics.aneActivityPercent, 20.0, accuracy: 0.1)
    }

    func testPowerThermalAndSiliconMonitorsSmokeOnLiveHardware() {
        let powerMonitor = PowerThermalMonitor()
        let powerMetrics = powerMonitor.sample(includeThermalDetails: true)
        XCTAssertGreaterThanOrEqual(powerMetrics.chargePercent, 0)
        XCTAssertLessThanOrEqual(powerMetrics.chargePercent, 100)

        let siliconMonitor = SiliconEnergyMonitor()
        _ = siliconMonitor.sample()
        Thread.sleep(forTimeInterval: 0.12)
        let siliconMetrics = siliconMonitor.sample()
        XCTAssertGreaterThanOrEqual(siliconMetrics.cpuPowerWatts, 0)
        XCTAssertGreaterThanOrEqual(siliconMetrics.anePowerWatts, 0)
        XCTAssertGreaterThanOrEqual(siliconMetrics.totalPackagePowerWatts, 0)
    }

    func testPowerAndThermalFormattingHelpers() {
        XCTAssertEqual(Formatting.watts(5.43), "5.4 W")
        XCTAssertEqual(Formatting.compactWatts(5.43), "5.4W")
        XCTAssertEqual(Formatting.compactWatts(104.2), "104W")
        XCTAssertEqual(Formatting.signedWatts(-6.2), "−6.2 W")
        XCTAssertEqual(Formatting.signedWatts(24.5), "+24.5 W")
        XCTAssertEqual(Formatting.temperature(35.67), "35.7 °C")
        XCTAssertEqual(Formatting.rpm(2400), "2400 RPM")
        XCTAssertEqual(Formatting.duration(minutes: 444), "7 h 24 min")
        XCTAssertEqual(Formatting.duration(minutes: 45), "45 min")
    }

    @MainActor
    func testMenuBarConfigPersistsPowerAndBatteryAndFormatsTitle() {
        let suite = "com.macpulse.tests.power.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        do {
            let state = AppState(defaults: defaults)
            defer { state.stop() }
            state.menuBarConfig = MenuBarConfig(
                showNetwork: false,
                showPower: true,
                showBattery: true
            )
            state.powerThermal = PowerThermalMetrics(
                hasBattery: true,
                chargePercent: 83,
                chargingState: .discharging,
                externalConnected: false,
                isCharging: false,
                isFullyCharged: false,
                timeRemainingMinutes: 420,
                cycleCount: 200,
                designCycleCount: 1000,
                healthPercent: 92,
                nominalCapacitymAh: 5750,
                designCapacitymAh: 6249,
                voltageVolts: 12.3,
                amperageAmps: -0.5,
                batteryPowerWatts: -6.15,
                systemPowerWatts: 6.2,
                adapterWatts: nil,
                adapterPowerInWatts: nil,
                adapterName: nil,
                batteryTemperatureC: 28.5,
                thermalState: .nominal,
                socTemperatureC: 35.0,
                socMaxTemperatureC: 36.5,
                fans: [],
                sensors: []
            )
            let title = state.menuBarTitle ?? ""
            XCTAssertTrue(title.contains("6.2W"))
            XCTAssertTrue(title.contains("BAT 83%"))
        }

        let reloaded = AppState(defaults: defaults)
        defer { reloaded.stop() }
        XCTAssertTrue(reloaded.menuBarConfig.showPower)
        XCTAssertTrue(reloaded.menuBarConfig.showBattery)
    }
}
