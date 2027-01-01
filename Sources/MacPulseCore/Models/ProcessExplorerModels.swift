import Foundation
import Darwin

public enum ProcessSortMetric: Sendable, Equatable {
    case cpu
    case memory
}

public struct ProcessGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let bundlePath: String?
    public let representativePath: String?
    public let representativePID: Int32
    public let totalCPUPercent: Double
    public let totalMemoryBytes: UInt64
    public let processes: [ProcessSample]

    public var processCount: Int {
        processes.count
    }

    public init(
        id: String,
        displayName: String,
        bundlePath: String?,
        representativePath: String?,
        representativePID: Int32,
        totalCPUPercent: Double,
        totalMemoryBytes: UInt64,
        processes: [ProcessSample]
    ) {
        self.id = id
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.representativePath = representativePath
        self.representativePID = representativePID
        self.totalCPUPercent = totalCPUPercent
        self.totalMemoryBytes = totalMemoryBytes
        self.processes = processes
    }
}

public enum ProcessGrouping {
    /// Extrae el paquete `.app` más externo de una ruta de ejecutable, permitiendo consolidar
    /// helpers anidados (ej. `Google Chrome.app/.../Google Chrome Helper (Renderer).app/...`).
    public static func extractOuterAppBundle(from path: String?) -> (bundlePath: String, appName: String)? {
        guard let path, !path.isEmpty else { return nil }
        let components = (path as NSString).pathComponents
        var built = ""
        for comp in components {
            if comp == "/" {
                built = "/"
                continue
            }
            built = built == "/" ? "/\(comp)" : (built.isEmpty ? comp : "\(built)/\(comp)")
            if comp.lowercased().hasSuffix(".app"), comp.count > 4 {
                let appName = String(comp.dropLast(4))
                return (bundlePath: built, appName: appName)
            }
        }
        return nil
    }

    public static func filter(_ processes: [ProcessSample], query: String) -> [ProcessSample] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return processes }
        let needle = trimmed.lowercased()
        return processes.filter { proc in
            if proc.name.lowercased().contains(needle) { return true }
            if proc.groupName.lowercased().contains(needle) { return true }
            if String(proc.pid).contains(needle) { return true }
            if let path = proc.path, path.lowercased().contains(needle) { return true }
            return false
        }
    }

    public static func group(_ processes: [ProcessSample], sortBy metric: ProcessSortMetric) -> [ProcessGroup] {
        var buckets: [String: [ProcessSample]] = [:]
        for proc in processes {
            let key: String
            if let bundlePath = proc.bundlePath, !bundlePath.isEmpty {
                key = "app:\(bundlePath)"
            } else {
                key = "proc:\(proc.groupName.lowercased())"
            }
            buckets[key, default: []].append(proc)
        }

        var groups: [ProcessGroup] = []
        groups.reserveCapacity(buckets.count)

        for (key, members) in buckets {
            let sortedMembers = members.sorted { lhs, rhs in
                switch metric {
                case .cpu:
                    if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                    if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                    return lhs.pid < rhs.pid
                case .memory:
                    if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                    if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                    return lhs.pid < rhs.pid
                }
            }

            guard let lead = sortedMembers.first else { continue }
            let totalCPU = sortedMembers.reduce(0.0) { $0 + $1.cpuPercent }
            let totalMem = sortedMembers.reduce(UInt64(0)) { $0 &+ $1.memoryBytes }
            let bundlePath = lead.bundlePath
            let displayName = lead.groupName

            groups.append(
                ProcessGroup(
                    id: key,
                    displayName: displayName,
                    bundlePath: bundlePath,
                    representativePath: bundlePath ?? lead.path,
                    representativePID: lead.pid,
                    totalCPUPercent: totalCPU,
                    totalMemoryBytes: totalMem,
                    processes: sortedMembers
                ))
        }

        groups.sort { lhs, rhs in
            switch metric {
            case .cpu:
                if lhs.totalCPUPercent != rhs.totalCPUPercent { return lhs.totalCPUPercent > rhs.totalCPUPercent }
                if lhs.totalMemoryBytes != rhs.totalMemoryBytes { return lhs.totalMemoryBytes > rhs.totalMemoryBytes }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            case .memory:
                if lhs.totalMemoryBytes != rhs.totalMemoryBytes { return lhs.totalMemoryBytes > rhs.totalMemoryBytes }
                if lhs.totalCPUPercent != rhs.totalCPUPercent { return lhs.totalCPUPercent > rhs.totalCPUPercent }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        }

        return groups
    }
}

public enum ProcessTerminationSignal: Sendable, Equatable {
    case terminate
    case forceKill

    public var posixSignal: Int32 {
        switch self {
        case .terminate: return SIGTERM
        case .forceKill: return SIGKILL
        }
    }

    public var displayName: String {
        switch self {
        case .terminate: return "Terminar (SIGTERM)"
        case .forceKill: return "Forzar salida (SIGKILL)"
        }
    }
}

public enum ProcessActionError: LocalizedError, Sendable, Equatable {
    case protectedProcess
    case permissionDenied
    case processNotFound
    case failed(Int32)

    public var errorDescription: String? {
        switch self {
        case .protectedProcess:
            return "No está permitido finalizar este proceso del sistema o a MacPulse."
        case .permissionDenied:
            return "macOS denegó el permiso para finalizar este proceso."
        case .processNotFound:
            return "El proceso ya no está en ejecución."
        case .failed(let code):
            return "No se pudo enviar la señal al proceso (error \(code))."
        }
    }
}

public enum ProcessActions {
    public static func sendSignal(_ signal: ProcessTerminationSignal, to pid: Int32) -> Result<Void, ProcessActionError> {
        guard pid > 1, pid != ProcessInfo.processInfo.processIdentifier else {
            return .failure(.protectedProcess)
        }
        if kill(pid, signal.posixSignal) == 0 {
            return .success(())
        }
        let err = errno
        switch err {
        case EPERM:
            return .failure(.permissionDenied)
        case ESRCH:
            return .failure(.processNotFound)
        default:
            return .failure(.failed(err))
        }
    }
}
