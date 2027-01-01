import Foundation

public enum DiagnosticReportFormat: String, CaseIterable, Identifiable, Sendable {
    case markdown
    case json

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .json: return "JSON (.json)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .json: return "json"
        }
    }
}

public struct DiagnosticSystemInfo: Sendable, Codable, Equatable {
    public let hostName: String
    public let osVersion: String
    public let processorCount: Int
    public let physicalMemoryBytes: UInt64
    public let uptimeSeconds: TimeInterval

    public static func current() -> DiagnosticSystemInfo {
        let info = ProcessInfo.processInfo
        return DiagnosticSystemInfo(
            hostName: info.hostName,
            osVersion: info.operatingSystemVersionString,
            processorCount: info.processorCount,
            physicalMemoryBytes: info.physicalMemory,
            uptimeSeconds: info.systemUptime
        )
    }

    public init(
        hostName: String,
        osVersion: String,
        processorCount: Int,
        physicalMemoryBytes: UInt64,
        uptimeSeconds: TimeInterval
    ) {
        self.hostName = hostName
        self.osVersion = osVersion
        self.processorCount = processorCount
        self.physicalMemoryBytes = physicalMemoryBytes
        self.uptimeSeconds = uptimeSeconds
    }
}

public struct DiagnosticSnapshot: Sendable {
    public let generatedAt: Date
    public let appVersion: String
    public let system: DiagnosticSystemInfo
    public let network: NetworkMetrics
    public let networkSpeedUnit: NetworkSpeedUnit
    public let cpu: CPUMetrics
    public let gpu: GPUMetrics
    public let memory: MemoryMetrics
    public let storage: StorageMetrics
    public let powerThermal: PowerThermalMetrics
    public let siliconEnergy: SiliconEnergyMetrics
    public let topCPUProcesses: [ProcessSample]
    public let topMemoryProcesses: [ProcessSample]

    public init(
        generatedAt: Date = Date(),
        appVersion: String,
        system: DiagnosticSystemInfo = .current(),
        network: NetworkMetrics,
        networkSpeedUnit: NetworkSpeedUnit,
        cpu: CPUMetrics,
        gpu: GPUMetrics,
        memory: MemoryMetrics,
        storage: StorageMetrics,
        powerThermal: PowerThermalMetrics,
        siliconEnergy: SiliconEnergyMetrics,
        topCPUProcesses: [ProcessSample],
        topMemoryProcesses: [ProcessSample]
    ) {
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.system = system
        self.network = network
        self.networkSpeedUnit = networkSpeedUnit
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.storage = storage
        self.powerThermal = powerThermal
        self.siliconEnergy = siliconEnergy
        self.topCPUProcesses = topCPUProcesses
        self.topMemoryProcesses = topMemoryProcesses
    }
}

public enum DiagnosticReportExporter {
    public static func generate(format: DiagnosticReportFormat, snapshot: DiagnosticSnapshot) -> String {
        switch format {
        case .markdown:
            return generateMarkdown(snapshot)
        case .json:
            return generateJSON(snapshot)
        }
    }

    private static func isoTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func generateMarkdown(_ s: DiagnosticSnapshot) -> String {
        var lines: [String] = []
        lines.append("# Informe de Diagnóstico — MacPulse v\(s.appVersion)")
        lines.append("")
        lines.append("- **Fecha:** \(isoTimestamp(s.generatedAt))")
        lines.append("- **Equipo:** \(s.system.hostName)")
        lines.append("- **macOS:** \(s.system.osVersion)")
        lines.append("- **Núcleos lógicos:** \(s.system.processorCount) (\(s.cpu.performanceCoreCount)P / \(s.cpu.efficiencyCoreCount)E)")
        lines.append("- **RAM instalada:** \(Formatting.memoryBytes(s.system.physicalMemoryBytes))")
        lines.append("- **Tiempo encendido:** \(Formatting.duration(minutes: Int(s.system.uptimeSeconds / 60)))")
        lines.append("")

        lines.append("## CPU y GPU")
        lines.append(
            "- **CPU:** \(Formatting.percent(s.cpu.totalUsage, decimals: 1)) (Usuario \(Formatting.percent(s.cpu.userUsage, decimals: 1)), Sistema \(Formatting.percent(s.cpu.systemUsage, decimals: 1)), Inactivo \(Formatting.percent(s.cpu.idleUsage, decimals: 1)))"
        )
        lines.append(
            "- **GPU (\(s.gpu.modelName)):** \(Formatting.percent(s.gpu.deviceUtilization, decimals: 1)) (Renderer \(Formatting.percent(s.gpu.rendererUtilization, decimals: 1)), Tiler \(Formatting.percent(s.gpu.tilerUtilization, decimals: 1)))"
        )
        if s.gpu.inUseMemoryBytes > 0 {
            lines.append("- **VRAM en uso:** \(Formatting.memoryBytes(s.gpu.inUseMemoryBytes))")
        }
        lines.append("")

        lines.append("## Memoria RAM")
        lines.append(
            "- **Uso:** \(Formatting.memoryBytes(s.memory.usedBytes)) / \(Formatting.memoryBytes(s.memory.totalBytes)) (\(Formatting.percent(s.memory.usagePercent, decimals: 1)))"
        )
        lines.append("- **Presión de memoria:** \(s.memory.pressure.rawValue)")
        lines.append(
            "- **Desglose:** Apps \(Formatting.memoryBytes(s.memory.appBytes)) · Wired \(Formatting.memoryBytes(s.memory.wiredBytes)) · Comprimida \(Formatting.memoryBytes(s.memory.compressedBytes)) · Disponible \(Formatting.memoryBytes(s.memory.freeBytes))"
        )
        lines.append("- **Swap usado:** \(Formatting.memoryBytes(s.memory.swapUsedBytes))")
        lines.append("")

        lines.append("## Energía y Térmico")
        let effectiveWatts = s.powerThermal.systemPowerWatts ?? (s.siliconEnergy.isAvailable ? s.siliconEnergy.totalPackagePowerWatts : nil)
        lines.append("- **Estado térmico:** \(s.powerThermal.thermalState.rawValue)")
        if let watts = effectiveWatts {
            lines.append("- **Consumo del sistema:** \(Formatting.watts(watts))")
        }
        if let socTemp = s.powerThermal.socTemperatureC {
            lines.append("- **Temperatura SoC:** \(Formatting.temperature(socTemp))")
        }
        if s.powerThermal.hasBattery {
            let health = s.powerThermal.healthPercent.map { Formatting.percent($0, decimals: 1) } ?? "—"
            let cycles = s.powerThermal.cycleCount.map(String.init) ?? "—"
            lines.append(
                "- **Batería:** \(Formatting.percent(s.powerThermal.chargePercent, decimals: 0)) (\(s.powerThermal.chargingState.rawValue)) · Salud \(health) · Ciclos \(cycles)"
            )
        }
        if s.siliconEnergy.isAvailable {
            lines.append(
                "- **Apple Silicon (IOReport):** CPU \(Formatting.watts(s.siliconEnergy.cpuPowerWatts, decimals: 2)) · GPU \(Formatting.watts(s.siliconEnergy.gpuPowerWatts, decimals: 2)) · ANE \(Formatting.watts(s.siliconEnergy.anePowerWatts, decimals: 2)) · Media \(Formatting.watts(s.siliconEnergy.mediaEnginePowerWatts, decimals: 2))"
            )
        }
        lines.append("")

        lines.append("## Red")
        lines.append("- **Interfaz principal:** \(s.network.primaryInterfaceDisplayName) (\(s.network.primaryInterfaceName))")
        lines.append("- **IP local:** \(s.network.localIPAddress ?? "Sin IP")")
        lines.append(
            "- **Velocidad actual:** ↓ \(Formatting.speed(s.network.downloadBytesPerSec, unit: s.networkSpeedUnit)) · ↑ \(Formatting.speed(s.network.uploadBytesPerSec, unit: s.networkSpeedUnit))"
        )
        lines.append(
            "- **Acumulado sesión:** ↓ \(Formatting.bytes(s.network.sessionDownloadBytes)) · ↑ \(Formatting.bytes(s.network.sessionUploadBytes))"
        )
        lines.append("")

        lines.append("## Almacenamiento")
        lines.append(
            "- **I/O en vivo:** Lectura \(Formatting.speed(s.storage.readBytesPerSec)) · Escritura \(Formatting.speed(s.storage.writeBytesPerSec))"
        )
        if !s.storage.volumes.isEmpty {
            lines.append("")
            lines.append("| Volumen | Punto de montaje | Usado | Disponible | Total | Uso |")
            lines.append("| :--- | :--- | ---: | ---: | ---: | ---: |")
            for vol in s.storage.volumes {
                lines.append(
                    "| \(vol.name) | `\(vol.mountPath)` | \(Formatting.diskBytes(vol.usedBytes)) | \(Formatting.diskBytes(vol.availableBytes)) | \(Formatting.diskBytes(vol.totalBytes)) | \(Formatting.percent(vol.usagePercent, decimals: 1)) |"
                )
            }
        }
        lines.append("")

        if !s.topCPUProcesses.isEmpty {
            lines.append("## Top Procesos (CPU)")
            lines.append("| Proceso | PID | CPU | RAM |")
            lines.append("| :--- | ---: | ---: | ---: |")
            for proc in s.topCPUProcesses.prefix(8) {
                lines.append(
                    "| \(proc.name) | \(proc.pid) | \(String(format: "%.1f%%", proc.cpuPercent)) | \(Formatting.memoryBytes(proc.memoryBytes)) |"
                )
            }
            lines.append("")
        }

        if !s.topMemoryProcesses.isEmpty {
            lines.append("## Top Procesos (RAM)")
            lines.append("| Proceso | PID | RAM | CPU |")
            lines.append("| :--- | ---: | ---: | ---: |")
            for proc in s.topMemoryProcesses.prefix(8) {
                lines.append(
                    "| \(proc.name) | \(proc.pid) | \(Formatting.memoryBytes(proc.memoryBytes)) | \(String(format: "%.1f%%", proc.cpuPercent)) |"
                )
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private struct JSONPayload: Codable {
        struct CPUReport: Codable {
            let totalPercent: Double
            let userPercent: Double
            let systemPercent: Double
            let idlePercent: Double
            let performanceCores: Int
            let efficiencyCores: Int
        }
        struct GPUReport: Codable {
            let modelName: String
            let deviceUtilizationPercent: Double
            let rendererUtilizationPercent: Double
            let tilerUtilizationPercent: Double
            let inUseMemoryBytes: UInt64
        }
        struct MemoryReport: Codable {
            let totalBytes: UInt64
            let usedBytes: UInt64
            let usagePercent: Double
            let appBytes: UInt64
            let wiredBytes: UInt64
            let compressedBytes: UInt64
            let freeBytes: UInt64
            let swapUsedBytes: UInt64
            let pressure: String
        }
        struct NetworkReport: Codable {
            let primaryInterface: String
            let primaryInterfaceDisplayName: String
            let localIPAddress: String?
            let downloadBytesPerSec: Double
            let uploadBytesPerSec: Double
            let sessionDownloadBytes: UInt64
            let sessionUploadBytes: UInt64
        }
        struct VolumeReport: Codable {
            let name: String
            let mountPath: String
            let totalBytes: UInt64
            let usedBytes: UInt64
            let availableBytes: UInt64
            let usagePercent: Double
            let isRoot: Bool
        }
        struct StorageReport: Codable {
            let readBytesPerSec: Double
            let writeBytesPerSec: Double
            let volumes: [VolumeReport]
        }
        struct PowerReport: Codable {
            let thermalState: String
            let systemPowerWatts: Double?
            let socTemperatureC: Double?
            let hasBattery: Bool
            let chargePercent: Double
            let chargingState: String
            let healthPercent: Double?
            let cycleCount: Int?
        }
        struct ProcessReport: Codable {
            let pid: Int32
            let name: String
            let cpuPercent: Double
            let memoryBytes: UInt64
        }

        let generatedAt: String
        let appVersion: String
        let system: DiagnosticSystemInfo
        let cpu: CPUReport
        let gpu: GPUReport
        let memory: MemoryReport
        let network: NetworkReport
        let storage: StorageReport
        let power: PowerReport
        let topCPUProcesses: [ProcessReport]
        let topMemoryProcesses: [ProcessReport]
    }

    private static func generateJSON(_ s: DiagnosticSnapshot) -> String {
        let effectiveWatts = s.powerThermal.systemPowerWatts ?? (s.siliconEnergy.isAvailable ? s.siliconEnergy.totalPackagePowerWatts : nil)
        let payload = JSONPayload(
            generatedAt: isoTimestamp(s.generatedAt),
            appVersion: s.appVersion,
            system: s.system,
            cpu: .init(
                totalPercent: s.cpu.totalUsage,
                userPercent: s.cpu.userUsage,
                systemPercent: s.cpu.systemUsage,
                idlePercent: s.cpu.idleUsage,
                performanceCores: s.cpu.performanceCoreCount,
                efficiencyCores: s.cpu.efficiencyCoreCount
            ),
            gpu: .init(
                modelName: s.gpu.modelName,
                deviceUtilizationPercent: s.gpu.deviceUtilization,
                rendererUtilizationPercent: s.gpu.rendererUtilization,
                tilerUtilizationPercent: s.gpu.tilerUtilization,
                inUseMemoryBytes: s.gpu.inUseMemoryBytes
            ),
            memory: .init(
                totalBytes: s.memory.totalBytes,
                usedBytes: s.memory.usedBytes,
                usagePercent: s.memory.usagePercent,
                appBytes: s.memory.appBytes,
                wiredBytes: s.memory.wiredBytes,
                compressedBytes: s.memory.compressedBytes,
                freeBytes: s.memory.freeBytes,
                swapUsedBytes: s.memory.swapUsedBytes,
                pressure: s.memory.pressure.rawValue
            ),
            network: .init(
                primaryInterface: s.network.primaryInterfaceName,
                primaryInterfaceDisplayName: s.network.primaryInterfaceDisplayName,
                localIPAddress: s.network.localIPAddress,
                downloadBytesPerSec: s.network.downloadBytesPerSec,
                uploadBytesPerSec: s.network.uploadBytesPerSec,
                sessionDownloadBytes: s.network.sessionDownloadBytes,
                sessionUploadBytes: s.network.sessionUploadBytes
            ),
            storage: .init(
                readBytesPerSec: s.storage.readBytesPerSec,
                writeBytesPerSec: s.storage.writeBytesPerSec,
                volumes: s.storage.volumes.map {
                    .init(
                        name: $0.name,
                        mountPath: $0.mountPath,
                        totalBytes: $0.totalBytes,
                        usedBytes: $0.usedBytes,
                        availableBytes: $0.availableBytes,
                        usagePercent: $0.usagePercent,
                        isRoot: $0.isRoot
                    )
                }
            ),
            power: .init(
                thermalState: s.powerThermal.thermalState.rawValue,
                systemPowerWatts: effectiveWatts,
                socTemperatureC: s.powerThermal.socTemperatureC,
                hasBattery: s.powerThermal.hasBattery,
                chargePercent: s.powerThermal.chargePercent,
                chargingState: s.powerThermal.chargingState.rawValue,
                healthPercent: s.powerThermal.healthPercent,
                cycleCount: s.powerThermal.cycleCount
            ),
            topCPUProcesses: s.topCPUProcesses.prefix(8).map {
                .init(pid: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent, memoryBytes: $0.memoryBytes)
            },
            topMemoryProcesses: s.topMemoryProcesses.prefix(8).map {
                .init(pid: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent, memoryBytes: $0.memoryBytes)
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload),
            let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }
}
