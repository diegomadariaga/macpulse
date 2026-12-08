import Foundation

public final class DiskScanner: Sendable {
    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey,
        .volumeIdentifierKey
    ]
    private static let resourceKeySet = Set(resourceKeys)

    private struct SendableVolumeID: @unchecked Sendable {
        let value: NSObject
    }

    private final class SharedScanState: @unchecked Sendable {
        private let lock = NSLock()
        private var scannedItems = 0
        private var scannedBytes: UInt64 = 0
        private var skippedProtected = 0
        private var lastReportTime = CFAbsoluteTimeGetCurrent()

        func recordBatch(
            items: Int,
            bytes: UInt64,
            skipped: Int,
            currentPath: String,
            onProgress: @Sendable (DiskScanProgress) -> Void
        ) {
            let progressToEmit: DiskScanProgress?
            lock.lock()
            scannedItems += items
            scannedBytes &+= bytes
            skippedProtected += skipped
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastReportTime >= 0.15 {
                lastReportTime = now
                progressToEmit = DiskScanProgress(
                    currentPath: currentPath,
                    scannedItems: scannedItems,
                    scannedBytes: scannedBytes,
                    skippedProtectedCount: skippedProtected
                )
            } else {
                progressToEmit = nil
            }
            lock.unlock()

            if let progressToEmit {
                onProgress(progressToEmit)
            }
        }

        func totals() -> (items: Int, bytes: UInt64, skipped: Int) {
            lock.lock()
            defer { lock.unlock() }
            return (scannedItems, scannedBytes, skippedProtected)
        }
    }

    public init() {}

    public func scan(
        rootURL: URL,
        onProgress: @escaping @Sendable (DiskScanProgress) -> Void
    ) async throws -> DiskScanResult {
        let start = CFAbsoluteTimeGetCurrent()
        let resolvedRoot = rootURL.resolvingSymlinksInPath()
        let rootVolumeID: SendableVolumeID? = (try? resolvedRoot.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            .map { SendableVolumeID(value: $0) }
        let shared = SharedScanState()

        return try await Task.detached(priority: .utility) {
            let rootContents: [URL]
            do {
                rootContents = try FileManager.default.contentsOfDirectory(
                    at: resolvedRoot,
                    includingPropertiesForKeys: Self.resourceKeys,
                    options: []
                )
            } catch {
                shared.recordBatch(items: 0, bytes: 0, skipped: 1, currentPath: resolvedRoot.path, onProgress: onProgress)
                let rootNode = DiskNode(
                    url: resolvedRoot,
                    name: resolvedRoot.lastPathComponent.isEmpty ? resolvedRoot.path : resolvedRoot.lastPathComponent,
                    isDirectory: true,
                    sizeBytes: 0,
                    children: [],
                    itemCount: 0
                )
                return DiskScanResult(
                    root: rootNode,
                    scannedItems: 0,
                    skippedProtectedCount: 1,
                    durationSeconds: CFAbsoluteTimeGetCurrent() - start
                )
            }

            var topSubdirs: [URL] = []
            var rootChildNodes: [DiskNode] = []
            rootChildNodes.reserveCapacity(rootContents.count)
            var rootSize: UInt64 = 0
            var rootCount = 0
            var rootFilesScanned = 0
            var rootFilesBytes: UInt64 = 0
            var rootSkipped = 0

            for itemURL in rootContents {
                try Task.checkCancellation()
                guard let values = try? itemURL.resourceValues(forKeys: Self.resourceKeySet) else {
                    rootSkipped += 1
                    continue
                }
                if values.isSymbolicLink == true { continue }

                if values.isDirectory == true {
                    if let rootVol = rootVolumeID?.value,
                       let itemVol = values.volumeIdentifier as? NSObject,
                       !rootVol.isEqual(itemVol) {
                        continue
                    }
                    let path = itemURL.path
                    if path == "/dev" || path == "/Volumes" || path == "/System/Volumes" {
                        continue
                    }
                    topSubdirs.append(itemURL)
                } else {
                    let sizeInt = values.totalFileAllocatedSize
                        ?? values.fileAllocatedSize
                        ?? values.fileSize
                        ?? 0
                    let fileSize = UInt64(max(0, sizeInt))
                    rootSize &+= fileSize
                    rootCount += 1
                    rootFilesScanned += 1
                    rootFilesBytes &+= fileSize
                    rootChildNodes.append(DiskNode(
                        url: itemURL,
                        name: itemURL.lastPathComponent,
                        isDirectory: false,
                        sizeBytes: fileSize,
                        children: [],
                        itemCount: 1
                    ))
                }
            }

            if rootFilesScanned > 0 || rootSkipped > 0 {
                shared.recordBatch(
                    items: rootFilesScanned,
                    bytes: rootFilesBytes,
                    skipped: rootSkipped,
                    currentPath: resolvedRoot.path,
                    onProgress: onProgress
                )
            }

            // Paralelizar subdirectorios de primer nivel con concurrencia acotada (máx 4 tareas .utility)
            let maxConcurrency = min(4, max(1, topSubdirs.count))
            let scannedSubdirs: [DiskNode] = try await withThrowingTaskGroup(of: DiskNode.self) { group in
                var iterator = topSubdirs.makeIterator()
                var results: [DiskNode] = []
                results.reserveCapacity(topSubdirs.count)

                for _ in 0..<maxConcurrency {
                    if let nextDir = iterator.next() {
                        group.addTask(priority: .utility) {
                            try Self.scanDirectory(
                                nextDir,
                                depth: 1,
                                rootVolumeID: rootVolumeID,
                                shared: shared,
                                onProgress: onProgress
                            )
                        }
                    }
                }

                while let node = try await group.next() {
                    results.append(node)
                    if let nextDir = iterator.next() {
                        group.addTask(priority: .utility) {
                            try Self.scanDirectory(
                                nextDir,
                                depth: 1,
                                rootVolumeID: rootVolumeID,
                                shared: shared,
                                onProgress: onProgress
                            )
                        }
                    }
                }
                return results
            }

            for subNode in scannedSubdirs {
                rootSize &+= subNode.sizeBytes
                rootCount += subNode.itemCount + 1
                rootChildNodes.append(subNode)
            }

            rootChildNodes.sort { $0.sizeBytes > $1.sizeBytes }
            if rootChildNodes.count > 120 {
                rootChildNodes = Array(rootChildNodes.prefix(120))
            }

            let rootNode = DiskNode(
                url: resolvedRoot,
                name: resolvedRoot.lastPathComponent.isEmpty ? resolvedRoot.path : resolvedRoot.lastPathComponent,
                isDirectory: true,
                sizeBytes: rootSize,
                children: rootChildNodes,
                itemCount: rootCount
            )
            let duration = CFAbsoluteTimeGetCurrent() - start
            let totals = shared.totals()

            onProgress(DiskScanProgress(
                currentPath: resolvedRoot.path,
                scannedItems: totals.items,
                scannedBytes: rootNode.sizeBytes,
                skippedProtectedCount: totals.skipped
            ))

            return DiskScanResult(
                root: rootNode,
                scannedItems: totals.items,
                skippedProtectedCount: totals.skipped,
                durationSeconds: duration
            )
        }.value
    }

    private static func scanDirectory(
        _ dirURL: URL,
        depth: Int,
        rootVolumeID: SendableVolumeID?,
        shared: SharedScanState,
        onProgress: @escaping @Sendable (DiskScanProgress) -> Void
    ) throws -> DiskNode {
        try Task.checkCancellation()

        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: resourceKeys,
                options: []
            )
        } catch {
            shared.recordBatch(items: 0, bytes: 0, skipped: 1, currentPath: dirURL.path, onProgress: onProgress)
            return DiskNode(
                url: dirURL,
                name: dirURL.lastPathComponent.isEmpty ? dirURL.path : dirURL.lastPathComponent,
                isDirectory: true,
                sizeBytes: 0,
                children: [],
                itemCount: 0
            )
        }

        let keepChildren = depth < 5
        var childNodes: [DiskNode] = []
        if keepChildren {
            childNodes.reserveCapacity(min(contents.count, 128))
        }
        var dirSize: UInt64 = 0
        var dirCount = 0
        var batchItems = 0
        var batchBytes: UInt64 = 0
        var batchSkipped = 0

        for (index, itemURL) in contents.enumerated() {
            if (index & 0xFF) == 0 && index > 0 {
                try Task.checkCancellation()
                if batchItems > 0 || batchSkipped > 0 {
                    shared.recordBatch(
                        items: batchItems,
                        bytes: batchBytes,
                        skipped: batchSkipped,
                        currentPath: dirURL.path,
                        onProgress: onProgress
                    )
                    batchItems = 0
                    batchBytes = 0
                    batchSkipped = 0
                }
            }

            guard let values = try? itemURL.resourceValues(forKeys: resourceKeySet) else {
                batchSkipped += 1
                continue
            }

            if values.isSymbolicLink == true {
                continue
            }

            if values.isDirectory == true {
                // Solo los directorios pueden ser puntos de montaje de otro volumen
                if let rootVol = rootVolumeID?.value,
                   let itemVol = values.volumeIdentifier as? NSObject,
                   !rootVol.isEqual(itemVol) {
                    continue
                }
                let path = itemURL.path
                if path == "/dev" || path == "/Volumes" || path == "/System/Volumes" {
                    continue
                }

                let subNode = try scanDirectory(
                    itemURL,
                    depth: depth + 1,
                    rootVolumeID: rootVolumeID,
                    shared: shared,
                    onProgress: onProgress
                )
                dirSize &+= subNode.sizeBytes
                dirCount += subNode.itemCount + 1
                if keepChildren {
                    childNodes.append(subNode)
                }
            } else {
                let sizeInt = values.totalFileAllocatedSize
                    ?? values.fileAllocatedSize
                    ?? values.fileSize
                    ?? 0
                let fileSize = UInt64(max(0, sizeInt))
                dirSize &+= fileSize
                dirCount += 1
                batchItems += 1
                batchBytes &+= fileSize

                if keepChildren {
                    childNodes.append(DiskNode(
                        url: itemURL,
                        name: itemURL.lastPathComponent,
                        isDirectory: false,
                        sizeBytes: fileSize,
                        children: [],
                        itemCount: 1
                    ))
                }
            }
        }

        if batchItems > 0 || batchSkipped > 0 {
            shared.recordBatch(
                items: batchItems,
                bytes: batchBytes,
                skipped: batchSkipped,
                currentPath: dirURL.path,
                onProgress: onProgress
            )
        }

        if keepChildren {
            childNodes.sort { $0.sizeBytes > $1.sizeBytes }
            if childNodes.count > 120 {
                childNodes = Array(childNodes.prefix(120))
            }
        }

        return DiskNode(
            url: dirURL,
            name: dirURL.lastPathComponent.isEmpty ? dirURL.path : dirURL.lastPathComponent,
            isDirectory: true,
            sizeBytes: dirSize,
            children: childNodes,
            itemCount: dirCount
        )
    }
}
