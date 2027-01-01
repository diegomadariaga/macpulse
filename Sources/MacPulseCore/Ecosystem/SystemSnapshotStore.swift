import Foundation

public enum SystemHealthLevel: String, Codable, Sendable, Equatable {
    case optimal
    case moderate
    case critical

    public var localizedName: String {
        switch self {
        case .optimal: return L10n.tr("ecosystem.health.optimal")
        case .moderate: return L10n.tr("ecosystem.health.moderate")
        case .critical: return L10n.tr("ecosystem.health.critical")
        }
    }
}

public struct SystemWidgetSnapshot: Codable, Equatable, Sendable {
    public let updatedAt: Date
    public let cpuUsagePercent: Double
    public let gpuUsagePercent: Double
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let memoryUsagePercent: Double
    public let memoryPressureRaw: String
    public let diskName: String
    public let diskAvailableBytes: UInt64
    public let diskTotalBytes: UInt64
    public let diskUsagePercent: Double
    public let hasBattery: Bool
    public let batteryPercent: Double
    public let isCharging: Bool
    public let systemPowerWatts: Double?
    public let thermalStateRaw: String
    public let networkDownloadBytesPerSec: Double
    public let networkUploadBytesPerSec: Double
    public let primaryInterfaceDisplayName: String
    public let localIPAddress: String?
    public let healthLevel: SystemHealthLevel

    public init(
        updatedAt: Date = Date(),
        cpuUsagePercent: Double,
        gpuUsagePercent: Double,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        memoryUsagePercent: Double,
        memoryPressureRaw: String,
        diskName: String,
        diskAvailableBytes: UInt64,
        diskTotalBytes: UInt64,
        diskUsagePercent: Double,
        hasBattery: Bool,
        batteryPercent: Double,
        isCharging: Bool,
        systemPowerWatts: Double?,
        thermalStateRaw: String,
        networkDownloadBytesPerSec: Double,
        networkUploadBytesPerSec: Double,
        primaryInterfaceDisplayName: String,
        localIPAddress: String?,
        healthLevel: SystemHealthLevel
    ) {
        self.updatedAt = updatedAt
        self.cpuUsagePercent = cpuUsagePercent
        self.gpuUsagePercent = gpuUsagePercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryUsagePercent = memoryUsagePercent
        self.memoryPressureRaw = memoryPressureRaw
        self.diskName = diskName
        self.diskAvailableBytes = diskAvailableBytes
        self.diskTotalBytes = diskTotalBytes
        self.diskUsagePercent = diskUsagePercent
        self.hasBattery = hasBattery
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.systemPowerWatts = systemPowerWatts
        self.thermalStateRaw = thermalStateRaw
        self.networkDownloadBytesPerSec = networkDownloadBytesPerSec
        self.networkUploadBytesPerSec = networkUploadBytesPerSec
        self.primaryInterfaceDisplayName = primaryInterfaceDisplayName
        self.localIPAddress = localIPAddress
        self.healthLevel = healthLevel
    }

    public static func from(
        cpu: CPUMetrics,
        gpu: GPUMetrics,
        memory: MemoryMetrics,
        storage: StorageMetrics,
        powerThermal: PowerThermalMetrics,
        siliconEnergy: SiliconEnergyMetrics = .empty,
        network: NetworkMetrics,
        now: Date = Date()
    ) -> SystemWidgetSnapshot {
        let root = storage.rootVolume
        let watts = powerThermal.systemPowerWatts ?? (siliconEnergy.isAvailable ? siliconEnergy.totalPackagePowerWatts : nil)
        let health = computeHealth(
            cpuUsage: cpu.totalUsage,
            memoryPressure: memory.pressure,
            diskUsagePercent: root?.usagePercent ?? 0,
            diskAvailableBytes: root?.availableBytes ?? UInt64.max,
            thermalState: powerThermal.thermalState,
            hasBattery: powerThermal.hasBattery,
            batteryPercent: powerThermal.chargePercent,
            isCharging: powerThermal.isCharging
        )

        return SystemWidgetSnapshot(
            updatedAt: now,
            cpuUsagePercent: cpu.totalUsage,
            gpuUsagePercent: gpu.deviceUtilization,
            memoryUsedBytes: memory.usedBytes,
            memoryTotalBytes: memory.totalBytes,
            memoryUsagePercent: memory.usagePercent,
            memoryPressureRaw: memory.pressure.rawValue,
            diskName: root?.name ?? "Macintosh HD",
            diskAvailableBytes: root?.availableBytes ?? 0,
            diskTotalBytes: root?.totalBytes ?? 0,
            diskUsagePercent: root?.usagePercent ?? 0,
            hasBattery: powerThermal.hasBattery,
            batteryPercent: powerThermal.chargePercent,
            isCharging: powerThermal.isCharging,
            systemPowerWatts: watts,
            thermalStateRaw: powerThermal.thermalState.rawValue,
            networkDownloadBytesPerSec: network.downloadBytesPerSec,
            networkUploadBytesPerSec: network.uploadBytesPerSec,
            primaryInterfaceDisplayName: network.primaryInterfaceDisplayName,
            localIPAddress: network.localIPAddress,
            healthLevel: health
        )
    }

    public static func computeHealth(
        cpuUsage: Double,
        memoryPressure: MemoryPressureLevel,
        diskUsagePercent: Double,
        diskAvailableBytes: UInt64,
        thermalState: ThermalPressureLevel,
        hasBattery: Bool,
        batteryPercent: Double,
        isCharging: Bool
    ) -> SystemHealthLevel {
        let freeGB = Double(diskAvailableBytes) / 1_000_000_000.0
        if memoryPressure == .critical
            || thermalState == .critical
            || diskUsagePercent >= 95
            || (diskAvailableBytes > 0 && freeGB < 5)
            || (hasBattery && !isCharging && batteryPercent <= 10)
        {
            return .critical
        }
        if memoryPressure == .warning
            || thermalState == .serious
            || cpuUsage >= 85
            || diskUsagePercent >= 88
            || (diskAvailableBytes > 0 && freeGB < 15)
            || (hasBattery && !isCharging && batteryPercent <= 20)
        {
            return .moderate
        }
        return .optimal
    }

    /// Performs a fast, one-shot live reading of core monitors (used by AppIntents & WidgetKit fallback).
    public static func collectLiveSnapshot() -> SystemWidgetSnapshot {
        let cpuMonitor = CPUMonitor()
        let gpuMonitor = GPUMonitor()
        let memoryMonitor = MemoryMonitor()
        let storageMonitor = StorageMonitor()
        let powerMonitor = PowerThermalMonitor()
        let networkMonitor = NetworkMonitor()

        let cpu = cpuMonitor.sample(includePerCore: false)
        let gpu = gpuMonitor.sample()
        let memory = memoryMonitor.sample(includeExtendedDetails: false)
        let storage = storageMonitor.sample(forceVolumeRefresh: true, includeDiskIO: false, includePurgeable: false)
        let power = powerMonitor.sample(includeThermalDetails: false)
        let network = networkMonitor.sample(includeDetails: false)

        return .from(
            cpu: cpu,
            gpu: gpu,
            memory: memory,
            storage: storage,
            powerThermal: power,
            network: network
        )
    }

    public func formattedStatusSummary(unit: NetworkSpeedUnit = .bytes) -> String {
        let ram =
            "\(Formatting.memoryBytes(memoryUsedBytes)) / \(Formatting.memoryBytes(memoryTotalBytes)) (\(Formatting.percent(memoryUsagePercent)))"
        let disk = "\(Formatting.diskBytes(diskAvailableBytes)) \(L10n.tr("widget.free")) (\(Formatting.percent(diskUsagePercent)))"
        let powerPart: String
        if hasBattery {
            let state = isCharging ? L10n.tr("battery.charging") : L10n.tr("battery.discharging")
            powerPart = "\(Formatting.percent(batteryPercent)) (\(state))"
        } else {
            powerPart = L10n.tr("battery.ac")
        }
        let down = Formatting.compactSpeed(networkDownloadBytesPerSec, unit: unit)
        let up = Formatting.compactSpeed(networkUploadBytesPerSec, unit: unit)
        return """
            MacPulse — \(L10n.tr("widget.health")): \(healthLevel.localizedName)
            • CPU: \(Formatting.percent(cpuUsagePercent)) · GPU: \(Formatting.percent(gpuUsagePercent))
            • RAM: \(ram)
            • \(diskName): \(disk)
            • \(L10n.tr("metric.battery")): \(powerPart)
            • \(L10n.tr("tab.network")): ↓\(down) ↑\(up) (\(primaryInterfaceDisplayName))
            """
    }

    public func formattedNetworkSummary(unit: NetworkSpeedUnit = .bytes) -> String {
        let ip = localIPAddress ?? L10n.tr("popover.no_local_ip")
        let down = Formatting.speed(networkDownloadBytesPerSec, unit: unit)
        let up = Formatting.speed(networkUploadBytesPerSec, unit: unit)
        return "\(primaryInterfaceDisplayName) · IP: \(ip) · ↓ \(down) · ↑ \(up)"
    }
}

public final class SystemSnapshotStore: @unchecked Sendable {
    public static let appGroupIdentifier = "group.com.diegomadariaga.macpulse"
    private let fileURL: URL
    private let lock = NSLock()

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.fileURL = storageURL
        } else {
            self.fileURL = Self.defaultStorageURL()
        }
    }

    public static func defaultStorageURL() -> URL {
        if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            return groupURL.appendingPathComponent("widget-snapshot.json")
        }
        let appSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return
            appSupport
            .appendingPathComponent("MacPulse", isDirectory: true)
            .appendingPathComponent("widget-snapshot.json")
    }

    public func save(_ snapshot: SystemWidgetSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    public func load() -> SystemWidgetSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SystemWidgetSnapshot.self, from: data)
    }
}
