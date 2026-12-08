import Foundation
import IOKit

public final class GPUMonitor: @unchecked Sendable {
    public init() {}

    public func sample() -> GPUMetrics {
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

            var unmanagedProps: Unmanaged<CFMutableDictionary>?
            let propResult = IORegistryEntryCreateCFProperties(service, &unmanagedProps, kCFAllocatorDefault, 0)
            guard propResult == KERN_SUCCESS,
                  let dict = unmanagedProps?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            guard let perfStats = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }

            let modelName = (dict["model"] as? String)
                ?? (dict["IOClass"] as? String)
                ?? "Apple GPU"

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
