import Foundation
import Darwin
import IOKit

public final class StorageMonitor: @unchecked Sendable {
    private nonisolated(unsafe) static let statsKey = "Statistics" as CFString
    private static let fullVolumeKeys: [URLResourceKey] = [
        .volumeNameKey,
        .volumeTotalCapacityKey,
        .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
        .volumeIsInternalKey,
        .volumeIsRemovableKey,
        .volumeIsEjectableKey,
        .volumeIsLocalKey
    ]
    private static let fullVolumeKeySet = Set(fullVolumeKeys)

    private static let rootMetaKeys: [URLResourceKey] = [
        .volumeNameKey,
        .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey
    ]
    private static let rootMetaKeySet = Set(rootMetaKeys)
    private static let lightweightPurgeableTTL: CFAbsoluteTime = 300.0

    private let lock = NSLock()
    private var previousReadBytes: UInt64?
    private var previousWriteBytes: UInt64?
    private var lastIOTime: CFAbsoluteTime?
    private var cachedVolumes: [VolumeSnapshot] = []
    private var lastVolumeRefreshTime: CFAbsoluteTime = 0
    private var cachedHasPurgeableData: Bool = false
    private var cachedRootName: String?
    private var cachedRootPurgeableBytes: UInt64 = 0
    private var lastPurgeableRefreshTime: CFAbsoluteTime = 0
    private var cachedBlockDrivers: [io_service_t] = []
    private var blockDriversNeedRefresh: Bool = true

    public init() {}

    deinit {
        releaseCachedBlockDrivers()
    }

    public func invalidateBlockDriverCache() {
        lock.lock()
        releaseCachedBlockDrivers()
        blockDriversNeedRefresh = true
        lock.unlock()
    }

    public func sample(
        forceVolumeRefresh: Bool = false,
        includeDiskIO: Bool = true,
        includePurgeable: Bool = true
    ) -> StorageMetrics {
        lock.lock()
        defer { lock.unlock() }

        if forceVolumeRefresh {
            releaseCachedBlockDrivers()
            blockDriversNeedRefresh = true
        }

        let now = CFAbsoluteTimeGetCurrent()
        let ttl: CFAbsoluteTime = includePurgeable ? 30.0 : 60.0
        let needsPurgeableUpgrade = includePurgeable && !cachedHasPurgeableData

        if forceVolumeRefresh || cachedVolumes.isEmpty || needsPurgeableUpgrade || (now - lastVolumeRefreshTime) >= ttl {
            if includePurgeable {
                cachedVolumes = Self.fetchMountedVolumes()
                cachedHasPurgeableData = true
                if let root = cachedVolumes.first(where: { $0.isRoot }) {
                    cachedRootName = root.name
                    cachedRootPurgeableBytes = root.purgeableBytes
                    lastPurgeableRefreshTime = now
                }
            } else {
                if cachedRootName == nil || (now - lastPurgeableRefreshTime) >= Self.lightweightPurgeableTTL {
                    if let meta = Self.fetchRootPurgeableAndName() {
                        cachedRootName = meta.name ?? cachedRootName
                        cachedRootPurgeableBytes = meta.purgeableBytes
                        lastPurgeableRefreshTime = now
                    }
                }
                if let rootSnap = Self.fetchRootVolumeLightweight(
                    name: cachedRootName ?? "Macintosh HD",
                    cachedPurgeableBytes: cachedRootPurgeableBytes
                ) {
                    cachedVolumes = [rootSnap]
                    cachedHasPurgeableData = false
                }
            }
            lastVolumeRefreshTime = now
        }

        let (readRate, writeRate) = includeDiskIO ? sampleDiskIO(now: now) : (0, 0)

        return StorageMetrics(
            volumes: cachedVolumes,
            readBytesPerSec: readRate,
            writeBytesPerSec: writeRate
        )
    }

    public func sampleVolumesOnly() -> [VolumeSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        cachedVolumes = Self.fetchMountedVolumes()
        cachedHasPurgeableData = true
        lastVolumeRefreshTime = now
        if let root = cachedVolumes.first(where: { $0.isRoot }) {
            cachedRootName = root.name
            cachedRootPurgeableBytes = root.purgeableBytes
            lastPurgeableRefreshTime = now
        }
        return cachedVolumes
    }

    private func sampleDiskIO(now: CFAbsoluteTime) -> (read: Double, write: Double) {
        if blockDriversNeedRefresh || cachedBlockDrivers.isEmpty {
            discoverBlockDrivers()
        }

        var (totalRead, totalWrite, hadFailure) = readCachedBlockDrivers()
        if hadFailure {
            discoverBlockDrivers()
            if !cachedBlockDrivers.isEmpty {
                (totalRead, totalWrite, _) = readCachedBlockDrivers()
            }
        }

        defer {
            previousReadBytes = totalRead
            previousWriteBytes = totalWrite
            lastIOTime = now
        }

        guard let prevRead = previousReadBytes,
            let prevWrite = previousWriteBytes,
            let prevTime = lastIOTime
        else {
            return (0, 0)
        }

        let elapsed = max(0.05, now - prevTime)
        let deltaRead = totalRead >= prevRead ? Double(totalRead - prevRead) : 0
        let deltaWrite = totalWrite >= prevWrite ? Double(totalWrite - prevWrite) : 0
        return (deltaRead / elapsed, deltaWrite / elapsed)
    }

    private func discoverBlockDrivers() {
        releaseCachedBlockDrivers()
        blockDriversNeedRefresh = false

        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else {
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
            // Solo cachear drivers con Statistics disponible (evita re-descubrimiento en cada tick por lectores vacíos)
            guard let statsRef = IORegistryEntryCreateCFProperty(service, Self.statsKey, kCFAllocatorDefault, 0),
                statsRef.takeRetainedValue() is NSDictionary
            else {
                IOObjectRelease(service)
                continue
            }
            cachedBlockDrivers.append(service)
        }
    }

    private func releaseCachedBlockDrivers() {
        for service in cachedBlockDrivers {
            IOObjectRelease(service)
        }
        cachedBlockDrivers.removeAll(keepingCapacity: true)
    }

    private func readCachedBlockDrivers() -> (totalRead: UInt64, totalWrite: UInt64, hadFailure: Bool) {
        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0
        var hadFailure = false

        for service in cachedBlockDrivers {
            // Solicitar únicamente Statistics en vez de todo el diccionario IOKit
            guard let statsRef = IORegistryEntryCreateCFProperty(service, Self.statsKey, kCFAllocatorDefault, 0),
                let stats = statsRef.takeRetainedValue() as? NSDictionary
            else {
                hadFailure = true
                continue
            }

            if let readNum = stats["Bytes (Read)"] as? NSNumber {
                totalRead &+= readNum.uint64Value
            }
            if let writeNum = stats["Bytes (Write)"] as? NSNumber {
                totalWrite &+= writeNum.uint64Value
            }
        }

        return (totalRead, totalWrite, hadFailure)
    }

    private static func fetchRootPurgeableAndName() -> (name: String?, purgeableBytes: UInt64)? {
        let rootURL = URL(fileURLWithPath: "/")
        guard let values = try? rootURL.resourceValues(forKeys: rootMetaKeySet) else {
            return nil
        }
        let strictFree = UInt64(max(0, values.volumeAvailableCapacity ?? 0))
        let importantAvail: UInt64
        if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            importantAvail = UInt64(important)
        } else {
            importantAvail = strictFree
        }
        let purgeable = importantAvail > strictFree ? (importantAvail - strictFree) : 0
        return (name: values.volumeName, purgeableBytes: purgeable)
    }

    /// Lectura ligera del volumen raíz mediante statfs ajustada con el último espacio purgable y nombre real cacheados.
    private static func fetchRootVolumeLightweight(name: String, cachedPurgeableBytes: UInt64) -> VolumeSnapshot? {
        var fs = statfs()
        guard statfs("/", &fs) == 0 else { return nil }
        let blockSize = UInt64(fs.f_bsize)
        let totalBytes = UInt64(fs.f_blocks) * blockSize
        guard totalBytes > 0 else { return nil }
        let strictFree = UInt64(fs.f_bavail) * blockSize
        let maxPurgeable = totalBytes > strictFree ? (totalBytes - strictFree) : 0
        let effectivePurgeable = min(cachedPurgeableBytes, maxPurgeable)
        let importantAvail = min(totalBytes, strictFree &+ effectivePurgeable)
        let usedBytes = totalBytes > importantAvail ? (totalBytes - importantAvail) : 0
        return VolumeSnapshot(
            name: name,
            mountPath: "/",
            totalBytes: totalBytes,
            availableBytes: importantAvail,
            strictFreeBytes: strictFree,
            purgeableBytes: effectivePurgeable,
            usedBytes: usedBytes,
            isInternal: true,
            isRemovable: false,
            isRoot: true
        )
    }

    private static func fetchMountedVolumes() -> [VolumeSnapshot] {
        guard
            let urls = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: fullVolumeKeys,
                options: [.skipHiddenVolumes]
            )
        else {
            return []
        }

        var results: [VolumeSnapshot] = []
        results.reserveCapacity(urls.count)
        for url in urls {
            let path = url.path
            // Omitir volúmenes internos virtuales de macOS que duplican o no son discos reales
            if path.hasPrefix("/System/Volumes/") { continue }

            guard let values = try? url.resourceValues(forKeys: fullVolumeKeySet),
                let totalInt = values.volumeTotalCapacity,
                totalInt > 0
            else {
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

            results.append(
                VolumeSnapshot(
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
