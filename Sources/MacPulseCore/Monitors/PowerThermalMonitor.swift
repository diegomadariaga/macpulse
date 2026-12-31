import Foundation
import IOKit

public final class PowerThermalMonitor: @unchecked Sendable {
    private let lock = NSLock()

    // Cached AppleSmartBattery handle
    private var batteryService: io_service_t = 0
    private var batteryDiscoveryAttempted = false

    // Cached AppleSMC connection & fan metadata
    private var smcConnection: io_connect_t = 0
    private var smcDiscoveryAttempted = false
    private var cachedFanSpecs: [(index: Int, name: String, minRPM: Double, maxRPM: Double)] = []

    // Cached IOHIDEventSystemClient for Apple Silicon temperature sensors
    private var hidLoader: HIDTemperatureReader?
    private var hidDiscoveryAttempted = false

    public init() {}

    deinit {
        if batteryService != 0 {
            IOObjectRelease(batteryService)
        }
        if smcConnection != 0 {
            IOServiceClose(smcConnection)
        }
    }

    public func sample(includeThermalDetails: Bool = true) -> PowerThermalMetrics {
        lock.lock()
        defer { lock.unlock() }

        let thermalState = ThermalPressureLevel.from(ProcessInfo.processInfo.thermalState)
        let batteryProps = readBatteryProperties()

        var fans: [FanSnapshot] = []
        var socAvgTemp: Double?
        var socMaxTemp: Double?
        var hidBatteryTemp: Double?
        var sensorReadings: [TemperatureSensorReading] = []

        if includeThermalDetails {
            fans = readFans()
            let tempSummary = readHIDTemperatures()
            socAvgTemp = tempSummary.socAverageC
            socMaxTemp = tempSummary.socMaxC
            hidBatteryTemp = tempSummary.batteryC
            sensorReadings = tempSummary.readings
        }

        return Self.buildMetrics(
            batteryProperties: batteryProps,
            thermalState: thermalState,
            socTemperatureC: socAvgTemp,
            socMaxTemperatureC: socMaxTemp,
            hidBatteryTemperatureC: hidBatteryTemp,
            fans: fans,
            sensors: sensorReadings
        )
    }

    // MARK: - AppleSmartBattery / IOPMPowerSource

    private func readBatteryProperties() -> [String: Any]? {
        if batteryService == 0 && !batteryDiscoveryAttempted {
            batteryDiscoveryAttempted = true
            discoverBatteryService()
        }
        guard batteryService != 0 else { return nil }

        if let dict = copyRegistryProperties(for: batteryService) {
            return dict
        }

        // Handle inválido (p. ej. tras despertar): reintentar una vez
        discoverBatteryService()
        guard batteryService != 0 else { return nil }
        return copyRegistryProperties(for: batteryService)
    }

    private func discoverBatteryService() {
        if batteryService != 0 {
            IOObjectRelease(batteryService)
            batteryService = 0
        }

        if let matching = IOServiceMatching("AppleSmartBattery") {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            if service != 0 {
                batteryService = service
                return
            }
        }

        if let matching = IOServiceMatching("IOPMPowerSource") {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
            if service != 0 {
                batteryService = service
            }
        }
    }

    private func copyRegistryProperties(for service: io_service_t) -> [String: Any]? {
        var unmanagedProps: Unmanaged<CFMutableDictionary>?
        let kr = IORegistryEntryCreateCFProperties(service, &unmanagedProps, kCFAllocatorDefault, 0)
        guard kr == KERN_SUCCESS, let props = unmanagedProps?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return props
    }

    // MARK: - Pure parsing (testeable sin hardware)

    public static func buildMetrics(
        batteryProperties: [String: Any]?,
        thermalState: ThermalPressureLevel,
        socTemperatureC: Double?,
        socMaxTemperatureC: Double?,
        hidBatteryTemperatureC: Double?,
        fans: [FanSnapshot],
        sensors: [TemperatureSensorReading]
    ) -> PowerThermalMetrics {
        guard let props = batteryProperties else {
            return PowerThermalMetrics(
                hasBattery: false,
                chargePercent: 0,
                chargingState: .desktop,
                externalConnected: true,
                isCharging: false,
                isFullyCharged: false,
                timeRemainingMinutes: nil,
                cycleCount: nil,
                designCycleCount: nil,
                healthPercent: nil,
                nominalCapacitymAh: nil,
                designCapacitymAh: nil,
                voltageVolts: nil,
                amperageAmps: nil,
                batteryPowerWatts: nil,
                systemPowerWatts: nil,
                adapterWatts: nil,
                adapterPowerInWatts: nil,
                adapterName: nil,
                batteryTemperatureC: hidBatteryTemperatureC,
                thermalState: thermalState,
                socTemperatureC: socTemperatureC,
                socMaxTemperatureC: socMaxTemperatureC,
                fans: fans,
                sensors: sensors
            )
        }

        let batteryInstalled = boolValue(props["BatteryInstalled"]) ?? true
        let externalConnected = boolValue(props["ExternalConnected"]) ?? false
        let isCharging = boolValue(props["IsCharging"]) ?? false
        let isFullyCharged = boolValue(props["FullyCharged"]) ?? false
        let batteryData = props["BatteryData"] as? [String: Any]
        let telemetry = props["PowerTelemetryData"] as? [String: Any]
        let adapterDetails = props["AdapterDetails"] as? [String: Any]

        // Porcentaje de carga
        let currentCap = doubleValue(props["CurrentCapacity"]) ?? doubleValue(batteryData?["CurrentCapacity"]) ?? 0
        let maxCap = doubleValue(props["MaxCapacity"]) ?? doubleValue(batteryData?["MaxCapacity"]) ?? 100
        let chargePercent: Double
        if maxCap > 0 {
            chargePercent = min(100, max(0, (currentCap / maxCap) * 100.0))
        } else {
            chargePercent = 0
        }

        // Estado de carga
        let chargingState: BatteryChargingState
        if !batteryInstalled {
            chargingState = .desktop
        } else if isCharging {
            chargingState = .charging
        } else if isFullyCharged && externalConnected {
            chargingState = .full
        } else if externalConnected {
            chargingState = .onAdapterNotCharging
        } else {
            chargingState = .discharging
        }

        // Capacidad y salud
        let designCap = intValue(props["DesignCapacity"]) ?? intValue(batteryData?["DesignCapacity"])
        let nominalCap =
            intValue(props["NominalChargeCapacity"])
            ?? intValue(batteryData?["NominalChargeCapacity"])
            ?? intValue(props["AppleRawMaxCapacity"])
            ?? intValue(batteryData?["AppleRawMaxCapacity"])
        let healthPercent: Double?
        if let nominal = nominalCap, let design = designCap, design > 0 {
            healthPercent = min(100.0, max(0.0, (Double(nominal) / Double(design)) * 100.0))
        } else {
            healthPercent = nil
        }

        let cycleCount = intValue(props["CycleCount"]) ?? intValue(batteryData?["CycleCount"])
        let designCycleCount = intValue(props["DesignCycleCount9C"])

        // Voltaje (mV → V) y amperaje instantáneo (mA → A, con signo)
        let voltageMv = doubleValue(props["Voltage"]) ?? doubleValue(props["AppleRawBatteryVoltage"])
        let voltageVolts = voltageMv.map { $0 / 1000.0 }

        let instantAmpMa =
            signedInt64Value(props["InstantAmperage"])
            ?? signedInt64Value(props["Amperage"])
        let amperageAmps = instantAmpMa.map { Double($0) / 1000.0 }

        // Potencia de batería en Watts (con signo: <0 descargando, >0 cargando)
        let telemetryBatteryMw = signedInt64Value(telemetry?["BatteryPower"]) ?? signedInt64Value(batteryData?["BatteryPower"])
        let computedBatteryWatts: Double?
        if let v = voltageVolts, let a = amperageAmps {
            computedBatteryWatts = v * a
        } else if let mw = telemetryBatteryMw {
            computedBatteryWatts = Double(mw) / 1000.0
        } else {
            computedBatteryWatts = nil
        }

        // Potencia total del sistema en Watts (positiva)
        let systemLoadMw = positivePowerMilliwatts(telemetry?["SystemLoad"])
        let systemPowerInMw = positivePowerMilliwatts(telemetry?["SystemPowerIn"])
        let adapterPowerInWatts = systemPowerInMw.map { Double($0) / 1000.0 }

        let systemPowerWatts: Double?
        if let loadMw = systemLoadMw, loadMw > 0 {
            systemPowerWatts = Double(loadMw) / 1000.0
        } else if let batW = computedBatteryWatts, !externalConnected {
            systemPowerWatts = abs(batW)
        } else if let inW = adapterPowerInWatts, inW > 0 {
            let batW = computedBatteryWatts ?? 0
            systemPowerWatts = max(0, inW - max(0, batW))
        } else if let batW = computedBatteryWatts {
            systemPowerWatts = abs(batW)
        } else {
            systemPowerWatts = nil
        }

        // Adaptador USB-C / MagSafe
        let adapterWatts = intValue(adapterDetails?["Watts"]).flatMap { $0 > 0 ? $0 : nil }
        let adapterName: String? = {
            if let desc = adapterDetails?["Description"] as? String, !desc.isEmpty {
                return desc
            }
            if let name = adapterDetails?["Name"] as? String, !name.isEmpty {
                return name
            }
            return externalConnected ? "Adaptador AC" : nil
        }()

        // Tiempo estimado restante (minutos; 65535 = desconocido)
        let timeRemainingMinutes: Int? = {
            guard batteryInstalled else { return nil }
            if isCharging {
                let ttf = intValue(props["AvgTimeToFull"]) ?? intValue(props["TimeRemaining"])
                return validMinutes(ttf)
            } else if !externalConnected {
                let tte = intValue(props["TimeRemaining"]) ?? intValue(props["AvgTimeToEmpty"]) ?? intValue(batteryData?["AvgTimeToEmpty"])
                return validMinutes(tte)
            }
            return nil
        }()

        // Temperatura de batería (AppleSmartBattery usa centésimas de °C, ej. 2950 → 29.5 °C)
        let batteryTempC: Double? = {
            if let rawTemp = doubleValue(props["Temperature"]), rawTemp > 0 {
                let celsius = rawTemp > 200 ? (rawTemp / 100.0) : rawTemp
                if celsius >= 5.0 && celsius <= 100.0 {
                    return celsius
                }
            }
            return hidBatteryTemperatureC
        }()

        return PowerThermalMetrics(
            hasBattery: batteryInstalled,
            chargePercent: chargePercent,
            chargingState: chargingState,
            externalConnected: externalConnected,
            isCharging: isCharging,
            isFullyCharged: isFullyCharged,
            timeRemainingMinutes: timeRemainingMinutes,
            cycleCount: cycleCount,
            designCycleCount: designCycleCount,
            healthPercent: healthPercent,
            nominalCapacitymAh: nominalCap,
            designCapacitymAh: designCap,
            voltageVolts: voltageVolts,
            amperageAmps: amperageAmps,
            batteryPowerWatts: computedBatteryWatts,
            systemPowerWatts: systemPowerWatts,
            adapterWatts: adapterWatts,
            adapterPowerInWatts: adapterPowerInWatts,
            adapterName: adapterName,
            batteryTemperatureC: batteryTempC,
            thermalState: thermalState,
            socTemperatureC: socTemperatureC,
            socMaxTemperatureC: socMaxTemperatureC,
            fans: fans,
            sensors: sensors
        )
    }

    private static func validMinutes(_ raw: Int?) -> Int? {
        guard let value = raw, value > 0, value < 65535, value <= 72 * 60 else {
            return nil
        }
        return value
    }

    private static func positivePowerMilliwatts(_ raw: Any?) -> Int64? {
        guard let val = signedInt64Value(raw), val >= 0, val < 500_000 else {
            return nil
        }
        return val
    }

    public static func signedInt64Value(_ raw: Any?) -> Int64? {
        if let n = raw as? NSNumber {
            // IOKit suele empaquetar enteros negativos de 64 bits como UInt64 bit-pattern en CFNumber
            let u = n.uint64Value
            return Int64(bitPattern: u)
        }
        if let i = raw as? Int64 { return i }
        if let u = raw as? UInt64 { return Int64(bitPattern: u) }
        if let i = raw as? Int { return Int64(i) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let i = raw as? Int { return i }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        return nil
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return nil
    }

    // MARK: - AppleSMC (Ventiladores)

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var pLimitData: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var keyInfo: (UInt32, UInt32, UInt8) = (0, 0, 0)
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes:
            (
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
            ) = (
                0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
            )
    }

    private func ensureSMCConnection() -> Bool {
        if smcConnection != 0 { return true }
        guard !smcDiscoveryAttempted else { return false }
        smcDiscoveryAttempted = true

        guard let matching = IOServiceMatching("AppleSMC") else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS, conn != 0 else { return false }
        smcConnection = conn

        discoverFanSpecs()
        return true
    }

    private func discoverFanSpecs() {
        cachedFanSpecs.removeAll()
        guard let countVal = readSMCNumericKey("FNum") else { return }
        let fanCount = Int(countVal.rounded())
        guard fanCount > 0 && fanCount <= 8 else { return }

        for i in 0..<fanCount {
            let minRPM = readSMCNumericKey("F\(i)Mn") ?? 0
            let maxRPM = readSMCNumericKey("F\(i)Mx") ?? 0
            let name: String
            if fanCount == 1 {
                name = "Ventilador"
            } else if fanCount == 2 {
                name = i == 0 ? "Ventilador izquierdo" : "Ventilador derecho"
            } else {
                name = "Ventilador \(i + 1)"
            }
            cachedFanSpecs.append((index: i, name: name, minRPM: minRPM, maxRPM: maxRPM))
        }
    }

    private func readFans() -> [FanSnapshot] {
        guard ensureSMCConnection(), !cachedFanSpecs.isEmpty else { return [] }
        var snapshots: [FanSnapshot] = []
        snapshots.reserveCapacity(cachedFanSpecs.count)
        for spec in cachedFanSpecs {
            let current = readSMCNumericKey("F\(spec.index)Ac") ?? 0
            snapshots.append(
                FanSnapshot(
                    id: spec.index,
                    name: spec.name,
                    currentRPM: max(0, current),
                    minRPM: max(0, spec.minRPM),
                    maxRPM: max(0, spec.maxRPM)
                )
            )
        }
        return snapshots
    }

    private func readSMCNumericKey(_ keyName: String) -> Double? {
        guard smcConnection != 0 else { return nil }
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = Self.fourCC(keyName)
        input.data8 = 9 // kSMCGetKeyInfo

        var outputSize = MemoryLayout<SMCKeyData>.stride
        let infoKR = IOConnectCallStructMethod(
            smcConnection,
            2,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outputSize
        )
        guard infoKR == KERN_SUCCESS, output.result == 0 else { return nil }

        let dataSize = output.keyInfo.0
        let dataType = output.keyInfo.1
        guard dataSize > 0, dataSize <= 32 else { return nil }

        input.keyInfo.0 = dataSize
        input.data8 = 5 // kSMCReadKey
        output = SMCKeyData()
        outputSize = MemoryLayout<SMCKeyData>.stride

        let readKR = IOConnectCallStructMethod(
            smcConnection,
            2,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outputSize
        )
        guard readKR == KERN_SUCCESS, output.result == 0 else { return nil }

        let bytes: [UInt8] = withUnsafeBytes(of: output.bytes) {
            Array($0.prefix(Int(dataSize)))
        }
        return Self.decodeSMCValue(type: dataType, bytes: bytes)
    }

    public static func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    public static func decodeSMCValue(type: UInt32, bytes: [UInt8]) -> Double? {
        let fltType = fourCC("flt ")
        let fpe2Type = fourCC("fpe2")
        let ui8Type = fourCC("ui8 ")
        let ui16Type = fourCC("ui16")
        let ui32Type = fourCC("ui32")
        let sp78Type = fourCC("sp78")

        switch type {
        case fltType where bytes.count >= 4:
            let bits =
                UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let value = Float(bitPattern: bits)
            return value.isFinite ? Double(value) : nil

        case fpe2Type where bytes.count >= 2:
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0

        case ui8Type where !bytes.isEmpty:
            return Double(bytes[0])

        case ui16Type where bytes.count >= 2:
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw)

        case ui32Type where bytes.count >= 4:
            let raw =
                (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(raw)

        case sp78Type where bytes.count >= 2:
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0

        default:
            return nil
        }
    }

    // MARK: - IOHIDEventSystemClient (Sensores térmicos Apple Silicon)

    private struct TemperatureSummary {
        let socAverageC: Double?
        let socMaxC: Double?
        let batteryC: Double?
        let readings: [TemperatureSensorReading]
    }

    private func readHIDTemperatures() -> TemperatureSummary {
        if !hidDiscoveryAttempted {
            hidDiscoveryAttempted = true
            hidLoader = HIDTemperatureReader()
        }
        guard let loader = hidLoader else {
            return TemperatureSummary(socAverageC: nil, socMaxC: nil, batteryC: nil, readings: [])
        }
        let rawSamples = loader.sampleTemperatures()
        return Self.aggregateTemperatures(rawSamples)
    }

    public static func aggregateTemperatures(_ rawSamples: [(name: String, celsius: Double)]) -> (
        socAverageC: Double?, socMaxC: Double?, batteryC: Double?, readings: [TemperatureSensorReading]
    ) {
        var socTemps: [Double] = []
        var gpuTemps: [Double] = []
        var nandTemps: [Double] = []
        var batteryTemps: [Double] = []

        for sample in rawSamples {
            let temp = sample.celsius
            guard temp.isFinite, temp >= 5.0, temp <= 125.0 else { continue }
            let lower = sample.name.lowercased()
            if lower.contains("tcal") { continue }

            if lower.contains("battery") || lower.contains("gas gauge") {
                batteryTemps.append(temp)
            } else if lower.contains("gpu") {
                gpuTemps.append(temp)
            } else if lower.contains("nand") {
                nandTemps.append(temp)
            } else if lower.contains("tdie") || lower.contains("soc") || lower.contains("pacc") || lower.contains("eacc")
                || lower.contains("pmgr")
            {
                socTemps.append(temp)
            }
        }

        let socAvg = socTemps.isEmpty ? nil : (socTemps.reduce(0, +) / Double(socTemps.count))
        let socMax = socTemps.max()
        let batteryAvg = batteryTemps.isEmpty ? nil : (batteryTemps.reduce(0, +) / Double(batteryTemps.count))

        var readings: [TemperatureSensorReading] = []
        if let socAvg {
            readings.append(TemperatureSensorReading(id: "soc-avg", name: "SoC (media)", celsius: socAvg))
        }
        if let socMax {
            readings.append(TemperatureSensorReading(id: "soc-max", name: "SoC (pico)", celsius: socMax))
        }
        if let gpuMax = gpuTemps.max() {
            readings.append(TemperatureSensorReading(id: "gpu-max", name: "GPU", celsius: gpuMax))
        }
        if let nandAvg = nandTemps.isEmpty ? nil : (nandTemps.reduce(0, +) / Double(nandTemps.count)) {
            readings.append(TemperatureSensorReading(id: "nand", name: "SSD / NAND", celsius: nandAvg))
        }
        if let batteryAvg {
            readings.append(TemperatureSensorReading(id: "battery", name: "Batería", celsius: batteryAvg))
        }

        return (socAvg, socMax, batteryAvg, readings)
    }

    private static func aggregateTemperatures(_ rawSamples: [(name: String, celsius: Double)]) -> TemperatureSummary {
        let tuple: (socAverageC: Double?, socMaxC: Double?, batteryC: Double?, readings: [TemperatureSensorReading]) =
            aggregateTemperatures(rawSamples)
        return TemperatureSummary(
            socAverageC: tuple.socAverageC,
            socMaxC: tuple.socMaxC,
            batteryC: tuple.batteryC,
            readings: tuple.readings
        )
    }
}

/// Lector dinámico de sensores de temperatura vía `IOHIDEventSystemClient` (sin dependencias privadas en tiempo de compilación).
private final class HIDTemperatureReader {
    private typealias CreateClientFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

    private static let kIOHIDEventTypeTemperature: Int64 = 15
    private static let kIOHIDEventFieldTemperatureLevel: Int32 = 15 << 16

    private let handle: UnsafeMutableRawPointer
    private let client: CFTypeRef
    private let copyServices: CopyServicesFn
    private let copyProp: CopyPropFn
    private let copyEvent: CopyEventFn
    private let getFloat: GetFloatFn

    init?() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
            return nil
        }
        guard
            let pCreate = dlsym(h, "IOHIDEventSystemClientCreate"),
            let pMatch = dlsym(h, "IOHIDEventSystemClientSetMatching"),
            let pServices = dlsym(h, "IOHIDEventSystemClientCopyServices"),
            let pProp = dlsym(h, "IOHIDServiceClientCopyProperty"),
            let pEvent = dlsym(h, "IOHIDServiceClientCopyEvent"),
            let pFloat = dlsym(h, "IOHIDEventGetFloatValue")
        else {
            dlclose(h)
            return nil
        }

        let createClient = unsafeBitCast(pCreate, to: CreateClientFn.self)
        let setMatching = unsafeBitCast(pMatch, to: SetMatchingFn.self)

        guard let client = createClient(kCFAllocatorDefault)?.takeRetainedValue() else {
            dlclose(h)
            return nil
        }

        let matching: NSDictionary = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 5
        ]
        setMatching(client, matching)

        self.handle = h
        self.client = client
        self.copyServices = unsafeBitCast(pServices, to: CopyServicesFn.self)
        self.copyProp = unsafeBitCast(pProp, to: CopyPropFn.self)
        self.copyEvent = unsafeBitCast(pEvent, to: CopyEventFn.self)
        self.getFloat = unsafeBitCast(pFloat, to: GetFloatFn.self)
    }

    deinit {
        dlclose(handle)
    }

    func sampleTemperatures() -> [(name: String, celsius: Double)] {
        guard let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else {
            return []
        }

        var results: [(name: String, celsius: Double)] = []
        results.reserveCapacity(services.count)
        for service in services {
            guard let event = copyEvent(service, Self.kIOHIDEventTypeTemperature, 0, 0)?.takeRetainedValue() else {
                continue
            }
            let celsius = getFloat(event, Self.kIOHIDEventFieldTemperatureLevel)
            guard celsius.isFinite else { continue }
            let name = (copyProp(service, "Product" as CFString)?.takeRetainedValue() as? String) ?? "Sensor"
            results.append((name: name, celsius: celsius))
        }
        return results
    }
}
