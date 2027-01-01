import Foundation

public struct RingBuffer<Element: Sendable>: Sendable {
    public let capacity: Int
    private var storage: [Element] = []
    private var head: Int = 0

    public init(capacity: Int = 60) {
        self.capacity = Swift.max(1, capacity)
        self.storage.reserveCapacity(self.capacity)
    }

    public mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[head] = element
            head += 1
            if head == capacity {
                head = 0
            }
        }
    }

    public var count: Int {
        storage.count
    }

    public var elements: [Element] {
        guard head != 0, storage.count == capacity else {
            return storage
        }
        var result: [Element] = []
        result.reserveCapacity(capacity)
        result.append(contentsOf: storage[head..<capacity])
        result.append(contentsOf: storage[0..<head])
        return result
    }

    public var latest: Element? {
        guard !storage.isEmpty else { return nil }
        if storage.count < capacity {
            return storage.last
        }
        let lastIndex = head == 0 ? (capacity - 1) : (head - 1)
        return storage[lastIndex]
    }

    public var isEmpty: Bool {
        storage.isEmpty
    }

    public mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
    }
}

extension RingBuffer: RandomAccessCollection {
    public var startIndex: Int { 0 }
    public var endIndex: Int { storage.count }

    public func index(after i: Int) -> Int { i + 1 }
    public func index(before i: Int) -> Int { i - 1 }

    public subscript(position: Int) -> Element {
        precondition(position >= 0 && position < storage.count, "RingBuffer index out of range")
        if storage.count < capacity || head == 0 {
            return storage[position]
        }
        let physicalIndex = head + position
        return storage[physicalIndex < capacity ? physicalIndex : (physicalIndex - capacity)]
    }
}

public struct NetworkInterfaceSnapshot: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let displayName: String
    public let ipAddress: String?
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let sessionDownloadBytes: UInt64
    public let sessionUploadBytes: UInt64
    public let isActive: Bool

    public init(
        name: String,
        displayName: String,
        ipAddress: String?,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        sessionDownloadBytes: UInt64,
        sessionUploadBytes: UInt64,
        isActive: Bool
    ) {
        self.id = name
        self.name = name
        self.displayName = displayName
        self.ipAddress = ipAddress
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.sessionDownloadBytes = sessionDownloadBytes
        self.sessionUploadBytes = sessionUploadBytes
        self.isActive = isActive
    }
}

public struct NetworkMetrics: Sendable, Equatable {
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let sessionDownloadBytes: UInt64
    public let sessionUploadBytes: UInt64
    public let primaryInterfaceName: String
    public let primaryInterfaceDisplayName: String
    public let localIPAddress: String?
    public let interfaces: [NetworkInterfaceSnapshot]

    public static let empty = NetworkMetrics(
        downloadBytesPerSec: 0,
        uploadBytesPerSec: 0,
        sessionDownloadBytes: 0,
        sessionUploadBytes: 0,
        primaryInterfaceName: "—",
        primaryInterfaceDisplayName: "Sin red",
        localIPAddress: nil,
        interfaces: []
    )

    public init(
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        sessionDownloadBytes: UInt64,
        sessionUploadBytes: UInt64,
        primaryInterfaceName: String,
        primaryInterfaceDisplayName: String,
        localIPAddress: String?,
        interfaces: [NetworkInterfaceSnapshot]
    ) {
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.sessionDownloadBytes = sessionDownloadBytes
        self.sessionUploadBytes = sessionUploadBytes
        self.primaryInterfaceName = primaryInterfaceName
        self.primaryInterfaceDisplayName = primaryInterfaceDisplayName
        self.localIPAddress = localIPAddress
        self.interfaces = interfaces
    }
}

public enum CoreKind: String, Sendable, Equatable {
    case performance = "P-core"
    case efficiency = "E-core"
    case standard = "Núcleo"
}

public struct CPUCoreUsage: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: CoreKind
    public let usage: Double

    public init(id: Int, kind: CoreKind, usage: Double) {
        self.id = id
        self.kind = kind
        self.usage = usage
    }
}

public struct CPUMetrics: Sendable, Equatable {
    public let totalUsage: Double
    public let userUsage: Double
    public let systemUsage: Double
    public let idleUsage: Double
    public let cores: [CPUCoreUsage]
    public let performanceCoreCount: Int
    public let efficiencyCoreCount: Int

    public static let empty = CPUMetrics(
        totalUsage: 0,
        userUsage: 0,
        systemUsage: 0,
        idleUsage: 100,
        cores: [],
        performanceCoreCount: 0,
        efficiencyCoreCount: 0
    )

    public init(
        totalUsage: Double,
        userUsage: Double,
        systemUsage: Double,
        idleUsage: Double,
        cores: [CPUCoreUsage],
        performanceCoreCount: Int,
        efficiencyCoreCount: Int
    ) {
        self.totalUsage = totalUsage
        self.userUsage = userUsage
        self.systemUsage = systemUsage
        self.idleUsage = idleUsage
        self.cores = cores
        self.performanceCoreCount = performanceCoreCount
        self.efficiencyCoreCount = efficiencyCoreCount
    }
}

public struct GPUMetrics: Sendable, Equatable {
    public let isAvailable: Bool
    public let modelName: String
    public let deviceUtilization: Double
    public let rendererUtilization: Double
    public let tilerUtilization: Double
    public let inUseMemoryBytes: UInt64
    public let allocatedMemoryBytes: UInt64

    public static let empty = GPUMetrics(
        isAvailable: false,
        modelName: "Apple GPU",
        deviceUtilization: 0,
        rendererUtilization: 0,
        tilerUtilization: 0,
        inUseMemoryBytes: 0,
        allocatedMemoryBytes: 0
    )

    public init(
        isAvailable: Bool,
        modelName: String,
        deviceUtilization: Double,
        rendererUtilization: Double,
        tilerUtilization: Double,
        inUseMemoryBytes: UInt64,
        allocatedMemoryBytes: UInt64
    ) {
        self.isAvailable = isAvailable
        self.modelName = modelName
        self.deviceUtilization = deviceUtilization
        self.rendererUtilization = rendererUtilization
        self.tilerUtilization = tilerUtilization
        self.inUseMemoryBytes = inUseMemoryBytes
        self.allocatedMemoryBytes = allocatedMemoryBytes
    }
}

public enum MemoryPressureLevel: String, Sendable, Equatable {
    case normal = "Normal"
    case warning = "Advertencia"
    case critical = "Crítica"

    public var localizedName: String {
        switch self {
        case .normal: return L10n.tr("pressure.normal")
        case .warning: return L10n.tr("pressure.warning")
        case .critical: return L10n.tr("pressure.critical")
        }
    }
}

public struct MemoryMetrics: Sendable, Equatable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let appBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let freeBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let pressure: MemoryPressureLevel

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100, max(0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }

    public static let empty = MemoryMetrics(
        totalBytes: 0,
        usedBytes: 0,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        freeBytes: 0,
        swapUsedBytes: 0,
        swapTotalBytes: 0,
        pressure: .normal
    )

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        freeBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.freeBytes = freeBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressure = pressure
    }
}

public struct ProcessSample: Identifiable, Sendable, Equatable {
    public let id: Int32
    public let pid: Int32
    public let name: String
    public let path: String?
    public let bundlePath: String?
    public let groupName: String
    public let cpuPercent: Double
    public let memoryBytes: UInt64

    public init(
        pid: Int32,
        name: String,
        path: String?,
        cpuPercent: Double,
        memoryBytes: UInt64,
        bundlePath: String? = nil,
        groupName: String? = nil
    ) {
        self.id = pid
        self.pid = pid
        self.name = name
        self.path = path
        if let bundlePath {
            self.bundlePath = bundlePath
            self.groupName = groupName ?? ProcessGrouping.extractOuterAppBundle(from: bundlePath)?.appName ?? name
        } else if let extracted = ProcessGrouping.extractOuterAppBundle(from: path) {
            self.bundlePath = extracted.bundlePath
            self.groupName = groupName ?? extracted.appName
        } else {
            self.bundlePath = nil
            self.groupName = groupName ?? name
        }
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

public struct VolumeSnapshot: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let mountPath: String
    public let totalBytes: UInt64
    public let availableBytes: UInt64
    public let strictFreeBytes: UInt64
    public let purgeableBytes: UInt64
    public let usedBytes: UInt64
    public let isInternal: Bool
    public let isRemovable: Bool
    public let isRoot: Bool

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100, max(0, (Double(usedBytes) / Double(totalBytes)) * 100.0))
    }

    public init(
        name: String,
        mountPath: String,
        totalBytes: UInt64,
        availableBytes: UInt64,
        strictFreeBytes: UInt64,
        purgeableBytes: UInt64,
        usedBytes: UInt64,
        isInternal: Bool,
        isRemovable: Bool,
        isRoot: Bool
    ) {
        self.id = mountPath
        self.name = name
        self.mountPath = mountPath
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.strictFreeBytes = strictFreeBytes
        self.purgeableBytes = purgeableBytes
        self.usedBytes = usedBytes
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isRoot = isRoot
    }
}

public struct StorageMetrics: Sendable, Equatable {
    public let volumes: [VolumeSnapshot]
    public let readBytesPerSec: Double
    public let writeBytesPerSec: Double

    public var rootVolume: VolumeSnapshot? {
        volumes.first(where: { $0.isRoot }) ?? volumes.first
    }

    public static let empty = StorageMetrics(
        volumes: [],
        readBytesPerSec: 0,
        writeBytesPerSec: 0
    )

    public init(volumes: [VolumeSnapshot], readBytesPerSec: Double, writeBytesPerSec: Double) {
        self.volumes = volumes
        self.readBytesPerSec = readBytesPerSec
        self.writeBytesPerSec = writeBytesPerSec
    }
}

public enum ThermalPressureLevel: String, Sendable, Equatable {
    case nominal = "Nominal"
    case fair = "Moderado"
    case serious = "Serio"
    case critical = "Crítico"

    public var localizedName: String {
        switch self {
        case .nominal: return L10n.tr("thermal.nominal")
        case .fair: return L10n.tr("thermal.fair")
        case .serious: return L10n.tr("thermal.serious")
        case .critical: return L10n.tr("thermal.critical")
        }
    }

    public static func from(_ state: ProcessInfo.ThermalState) -> ThermalPressureLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }
}

public enum BatteryChargingState: String, Sendable, Equatable {
    case charging = "Cargando"
    case discharging = "En batería"
    case full = "Cargada"
    case onAdapterNotCharging = "Conectado (sin carga)"
    case desktop = "Corriente AC"

    public var localizedName: String {
        switch self {
        case .charging: return L10n.tr("battery.charging")
        case .discharging: return L10n.tr("battery.discharging")
        case .full: return L10n.tr("battery.charged")
        case .onAdapterNotCharging: return L10n.tr("battery.ac")
        case .desktop: return L10n.tr("battery.ac")
        }
    }
}

public struct FanSnapshot: Identifiable, Sendable, Equatable {
    public let id: Int
    public let name: String
    public let currentRPM: Double
    public let minRPM: Double
    public let maxRPM: Double

    public var usagePercent: Double {
        guard maxRPM > 0 else { return 0 }
        return min(100, max(0, (currentRPM / maxRPM) * 100.0))
    }

    public init(id: Int, name: String, currentRPM: Double, minRPM: Double, maxRPM: Double) {
        self.id = id
        self.name = name
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }
}

public struct TemperatureSensorReading: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let celsius: Double

    public init(id: String, name: String, celsius: Double) {
        self.id = id
        self.name = name
        self.celsius = celsius
    }
}

public struct PowerThermalMetrics: Sendable, Equatable {
    public let hasBattery: Bool
    public let chargePercent: Double
    public let chargingState: BatteryChargingState
    public let externalConnected: Bool
    public let isCharging: Bool
    public let isFullyCharged: Bool
    public let timeRemainingMinutes: Int?
    public let cycleCount: Int?
    public let designCycleCount: Int?
    public let healthPercent: Double?
    public let nominalCapacitymAh: Int?
    public let designCapacitymAh: Int?
    public let voltageVolts: Double?
    public let amperageAmps: Double?
    public let batteryPowerWatts: Double?
    public let systemPowerWatts: Double?
    public let adapterWatts: Int?
    public let adapterPowerInWatts: Double?
    public let adapterName: String?
    public let batteryTemperatureC: Double?
    public let thermalState: ThermalPressureLevel
    public let socTemperatureC: Double?
    public let socMaxTemperatureC: Double?
    public let fans: [FanSnapshot]
    public let sensors: [TemperatureSensorReading]

    public static let empty = PowerThermalMetrics(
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
        batteryTemperatureC: nil,
        thermalState: .nominal,
        socTemperatureC: nil,
        socMaxTemperatureC: nil,
        fans: [],
        sensors: []
    )

    public init(
        hasBattery: Bool,
        chargePercent: Double,
        chargingState: BatteryChargingState,
        externalConnected: Bool,
        isCharging: Bool,
        isFullyCharged: Bool,
        timeRemainingMinutes: Int?,
        cycleCount: Int?,
        designCycleCount: Int?,
        healthPercent: Double?,
        nominalCapacitymAh: Int?,
        designCapacitymAh: Int?,
        voltageVolts: Double?,
        amperageAmps: Double?,
        batteryPowerWatts: Double?,
        systemPowerWatts: Double?,
        adapterWatts: Int?,
        adapterPowerInWatts: Double?,
        adapterName: String?,
        batteryTemperatureC: Double?,
        thermalState: ThermalPressureLevel,
        socTemperatureC: Double?,
        socMaxTemperatureC: Double?,
        fans: [FanSnapshot],
        sensors: [TemperatureSensorReading]
    ) {
        self.hasBattery = hasBattery
        self.chargePercent = chargePercent
        self.chargingState = chargingState
        self.externalConnected = externalConnected
        self.isCharging = isCharging
        self.isFullyCharged = isFullyCharged
        self.timeRemainingMinutes = timeRemainingMinutes
        self.cycleCount = cycleCount
        self.designCycleCount = designCycleCount
        self.healthPercent = healthPercent
        self.nominalCapacitymAh = nominalCapacitymAh
        self.designCapacitymAh = designCapacitymAh
        self.voltageVolts = voltageVolts
        self.amperageAmps = amperageAmps
        self.batteryPowerWatts = batteryPowerWatts
        self.systemPowerWatts = systemPowerWatts
        self.adapterWatts = adapterWatts
        self.adapterPowerInWatts = adapterPowerInWatts
        self.adapterName = adapterName
        self.batteryTemperatureC = batteryTemperatureC
        self.thermalState = thermalState
        self.socTemperatureC = socTemperatureC
        self.socMaxTemperatureC = socMaxTemperatureC
        self.fans = fans
        self.sensors = sensors
    }
}

public struct SiliconEnergyMetrics: Sendable, Equatable {
    public let isAvailable: Bool
    public let cpuPowerWatts: Double
    public let gpuPowerWatts: Double
    public let anePowerWatts: Double
    public let mediaEnginePowerWatts: Double
    public let avePowerWatts: Double
    public let ispPowerWatts: Double
    public let dramPowerWatts: Double
    public let totalPackagePowerWatts: Double
    public let aneActivityPercent: Double

    public var isANEActive: Bool {
        anePowerWatts >= 0.05
    }

    public var isMediaEngineActive: Bool {
        mediaEnginePowerWatts >= 0.05
    }

    public static let empty = SiliconEnergyMetrics(
        isAvailable: false,
        cpuPowerWatts: 0,
        gpuPowerWatts: 0,
        anePowerWatts: 0,
        mediaEnginePowerWatts: 0,
        avePowerWatts: 0,
        ispPowerWatts: 0,
        dramPowerWatts: 0,
        totalPackagePowerWatts: 0,
        aneActivityPercent: 0
    )

    public init(
        isAvailable: Bool,
        cpuPowerWatts: Double,
        gpuPowerWatts: Double,
        anePowerWatts: Double,
        mediaEnginePowerWatts: Double,
        avePowerWatts: Double,
        ispPowerWatts: Double,
        dramPowerWatts: Double,
        totalPackagePowerWatts: Double,
        aneActivityPercent: Double
    ) {
        self.isAvailable = isAvailable
        self.cpuPowerWatts = cpuPowerWatts
        self.gpuPowerWatts = gpuPowerWatts
        self.anePowerWatts = anePowerWatts
        self.mediaEnginePowerWatts = mediaEnginePowerWatts
        self.avePowerWatts = avePowerWatts
        self.ispPowerWatts = ispPowerWatts
        self.dramPowerWatts = dramPowerWatts
        self.totalPackagePowerWatts = totalPackagePowerWatts
        self.aneActivityPercent = aneActivityPercent
    }
}
