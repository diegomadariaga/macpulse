import Foundation
import IOKit

public struct NVMeSMARTHealth: Identifiable, Sendable, Equatable {
    public let id: String
    public let modelName: String
    public let firmwareRevision: String?
    public let criticalWarning: UInt8
    public let temperatureCelsius: Double?
    public let availableSparePercent: Int?
    public let availableSpareThresholdPercent: Int?
    public let percentageUsed: Int?
    public let dataReadBytes: UInt64?
    public let dataWrittenBytes: UInt64?
    public let powerOnHours: UInt64?
    public let powerCycles: UInt64?
    public let unsafeShutdowns: UInt64?
    public let mediaErrors: UInt64?

    public var healthRemainingPercent: Int? {
        guard let used = percentageUsed else { return nil }
        return max(0, min(100, 100 - used))
    }

    public var terabytesWritten: Double? {
        guard let written = dataWrittenBytes else { return nil }
        return Double(written) / 1_000_000_000_000.0
    }

    public var terabytesRead: Double? {
        guard let read = dataReadBytes else { return nil }
        return Double(read) / 1_000_000_000_000.0
    }

    public var statusLabel: String {
        if criticalWarning != 0 {
            return "Crítico"
        }
        if let errors = mediaErrors, errors > 0 {
            return "Advertencia"
        }
        if let used = percentageUsed, used >= 90 {
            return "Desgaste alto"
        }
        if let spare = availableSparePercent, let threshold = availableSpareThresholdPercent, spare <= threshold {
            return "Reserva baja"
        }
        return "Saludable"
    }

    public var isHealthy: Bool {
        statusLabel == "Saludable"
    }

    public init(
        id: String,
        modelName: String,
        firmwareRevision: String?,
        criticalWarning: UInt8,
        temperatureCelsius: Double?,
        availableSparePercent: Int?,
        availableSpareThresholdPercent: Int?,
        percentageUsed: Int?,
        dataReadBytes: UInt64?,
        dataWrittenBytes: UInt64?,
        powerOnHours: UInt64?,
        powerCycles: UInt64?,
        unsafeShutdowns: UInt64?,
        mediaErrors: UInt64?
    ) {
        self.id = id
        self.modelName = modelName
        self.firmwareRevision = firmwareRevision
        self.criticalWarning = criticalWarning
        self.temperatureCelsius = temperatureCelsius
        self.availableSparePercent = availableSparePercent
        self.availableSpareThresholdPercent = availableSpareThresholdPercent
        self.percentageUsed = percentageUsed
        self.dataReadBytes = dataReadBytes
        self.dataWrittenBytes = dataWrittenBytes
        self.powerOnHours = powerOnHours
        self.powerCycles = powerCycles
        self.unsafeShutdowns = unsafeShutdowns
        self.mediaErrors = mediaErrors
    }
}

/// Lee salud SMART, temperatura y TBW de SSDs NVMe internos vía IOKit (`NVMeSMARTLib.plugin`).
public final class NVMeSMARTMonitor: @unchecked Sendable {
    // Estructura COM de IONVMeSMARTInterface definida en <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
    private struct IONVMeSMARTInterfaceRaw {
        var reserved: UnsafeMutableRawPointer?
        var queryInterface:
            (
                @convention(c) (
                    UnsafeMutableRawPointer?,
                    CFUUIDBytes,
                    UnsafeMutablePointer<UnsafeMutableRawPointer?>?
                ) -> HRESULT
            )?
        var addRef: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
        var release: (@convention(c) (UnsafeMutableRawPointer?) -> ULONG)?
        var version: UInt16
        var revision: UInt16
        var smartReadData: (@convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> IOReturn)?
    }

    private let lock = NSLock()
    private var cachedDevices: [NVMeSMARTHealth] = []
    private var lastSampleTime: CFAbsoluteTime = 0
    private static let cacheTTL: CFAbsoluteTime = 60.0

    public init() {}

    public func sample(force: Bool = false) -> [NVMeSMARTHealth] {
        lock.lock()
        let now = CFAbsoluteTimeGetCurrent()
        if !force && !cachedDevices.isEmpty && (now - lastSampleTime) < Self.cacheTTL {
            let cached = cachedDevices
            lock.unlock()
            return cached
        }
        lock.unlock()

        let devices = Self.readAllNVMeDevices()

        lock.lock()
        cachedDevices = devices
        lastSampleTime = now
        lock.unlock()
        return devices
    }

    /// Parsea un bloque estándar NVMe SMART Log Page de 512 bytes (`NVMeSMARTData` empaquetado).
    public static func parseSMARTData(
        _ bytes: [UInt8],
        id: String,
        modelName: String,
        firmwareRevision: String?
    ) -> NVMeSMARTHealth? {
        guard bytes.count >= 192 else { return nil }

        let criticalWarning = bytes[0]
        let rawTempKelvin = UInt16(bytes[1]) | (UInt16(bytes[2]) << 8)
        let tempCelsius: Double?
        if rawTempKelvin >= 200 && rawTempKelvin <= 450 {
            tempCelsius = Double(rawTempKelvin) - 273.15
        } else {
            tempCelsius = nil
        }

        let availableSpare = Int(bytes[3])
        let availableSpareThreshold = Int(bytes[4])
        let percentageUsed = Int(bytes[5])

        let dataUnitsRead = readUInt64LE(bytes, offset: 32)
        let dataUnitsWritten = readUInt64LE(bytes, offset: 48)
        let powerCycles = readUInt64LE(bytes, offset: 112)
        let powerOnHours = readUInt64LE(bytes, offset: 128)
        let unsafeShutdowns = readUInt64LE(bytes, offset: 144)
        let mediaErrors = readUInt64LE(bytes, offset: 160)

        // Según especificación NVMe 1.0c+, cada Data Unit equivale a 1000 bloques de 512 bytes (512.000 bytes).
        let bytesPerUnit: UInt64 = 512_000
        let readBytes =
            dataUnitsRead.multipliedReportingOverflow(by: bytesPerUnit).overflow
            ? UInt64.max
            : (dataUnitsRead * bytesPerUnit)
        let writtenBytes =
            dataUnitsWritten.multipliedReportingOverflow(by: bytesPerUnit).overflow
            ? UInt64.max
            : (dataUnitsWritten * bytesPerUnit)

        return NVMeSMARTHealth(
            id: id,
            modelName: modelName,
            firmwareRevision: firmwareRevision,
            criticalWarning: criticalWarning,
            temperatureCelsius: tempCelsius,
            availableSparePercent: availableSpare <= 100 ? availableSpare : nil,
            availableSpareThresholdPercent: availableSpareThreshold <= 100 ? availableSpareThreshold : nil,
            percentageUsed: percentageUsed,
            dataReadBytes: readBytes,
            dataWrittenBytes: writtenBytes,
            powerOnHours: powerOnHours,
            powerCycles: powerCycles,
            unsafeShutdowns: unsafeShutdowns,
            mediaErrors: mediaErrors
        )
    }

    private static func readUInt64LE(_ bytes: [UInt8], offset: Int) -> UInt64 {
        guard offset + 8 <= bytes.count else { return 0 }
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(bytes[offset + i]) << (UInt64(i) * 8)
        }
        return value
    }

    private static func readAllNVMeDevices() -> [NVMeSMARTHealth] {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOBlockStorageDevice") else {
            return []
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        // UUIDs oficiales de <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
        let userClientTypeUUID = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F,
            0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F
        )
        let pluginInterfaceUUID = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )
        let smartInterfaceUUID = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF,
            0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6
        )

        var results: [NVMeSMARTHealth] = []
        var index = 0

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            // Filtrar solo dispositivos que declaran soporte NVMe SMART
            guard let capableRef = IORegistryEntryCreateCFProperty(service, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0),
                (capableRef.takeRetainedValue() as? Bool) == true
            else {
                continue
            }

            let deviceChars =
                (IORegistryEntryCreateCFProperty(service, "Device Characteristics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSDictionary)
            let rawModel = (deviceChars?["Product Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelName = (rawModel?.isEmpty == false) ? rawModel! : "Apple NVMe SSD"
            let rawFirmware = (deviceChars?["Product Revision Level"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let firmware = (rawFirmware?.isEmpty == false) ? rawFirmware : nil
            let serial = (deviceChars?["Serial Number"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let deviceID = serial ?? "\(modelName)-\(index)"
            index += 1

            var pluginInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
            var score: Int32 = 0
            let pluginKr = IOCreatePlugInInterfaceForService(
                service,
                userClientTypeUUID,
                pluginInterfaceUUID,
                &pluginInterface,
                &score
            )
            guard pluginKr == KERN_SUCCESS, let plugin = pluginInterface, let pluginVTable = plugin.pointee?.pointee else {
                continue
            }
            defer {
                _ = pluginVTable.Release(plugin)
            }

            var smartRawPtr: UnsafeMutableRawPointer?
            let queryResult = pluginVTable.QueryInterface(
                plugin,
                CFUUIDGetUUIDBytes(smartInterfaceUUID),
                &smartRawPtr
            )
            guard queryResult == 0, let smartPtr = smartRawPtr else {
                continue
            }

            let smartHandle = smartPtr.assumingMemoryBound(to: UnsafeMutablePointer<IONVMeSMARTInterfaceRaw>?.self)
            guard let smartVTable = smartHandle.pointee?.pointee else {
                continue
            }
            defer {
                _ = smartVTable.release?(smartPtr)
            }

            var buffer = [UInt8](repeating: 0, count: 512)
            let readResult: IOReturn = buffer.withUnsafeMutableBytes { rawBuf in
                guard let base = rawBuf.baseAddress, let readFn = smartVTable.smartReadData else {
                    return kIOReturnUnsupported
                }
                return readFn(smartPtr, base)
            }

            guard readResult == kIOReturnSuccess else {
                continue
            }

            if let parsed = parseSMARTData(buffer, id: deviceID, modelName: modelName, firmwareRevision: firmware) {
                results.append(parsed)
            }
        }

        return results
    }
}
