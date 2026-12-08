import Foundation
import IOKit

public final class GPUMonitor: @unchecked Sendable {
    private nonisolated(unsafe) static let perfStatsKey = "PerformanceStatistics" as CFString
    private nonisolated(unsafe) static let modelKey = "model" as CFString
    private nonisolated(unsafe) static let ioClassKey = "IOClass" as CFString

    private let lock = NSLock()
    private var cachedModelNames: [UInt64: String] = [:]

    public init() {}

    public func sample() -> GPUMetrics {
        lock.lock()
        defer { lock.unlock() }

        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else {
            return .empty
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return .empty
        }
        defer { IOObjectRelease(iterator) }

        var bestMetrics: GPUMetrics?

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            // Solicitar únicamente PerformanceStatistics en vez de serializar todo el diccionario IOKit
            guard let perfRef = IORegistryEntryCreateCFProperty(service, Self.perfStatsKey, kCFAllocatorDefault, 0),
                  let perfStats = perfRef.takeRetainedValue() as? NSDictionary else {
                continue
            }

            let modelName = resolveModelName(for: service)

            let deviceUtil = doubleValue(perfStats["Device Utilization %"])
                ?? doubleValue(perfStats["GPU Activity(%)"])
                ?? 0
            let rendererUtil = doubleValue(perfStats["Renderer Utilization %"]) ?? 0
            let tilerUtil = doubleValue(perfStats["Tiler Utilization %"]) ?? 0

            let inUseMem = uint64Value(perfStats["In use system memory"])
                ?? uint64Value(perfStats["In use system memory(driver)"])
                ?? uint64Value(perfStats["vramUsedBytes"])
                ?? 0
            let allocMem = uint64Value(perfStats["Alloc system memory"])
                ?? uint64Value(perfStats["vramFreeBytes"])
                ?? 0

            let candidate = GPUMetrics(
                isAvailable: true,
                modelName: modelName,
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

        return bestMetrics ?? .empty
    }

    private func resolveModelName(for service: io_service_t) -> String {
        var entryID: UInt64 = 0
        if IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS,
           let cached = cachedModelNames[entryID] {
            return cached
        }

        let name: String
        if let ref = IORegistryEntryCreateCFProperty(service, Self.modelKey, kCFAllocatorDefault, 0),
           let str = ref.takeRetainedValue() as? String, !str.isEmpty {
            name = str
        } else if let ref = IORegistryEntryCreateCFProperty(service, Self.ioClassKey, kCFAllocatorDefault, 0),
                  let str = ref.takeRetainedValue() as? String, !str.isEmpty {
            name = str
        } else {
            name = "Apple GPU"
        }

        if entryID != 0 {
            cachedModelNames[entryID] = name
        }
        return name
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
