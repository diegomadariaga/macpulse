import Foundation
import IOKit

public final class StorageMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var previousReadBytes: UInt64?
    private var previousWriteBytes: UInt64?
    private var lastIOTime: CFAbsoluteTime?
    private var cachedVolumes: [VolumeSnapshot] = []
    private var lastVolumeRefreshTime: CFAbsoluteTime = 0

    public init() {}

    public func sample(forceVolumeRefresh: Bool = false) -> StorageMetrics {
        lock.lock()
        defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        if forceVolumeRefresh || cachedVolumes.isEmpty || (now - lastVolumeRefreshTime) >= 5.0 {
            cachedVolumes = Self.fetchMountedVolumes()
            lastVolumeRefreshTime = now
        }

        let (readRate, writeRate) = sampleDiskIO(now: now)

        return StorageMetrics(
            volumes: cachedVolumes,
            readBytesPerSec: readRate,
            writeBytesPerSec: writeRate
        )
    }

    public func sampleVolumesOnly() -> [VolumeSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        cachedVolumes = Self.fetchMountedVolumes()
        lastVolumeRefreshTime = CFAbsoluteTimeGetCurrent()
        return cachedVolumes
    }

    private func sampleDiskIO(now: CFAbsoluteTime) -> (read: Double, write: Double) {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else {
            return (0, 0)
        }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            var propsRef: Unmanaged<CFMutableDictionary>?
            let propRes = IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0)
            guard propRes == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any],
                  let stats = dict["Statistics"] as? [String: Any] else {
                continue
            }

            if let readNum = stats["Bytes (Read)"] as? NSNumber {
                totalRead &+= readNum.uint64Value
            }
            if let writeNum = stats["Bytes (Write)"] as? NSNumber {
                totalWrite &+= writeNum.uint64Value
            }
        }

        defer {
            previousReadBytes = totalRead
            previousWriteBytes = totalWrite
            lastIOTime = now
        }

        guard let prevRead = previousReadBytes,
              let prevWrite = previousWriteBytes,
              let prevTime = lastIOTime else {
            return (0, 0)
        }

        let elapsed = max(0.05, now - prevTime)
        let deltaRead = totalRead >= prevRead ? Double(totalRead - prevRead) : 0
        let deltaWrite = totalWrite >= prevWrite ? Double(totalWrite - prevWrite) : 0
        return (deltaRead / elapsed, deltaWrite / elapsed)
    }

    private static func fetchMountedVolumes() -> [VolumeSnapshot] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsLocalKey
        ]

        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        var results: [VolumeSnapshot] = []
        for url in urls {
            let path = url.path
            // Omitir volúmenes internos virtuales de macOS que duplican o no son discos reales
            if path.hasPrefix("/System/Volumes/") { continue }

            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let totalInt = values.volumeTotalCapacity,
                  totalInt > 0 else {
                continue
            }

            let totalBytes = UInt64(totalInt)
            let strictFree = UInt64(max(0, values.volumeAvailableCapacity ?? 0))
            let importantAvail: UInt64
            if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
                importantAvail = UInt64(important)
            } else {
                importantAvail = strictFree
            }

            let purgeable = importantAvail > strictFree ? (importantAvail - strictFree) : 0
            let usedBytes = totalBytes > importantAvail ? (totalBytes - importantAvail) : 0

            let isRoot = (path == "/")
            let isInternal = values.volumeIsInternal ?? isRoot
            let isRemovable = (values.volumeIsRemovable ?? false) || (values.volumeIsEjectable ?? false) || (!isInternal && !isRoot)
            let name = values.volumeName ?? (isRoot ? "Macintosh HD" : url.lastPathComponent)

            results.append(VolumeSnapshot(
                name: name,
                mountPath: path,
                totalBytes: totalBytes,
                availableBytes: importantAvail,
                strictFreeBytes: strictFree,
                purgeableBytes: purgeable,
                usedBytes: usedBytes,
                isInternal: isInternal,
                isRemovable: isRemovable,
                isRoot: isRoot
            ))
        }

        results.sort { lhs, rhs in
            if lhs.isRoot != rhs.isRoot { return lhs.isRoot }
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return results
    }
}
