import Foundation
import Darwin

public final class DiskScanner: Sendable {
    private static let maxChildrenPerDirectory = 120
    private static let maxRetainedDepth = 5
    private static let maxConcurrency = 4
    private static let parallelFanoutMaxDepth = 2 // Niveles 0, 1 y 2 reparten subdirectorios de profundidad 1..3
    private static let bulkBufferSize = 64 * 1024

    // MARK: - Estructuras auxiliares internas

    private final class BulkBuffer: @unchecked Sendable {
        let pointer: UnsafeMutableRawPointer
        let size: Int

        init(size: Int) {
            self.size = size
            self.pointer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        }

        deinit {
            pointer.deallocate()
        }
    }

    private final class BufferPool: @unchecked Sendable {
        private let lock = NSLock()
        private var available: [BulkBuffer] = []
        private let bufferSize: Int

        init(bufferSize: Int) {
            self.bufferSize = bufferSize
        }

        func checkout() -> BulkBuffer {
            lock.lock()
            if let buf = available.popLast() {
                lock.unlock()
                return buf
            }
            lock.unlock()
            return BulkBuffer(size: bufferSize)
        }

        func checkin(_ buffer: BulkBuffer) {
            lock.lock()
            if available.count < 8 {
                available.append(buffer)
            }
            lock.unlock()
        }
    }

    /// Controla el presupuesto global de workers concurrentes (.utility) sin bloquear hilos cooperativos.
    private final class WorkerBudget: @unchecked Sendable {
        private let lock = NSLock()
        private var activeWorkers = 0
        private let maxWorkers: Int

        init(maxWorkers: Int) {
            self.maxWorkers = max(1, maxWorkers)
        }

        func tryAcquire() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard activeWorkers < maxWorkers else { return false }
            activeWorkers += 1
            return true
        }

        func acquireUnconditionally() {
            lock.lock()
            activeWorkers += 1
            lock.unlock()
        }

        func release() {
            lock.lock()
            if activeWorkers > 0 {
                activeWorkers -= 1
            }
            lock.unlock()
        }
    }

    /// Evita doble conteo de hardlinks registrando inodos con st_nlink > 1 por dispositivo.
    private final class HardlinkTracker: @unchecked Sendable {
        private struct InodeKey: Hashable {
            let dev: dev_t
            let ino: UInt64
        }

        private let lock = NSLock()
        private var seen: Set<InodeKey> = []

        @inline(__always)
        func shouldCount(dev: dev_t, fileID: UInt64, linkCount: UInt32) -> Bool {
            if linkCount <= 1 {
                return true
            }
            lock.lock()
            let inserted = seen.insert(InodeKey(dev: dev, ino: fileID)).inserted
            lock.unlock()
            return inserted
        }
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

    /// Min-heap acotado a `capacity` elementos que descarta archivos pequeños en O(1)
    /// antes de crear URLs o instancias DiskNode.
    private struct TopKChildren {
        enum Entry {
            case file(name: String, sizeBytes: UInt64)
            case directory(DiskNode)

            var sizeBytes: UInt64 {
                switch self {
                case let .file(_, size): return size
                case let .directory(node): return node.sizeBytes
                }
            }
        }

        let capacity: Int
        private var heap: [Entry] = []

        init(capacity: Int) {
            self.capacity = max(1, capacity)
        }

        @inline(__always)
        func wouldAccept(sizeBytes: UInt64) -> Bool {
            if heap.count < capacity {
                return true
            }
            return sizeBytes > heap[0].sizeBytes
        }

        mutating func insert(_ entry: Entry) {
            if heap.count < capacity {
                if heap.isEmpty {
                    heap.reserveCapacity(min(capacity, 32))
                }
                heap.append(entry)
                siftUp(from: heap.count - 1)
            } else if entry.sizeBytes > heap[0].sizeBytes {
                heap[0] = entry
                siftDown(from: 0)
            }
        }

        func materializedSortedNodes(parentPath: String) -> [DiskNode] {
            guard !heap.isEmpty else { return [] }
            let sorted = heap.sorted { $0.sizeBytes > $1.sizeBytes }
            var nodes: [DiskNode] = []
            nodes.reserveCapacity(sorted.count)
            for entry in sorted {
                switch entry {
                case let .directory(node):
                    nodes.append(node)
                case let .file(name, size):
                    let childPath = DiskScanner.joinPath(parentPath, name)
                    nodes.append(
                        DiskNode(
                            url: URL(fileURLWithPath: childPath, isDirectory: false),
                            name: name,
                            isDirectory: false,
                            sizeBytes: size,
                            children: [],
                            itemCount: 1
                        ))
                }
            }
            return nodes
        }

        private mutating func siftUp(from index: Int) {
            var child = index
            while child > 0 {
                let parent = (child - 1) >> 1
                if heap[child].sizeBytes < heap[parent].sizeBytes {
                    heap.swapAt(child, parent)
                    child = parent
                } else {
                    break
                }
            }
        }

        private mutating func siftDown(from index: Int) {
            var parent = index
            let count = heap.count
            while true {
                let left = (parent << 1) + 1
                let right = left + 1
                var smallest = parent
                if left < count && heap[left].sizeBytes < heap[smallest].sizeBytes {
                    smallest = left
                }
                if right < count && heap[right].sizeBytes < heap[smallest].sizeBytes {
                    smallest = right
                }
                if smallest == parent { break }
                heap.swapAt(parent, smallest)
                parent = smallest
            }
        }
    }

    private struct SubdirectoryEntry: Sendable {
        let name: String
        let path: String
    }

    private struct DirectoryReadResult {
        var fileBytes: UInt64 = 0
        var fileCount: Int = 0
        var skippedCount: Int = 0
        var subdirs: [SubdirectoryEntry] = []
        var topK: TopKChildren?
        var crossedVolume: Bool = false
    }

    public init() {}

    public func scan(
        rootURL: URL,
        onProgress: @escaping @Sendable (DiskScanProgress) -> Void
    ) async throws -> DiskScanResult {
        let start = CFAbsoluteTimeGetCurrent()
        let resolvedRoot = rootURL.resolvingSymlinksInPath()
        let rootPath = resolvedRoot.path
        let rootName = resolvedRoot.lastPathComponent.isEmpty ? rootPath : resolvedRoot.lastPathComponent

        var rootStat = stat()
        guard lstat(rootPath, &rootStat) == 0 else {
            let rootNode = DiskNode(
                url: resolvedRoot,
                name: rootName,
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

        let rootDev = rootStat.st_dev
        let shared = SharedScanState()
        let hardlinks = HardlinkTracker()
        let budget = WorkerBudget(maxWorkers: Self.maxConcurrency)
        let bufferPool = BufferPool(bufferSize: Self.bulkBufferSize)

        let worker = Task.detached(priority: .utility) {
            let rootNode =
                try await Self.scanDirectory(
                    path: rootPath,
                    name: rootName,
                    depth: 0,
                    rootDev: rootDev,
                    holdsWorkerSlot: false,
                    budget: budget,
                    bufferPool: bufferPool,
                    shared: shared,
                    hardlinks: hardlinks,
                    onProgress: onProgress
                )
                ?? DiskNode(
                    url: resolvedRoot,
                    name: rootName,
                    isDirectory: true,
                    sizeBytes: 0,
                    children: [],
                    itemCount: 0
                )

            let duration = CFAbsoluteTimeGetCurrent() - start
            let totals = shared.totals()

            onProgress(
                DiskScanProgress(
                    currentPath: rootPath,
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
        }

        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    // MARK: - Recorrido paralelo acotado (profundidad 0..<5)

    private static func scanDirectory(
        path: String,
        name: String,
        depth: Int,
        rootDev: dev_t,
        holdsWorkerSlot: Bool,
        budget: WorkerBudget,
        bufferPool: BufferPool,
        shared: SharedScanState,
        hardlinks: HardlinkTracker,
        onProgress: @escaping @Sendable (DiskScanProgress) -> Void
    ) async throws -> DiskNode? {
        var stillHoldsSlot = holdsWorkerSlot
        defer {
            if stillHoldsSlot {
                budget.release()
            }
        }

        try Task.checkCancellation()

        let keepChildren = depth < maxRetainedDepth
        let buffer = bufferPool.checkout()
        let readResult: DirectoryReadResult
        do {
            readResult = try readDirectorySync(
                path: path,
                depth: depth,
                rootDev: rootDev,
                keepChildren: keepChildren,
                buffer: buffer,
                shared: shared,
                hardlinks: hardlinks,
                onProgress: onProgress
            )
            bufferPool.checkin(buffer)
        } catch {
            bufferPool.checkin(buffer)
            throw error
        }

        if readResult.crossedVolume {
            return nil
        }

        var dirSize = readResult.fileBytes
        var dirCount = readResult.fileCount
        var topK = readResult.topK
        let subdirs = readResult.subdirs

        if !subdirs.isEmpty {
            let nextDepth = depth + 1

            if depth <= parallelFanoutMaxDepth && subdirs.count >= 2 {
                // Ceder temporalmente el slot propio mientras esta tarea espera al TaskGroup hijo,
                // evitando contención y manteniendo los 4 workers ocupados en árboles desbalanceados (ej. ~/Library).
                if stillHoldsSlot {
                    budget.release()
                    stillHoldsSlot = false
                }

                let scannedChildren: [DiskNode] = try await withThrowingTaskGroup(of: DiskNode?.self) { group in
                    var iterator = subdirs.makeIterator()
                    var results: [DiskNode] = []
                    results.reserveCapacity(subdirs.count)
                    var inFlight = 0

                    while let sub = iterator.next() {
                        if inFlight == 0 {
                            budget.acquireUnconditionally()
                        } else if !budget.tryAcquire() {
                            // Ya hay 4 workers activos: esperar a que alguno termine antes de lanzar más
                            var pendingSub: SubdirectoryEntry? = sub
                            while let subToLaunch = pendingSub {
                                if let completed = try await group.next() {
                                    inFlight -= 1
                                    if let node = completed {
                                        results.append(node)
                                    }
                                    if inFlight == 0 {
                                        budget.acquireUnconditionally()
                                        group.addTask(priority: .utility) {
                                            try await Self.scanDirectory(
                                                path: subToLaunch.path,
                                                name: subToLaunch.name,
                                                depth: nextDepth,
                                                rootDev: rootDev,
                                                holdsWorkerSlot: true,
                                                budget: budget,
                                                bufferPool: bufferPool,
                                                shared: shared,
                                                hardlinks: hardlinks,
                                                onProgress: onProgress
                                            )
                                        }
                                        inFlight += 1
                                        pendingSub = nil
                                    } else if budget.tryAcquire() {
                                        group.addTask(priority: .utility) {
                                            try await Self.scanDirectory(
                                                path: subToLaunch.path,
                                                name: subToLaunch.name,
                                                depth: nextDepth,
                                                rootDev: rootDev,
                                                holdsWorkerSlot: true,
                                                budget: budget,
                                                bufferPool: bufferPool,
                                                shared: shared,
                                                hardlinks: hardlinks,
                                                onProgress: onProgress
                                            )
                                        }
                                        inFlight += 1
                                        pendingSub = nil
                                    }
                                } else {
                                    break
                                }
                            }
                            continue
                        }

                        group.addTask(priority: .utility) {
                            try await Self.scanDirectory(
                                path: sub.path,
                                name: sub.name,
                                depth: nextDepth,
                                rootDev: rootDev,
                                holdsWorkerSlot: true,
                                budget: budget,
                                bufferPool: bufferPool,
                                shared: shared,
                                hardlinks: hardlinks,
                                onProgress: onProgress
                            )
                        }
                        inFlight += 1
                    }

                    while let completed = try await group.next() {
                        if let node = completed {
                            results.append(node)
                        }
                    }
                    return results
                }

                for subNode in scannedChildren {
                    dirSize &+= subNode.sizeBytes
                    dirCount += subNode.itemCount + 1
                    if keepChildren {
                        topK?.insert(.directory(subNode))
                    }
                }
            } else if nextDepth >= maxRetainedDepth {
                // Profundidad >= 5: los descendientes no retienen hijos; recorrer sincrónicamente
                // reutilizando un único buffer de 64 KB sin crear URLs ni frames async en el subárbol profundo.
                let syncBuffer = bufferPool.checkout()
                do {
                    for sub in subdirs {
                        try Task.checkCancellation()
                        if let totals = try scanSubtreeTotalsSync(
                            path: sub.path,
                            rootDev: rootDev,
                            buffer: syncBuffer,
                            shared: shared,
                            hardlinks: hardlinks,
                            onProgress: onProgress
                        ) {
                            dirSize &+= totals.bytes
                            dirCount += totals.items + 1
                            if keepChildren, topK?.wouldAccept(sizeBytes: totals.bytes) == true {
                                topK?.insert(
                                    .directory(
                                        DiskNode(
                                            url: URL(fileURLWithPath: sub.path, isDirectory: true),
                                            name: sub.name,
                                            isDirectory: true,
                                            sizeBytes: totals.bytes,
                                            children: [],
                                            itemCount: totals.items
                                        )))
                            }
                        }
                    }
                    bufferPool.checkin(syncBuffer)
                } catch {
                    bufferPool.checkin(syncBuffer)
                    throw error
                }
            } else {
                // Secuencial en el mismo worker (p. ej. 1 solo subdirectorio o profundidad 3..4)
                for sub in subdirs {
                    if let subNode = try await scanDirectory(
                        path: sub.path,
                        name: sub.name,
                        depth: nextDepth,
                        rootDev: rootDev,
                        holdsWorkerSlot: false,
                        budget: budget,
                        bufferPool: bufferPool,
                        shared: shared,
                        hardlinks: hardlinks,
                        onProgress: onProgress
                    ) {
                        dirSize &+= subNode.sizeBytes
                        dirCount += subNode.itemCount + 1
                        if keepChildren {
                            topK?.insert(.directory(subNode))
                        }
                    }
                }
            }
        }

        let children = keepChildren ? (topK?.materializedSortedNodes(parentPath: path) ?? []) : []
        return DiskNode(
            url: URL(fileURLWithPath: path, isDirectory: true),
            name: name,
            isDirectory: true,
            sizeBytes: dirSize,
            children: children,
            itemCount: dirCount
        )
    }

    // MARK: - Recorrido profundo ultra-rápido sin asignaciones de nodos (profundidad >= 5)

    private static func scanSubtreeTotalsSync(
        path: String,
        rootDev: dev_t,
        buffer: BulkBuffer,
        shared: SharedScanState,
        hardlinks: HardlinkTracker,
        onProgress: @Sendable (DiskScanProgress) -> Void
    ) throws -> (bytes: UInt64, items: Int)? {
        if Task.isCancelled {
            throw CancellationError()
        }

        let readResult = try readDirectorySync(
            path: path,
            depth: maxRetainedDepth,
            rootDev: rootDev,
            keepChildren: false,
            buffer: buffer,
            shared: shared,
            hardlinks: hardlinks,
            onProgress: onProgress
        )

        if readResult.crossedVolume {
            return nil
        }

        var totalBytes = readResult.fileBytes
        var totalItems = readResult.fileCount

        for sub in readResult.subdirs {
            if let subTotals = try scanSubtreeTotalsSync(
                path: sub.path,
                rootDev: rootDev,
                buffer: buffer,
                shared: shared,
                hardlinks: hardlinks,
                onProgress: onProgress
            ) {
                totalBytes &+= subTotals.bytes
                totalItems += subTotals.items + 1
            }
        }

        return (totalBytes, totalItems)
    }

    // MARK: - Lectura en lote por kernel con getattrlistbulk (+ fallback POSIX)

    private static func readDirectorySync(
        path: String,
        depth: Int,
        rootDev: dev_t,
        keepChildren: Bool,
        buffer: BulkBuffer,
        shared: SharedScanState,
        hardlinks: HardlinkTracker,
        onProgress: @Sendable (DiskScanProgress) -> Void
    ) throws -> DirectoryReadResult {
        var result = DirectoryReadResult()
        if keepChildren {
            result.topK = TopKChildren(capacity: maxChildrenPerDirectory)
        }

        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            result.skippedCount = 1
            shared.recordBatch(items: 0, bytes: 0, skipped: 1, currentPath: path, onProgress: onProgress)
            return result
        }
        defer { close(fd) }

        if depth > 0 {
            var st = stat()
            if fstat(fd, &st) != 0 {
                result.skippedCount = 1
                shared.recordBatch(items: 0, bytes: 0, skipped: 1, currentPath: path, onProgress: onProgress)
                return result
            }
            if st.st_dev != rootDev {
                result.crossedVolume = true
                return result
            }
        }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS)
            | UInt32(ATTR_CMN_NAME)
            | UInt32(ATTR_CMN_ERROR)
            | UInt32(ATTR_CMN_DEVID)
            | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_FILEID)
        attrList.dirattr = UInt32(ATTR_DIR_MOUNTSTATUS)
        attrList.fileattr =
            UInt32(ATTR_FILE_LINKCOUNT)
            | UInt32(ATTR_FILE_TOTALSIZE)
            | UInt32(ATTR_FILE_ALLOCSIZE)

        var batchItems = 0
        var batchBytes: UInt64 = 0
        var batchSkipped = 0
        var processedEntries = 0
        var didReadAnyBatch = false

        while true {
            if Task.isCancelled {
                throw CancellationError()
            }

            let count = getattrlistbulk(fd, &attrList, buffer.pointer, buffer.size, 0)
            if count == 0 {
                break
            }
            if count < 0 {
                let err = errno
                if !didReadAnyBatch && (err == ENOTSUP || err == EINVAL) {
                    return try readDirectoryPOSIXFallback(
                        fd: fd,
                        path: path,
                        rootDev: rootDev,
                        keepChildren: keepChildren,
                        shared: shared,
                        hardlinks: hardlinks,
                        onProgress: onProgress
                    )
                }
                batchSkipped += 1
                result.skippedCount += 1
                break
            }

            didReadAnyBatch = true
            var entryPtr = UnsafeRawPointer(buffer.pointer)

            for _ in 0..<count {
                processedEntries += 1
                if (processedEntries & 0xFF) == 0 {
                    if Task.isCancelled {
                        throw CancellationError()
                    }
                    if batchItems > 0 || batchSkipped > 0 {
                        shared.recordBatch(
                            items: batchItems,
                            bytes: batchBytes,
                            skipped: batchSkipped,
                            currentPath: path,
                            onProgress: onProgress
                        )
                        batchItems = 0
                        batchBytes = 0
                        batchSkipped = 0
                    }
                }

                let entryLength = entryPtr.loadUnaligned(as: UInt32.self)
                let nextEntryPtr = entryPtr.advanced(by: Int(entryLength))
                defer { entryPtr = nextEntryPtr }

                var cursor = entryPtr.advanced(by: MemoryLayout<UInt32>.size)
                let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                if (returned.commonattr & UInt32(ATTR_CMN_ERROR)) != 0 {
                    let entryError = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    if entryError != 0 {
                        batchSkipped += 1
                        result.skippedCount += 1
                        continue
                    }
                }

                var nameCStr: UnsafePointer<CChar>?
                if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                    let nameBase = cursor
                    let nameRef = cursor.loadUnaligned(as: attrreference_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                    if nameRef.attr_length > 0 {
                        nameCStr = nameBase.advanced(by: Int(nameRef.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
                    }
                }

                var entryDev: dev_t = rootDev
                var hasDev = false
                if (returned.commonattr & UInt32(ATTR_CMN_DEVID)) != 0 {
                    entryDev = cursor.loadUnaligned(as: dev_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<dev_t>.size)
                    hasDev = true
                }

                var objType: fsobj_type_t = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = cursor.loadUnaligned(as: fsobj_type_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<fsobj_type_t>.size)
                }

                var fileID: UInt64 = 0
                var hasFileID = false
                if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                    fileID = cursor.loadUnaligned(as: UInt64.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt64>.size)
                    hasFileID = true
                }

                var mountStatus: UInt32 = 0
                if (returned.dirattr & UInt32(ATTR_DIR_MOUNTSTATUS)) != 0 {
                    mountStatus = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                var linkCount: UInt32 = 1
                var hasLinkCount = false
                if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                    linkCount = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    hasLinkCount = true
                }

                var totalSize: off_t = 0
                var hasTotalSize = false
                if (returned.fileattr & UInt32(ATTR_FILE_TOTALSIZE)) != 0 {
                    totalSize = cursor.loadUnaligned(as: off_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<off_t>.size)
                    hasTotalSize = true
                }

                var allocSize: off_t = 0
                var hasAllocSize = false
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    allocSize = cursor.loadUnaligned(as: off_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<off_t>.size)
                    hasAllocSize = true
                }

                // Ignorar enlaces simbólicos
                if objType == UInt32(VLNK.rawValue) {
                    continue
                }

                if objType == UInt32(VDIR.rawValue) {
                    // Omitir puntos de montaje de otros volúmenes y disparadores autofs
                    if (mountStatus & UInt32(DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER)) != 0 {
                        continue
                    }
                    if hasDev && entryDev != rootDev {
                        continue
                    }
                    guard let cStr = nameCStr, !isDotOrDotDot(cStr) else {
                        continue
                    }
                    let name = String(cString: cStr)
                    let childPath = joinPath(path, name)
                    if isExcludedSystemPath(childPath) {
                        continue
                    }
                    result.subdirs.append(SubdirectoryEntry(name: name, path: childPath))
                } else {
                    let rawSize: off_t = hasAllocSize ? allocSize : (hasTotalSize ? totalSize : 0)
                    let fileSize = UInt64(max(0, rawSize))
                    let shouldCountSize =
                        !(hasLinkCount && linkCount > 1 && hasFileID)
                        || hardlinks.shouldCount(dev: entryDev, fileID: fileID, linkCount: linkCount)
                    let countedSize = shouldCountSize ? fileSize : 0
                    result.fileBytes &+= countedSize
                    result.fileCount += 1
                    batchItems += 1
                    batchBytes &+= countedSize

                    // Solo decodificar nombre si el archivo entra al top-K de un nivel retenido
                    if keepChildren,
                        countedSize > 0,
                        result.topK?.wouldAccept(sizeBytes: countedSize) == true,
                        let cStr = nameCStr
                    {
                        let name = String(cString: cStr)
                        result.topK?.insert(.file(name: name, sizeBytes: countedSize))
                    }
                }
            }
        }

        if batchItems > 0 || batchSkipped > 0 {
            shared.recordBatch(
                items: batchItems,
                bytes: batchBytes,
                skipped: batchSkipped,
                currentPath: path,
                onProgress: onProgress
            )
        }

        return result
    }

    /// Fallback POSIX para sistemas de archivos que no implementan getattrlistbulk (ej. FAT32/ExFAT/SMB/FUSE).
    private static func readDirectoryPOSIXFallback(
        fd: Int32,
        path: String,
        rootDev: dev_t,
        keepChildren: Bool,
        shared: SharedScanState,
        hardlinks: HardlinkTracker,
        onProgress: @Sendable (DiskScanProgress) -> Void
    ) throws -> DirectoryReadResult {
        var result = DirectoryReadResult()
        if keepChildren {
            result.topK = TopKChildren(capacity: maxChildrenPerDirectory)
        }

        let dupFD = dup(fd)
        guard dupFD >= 0, let dir = fdopendir(dupFD) else {
            if dupFD >= 0 { close(dupFD) }
            result.skippedCount = 1
            shared.recordBatch(items: 0, bytes: 0, skipped: 1, currentPath: path, onProgress: onProgress)
            return result
        }
        defer { closedir(dir) }

        var batchItems = 0
        var batchBytes: UInt64 = 0
        var batchSkipped = 0
        var index = 0

        while let entry = readdir(dir) {
            index += 1
            if (index & 0xFF) == 0 {
                if Task.isCancelled {
                    throw CancellationError()
                }
                if batchItems > 0 || batchSkipped > 0 {
                    shared.recordBatch(
                        items: batchItems,
                        bytes: batchBytes,
                        skipped: batchSkipped,
                        currentPath: path,
                        onProgress: onProgress
                    )
                    batchItems = 0
                    batchBytes = 0
                    batchSkipped = 0
                }
            }

            let name: String = withUnsafePointer(to: &entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                    if isDotOrDotDot(cStr) { return "" }
                    return String(cString: cStr)
                }
            }
            if name.isEmpty { continue }

            var st = stat()
            if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                batchSkipped += 1
                result.skippedCount += 1
                continue
            }

            let mode = st.st_mode & S_IFMT
            if mode == S_IFLNK {
                continue
            }

            if mode == S_IFDIR {
                if st.st_dev != rootDev {
                    continue
                }
                let childPath = joinPath(path, name)
                if isExcludedSystemPath(childPath) {
                    continue
                }
                result.subdirs.append(SubdirectoryEntry(name: name, path: childPath))
            } else {
                let allocated = UInt64(max(0, st.st_blocks)) * 512
                let fileSize = allocated > 0 ? allocated : UInt64(max(0, st.st_size))
                let shouldCountSize = hardlinks.shouldCount(
                    dev: st.st_dev,
                    fileID: UInt64(st.st_ino),
                    linkCount: UInt32(st.st_nlink)
                )
                let countedSize = shouldCountSize ? fileSize : 0
                result.fileBytes &+= countedSize
                result.fileCount += 1
                batchItems += 1
                batchBytes &+= countedSize

                if keepChildren, countedSize > 0, result.topK?.wouldAccept(sizeBytes: countedSize) == true {
                    result.topK?.insert(.file(name: name, sizeBytes: countedSize))
                }
            }
        }

        if batchItems > 0 || batchSkipped > 0 {
            shared.recordBatch(
                items: batchItems,
                bytes: batchBytes,
                skipped: batchSkipped,
                currentPath: path,
                onProgress: onProgress
            )
        }

        return result
    }

    // MARK: - Utilidades de rutas

    @inline(__always)
    private static func isDotOrDotDot(_ cStr: UnsafePointer<CChar>) -> Bool {
        let c0 = cStr[0]
        if c0 != 0x2E { return false } // '.'
        let c1 = cStr[1]
        if c1 == 0 { return true }
        return c1 == 0x2E && cStr[2] == 0
    }

    @inline(__always)
    private static func isExcludedSystemPath(_ path: String) -> Bool {
        path == "/dev" || path == "/Volumes" || path == "/System/Volumes"
    }

    @inline(__always)
    private static func joinPath(_ dir: String, _ name: String) -> String {
        if dir == "/" {
            return "/" + name
        }
        if dir.hasSuffix("/") {
            return dir + name
        }
        return dir + "/" + name
    }
}
