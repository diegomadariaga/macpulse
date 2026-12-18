import Foundation
import IOKit

public final class GPUMonitor: @unchecked Sendable {
    private nonisolated(unsafe) static let perfStatsKey = "PerformanceStatistics" as CFString
    private nonisolated(unsafe) static let modelKey = "model" as CFString
    private nonisolated(unsafe) static let ioClassKey = "IOClass" as CFString

    private struct CachedAccelerator {
        let service: io_service_t
        let modelName: String
    }

    private let lock = NSLock()
    private var cachedAccelerators: [CachedAccelerator] = []

    public init() {}

    deinit {
        releaseCachedAccelerators()
    }

    public func sample() -> GPUMetrics {
        lock.lock()
        defer { lock.unlock() }

        if cachedAccelerators.isEmpty {
            discoverAccelerators()
        }

        guard !cachedAccelerators.isEmpty else {
            return .empty
        }

        var (bestMetrics, hadFailure) = readCachedAccelerators()

        // Si algún handle quedó inválido (ej. cambio dinámico o eGPU desconectada), re-descubrir una vez
        if hadFailure || bestMetrics == nil {
            discoverAccelerators()
            if !cachedAccelerators.isEmpty {
                (bestMetrics, _) = readCachedAccelerators()
            }
        }

        return bestMetrics ?? .empty
    }

    private func discoverAccelerators() {
        releaseCachedAccelerators()

        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else {
            return
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            // Solo cachear aceleradores que expongan PerformanceStatistics para evitar re-descubrimientos constantes
            guard let perfRef = IORegistryEntryCreateCFProperty(service, Self.perfStatsKey, kCFAllocatorDefault, 0),
                perfRef.takeRetainedValue() is NSDictionary
            else {
                IOObjectRelease(service)
                continue
            }
            let modelName = resolveModelName(for: service)
            cachedAccelerators.append(CachedAccelerator(service: service, modelName: modelName))
        }
    }

    private func releaseCachedAccelerators() {
        for entry in cachedAccelerators {
            IOObjectRelease(entry.service)
        }
        cachedAccelerators.removeAll(keepingCapacity: true)
    }

    private func readCachedAccelerators() -> (metrics: GPUMetrics?, hadFailure: Bool) {
        var bestMetrics: GPUMetrics?
        var hadFailure = false

        for entry in cachedAccelerators {
            // Solicitar únicamente PerformanceStatistics en vez de serializar todo el diccionario IOKit
            guard let perfRef = IORegistryEntryCreateCFProperty(entry.service, Self.perfStatsKey, kCFAllocatorDefault, 0),
                let perfStats = perfRef.takeRetainedValue() as? NSDictionary
            else {
                hadFailure = true
                continue
            }

            let deviceUtil =
                doubleValue(perfStats["Device Utilization %"])
                ?? doubleValue(perfStats["GPU Activity(%)"])
                ?? 0
            let rendererUtil = doubleValue(perfStats["Renderer Utilization %"]) ?? 0
            let tilerUtil = doubleValue(perfStats["Tiler Utilization %"]) ?? 0

            let inUseMem =
                uint64Value(perfStats["In use system memory"])
                ?? uint64Value(perfStats["In use system memory (driver)"])
                ?? uint64Value(perfStats["In use system memory(driver)"])
                ?? uint64Value(perfStats["vramUsedBytes"])
                ?? 0
            let allocMem =
                uint64Value(perfStats["Alloc system memory"])
                ?? uint64Value(perfStats["vramFreeBytes"])
                ?? 0

            let candidate = GPUMetrics(
                isAvailable: true,
                modelName: entry.modelName,
                deviceUtilization: min(100, max(0, deviceUtil)),
                rendererUtilization: min(100, max(0, rendererUtil)),
                tilerUtilization: min(100, max(0, tilerUtil)),
                inUseMemoryBytes: inUseMem,
                allocatedMemoryBytes: allocMem
            )

            if let existing = bestMetrics {
                if candidate.deviceUtilization > existing.deviceUtilization || candidate.inUseMemoryBytes > existing.inUseMemoryBytes {
                    bestMetrics = candidate
                }
            } else {
                bestMetrics = candidate
            }
        }

        return (bestMetrics, hadFailure)
    }

    private func resolveModelName(for service: io_service_t) -> String {
        if let ref = IORegistryEntryCreateCFProperty(service, Self.modelKey, kCFAllocatorDefault, 0),
            let str = ref.takeRetainedValue() as? String, !str.isEmpty
        {
            return str
        }
        if let ref = IORegistryEntryCreateCFProperty(service, Self.ioClassKey, kCFAllocatorDefault, 0),
            let str = ref.takeRetainedValue() as? String, !str.isEmpty
        {
            return str
        }
        return "Apple GPU"
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        return nil
    }

    private func uint64Value(_ raw: Any?) -> UInt64? {
        if let n = raw as? NSNumber { return n.uint64Value }
        if let u = raw as? UInt64 { return u }
        if let i = raw as? Int, i >= 0 { return UInt64(i) }
        return nil
    }
}
