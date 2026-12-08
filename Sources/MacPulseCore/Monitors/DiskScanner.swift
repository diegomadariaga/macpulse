import Foundation

public final class DiskScanner: Sendable {
    public init() {}

    public func scan(
        rootURL: URL,
        onProgress: @escaping @Sendable (DiskScanProgress) -> Void
    ) async throws -> DiskScanResult {
        let start = CFAbsoluteTimeGetCurrent()
        let resolvedRoot = rootURL.resolvingSymlinksInPath()
        let rootVolumeID = try? resolvedRoot.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject

        return try await Task.detached(priority: .utility) {
            var scannedItems = 0
            var scannedBytes: UInt64 = 0
            var skippedProtected = 0
            var lastReportTime = CFAbsoluteTimeGetCurrent()

            let keys: Set<URLResourceKey> = [
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .totalFileAllocatedSizeKey,
                .fileAllocatedSizeKey,
                .fileSizeKey,
                .volumeIdentifierKey
            ]

            func scanDirectory(_ dirURL: URL, depth: Int) throws -> DiskNode {
                try Task.checkCancellation()

                let contents: [URL]
                do {
                    contents = try FileManager.default.contentsOfDirectory(
                        at: dirURL,
                        includingPropertiesForKeys: Array(keys),
                        options: []
                    )
                } catch {
                    skippedProtected += 1
                    return DiskNode(
                        url: dirURL,
                        name: dirURL.lastPathComponent.isEmpty ? dirURL.path : dirURL.lastPathComponent,
                        isDirectory: true,
                        sizeBytes: 0,
                        children: [],
                        itemCount: 0
                    )
                }

                var childNodes: [DiskNode] = []
                childNodes.reserveCapacity(contents.count)
                var dirSize: UInt64 = 0
                var dirCount = 0

                for itemURL in contents {
                    try Task.checkCancellation()

                    guard let values = try? itemURL.resourceValues(forKeys: keys) else {
                        skippedProtected += 1
                        continue
                    }

                    // Evitar bucles por enlaces simbólicos
                    if values.isSymbolicLink == true {
                        continue
                    }

                    // Evitar cruzar a otros volúmenes montados dentro de la ruta (ej. /Volumes o /System/Volumes)
                    if let rootVol = rootVolumeID,
                       let itemVol = values.volumeIdentifier as? NSObject,
                       !rootVol.isEqual(itemVol) {
                        continue
                    }

                    let isDir = values.isDirectory ?? false
                    if isDir {
                        // Evitar entrar a /dev o /Volumes cuando se escanea /
                        let path = itemURL.path
                        if path == "/dev" || path == "/Volumes" || path == "/System/Volumes" {
                            continue
                        }

                        let subNode = try scanDirectory(itemURL, depth: depth + 1)
                        dirSize &+= subNode.sizeBytes
                        dirCount += subNode.itemCount + 1
                        // Guardamos hijos detallados hasta profundidad 5 para mantener bajo uso de RAM en discos grandes
                        if depth < 5 {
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
                        scannedItems += 1
                        scannedBytes &+= fileSize

                        if depth < 5 {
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

                    let now = CFAbsoluteTimeGetCurrent()
                    if now - lastReportTime >= 0.15 {
                        lastReportTime = now
                        onProgress(DiskScanProgress(
                            currentPath: dirURL.path,
                            scannedItems: scannedItems,
                            scannedBytes: scannedBytes,
                            skippedProtectedCount: skippedProtected
                        ))
                    }
                }

                childNodes.sort { $0.sizeBytes > $1.sizeBytes }

                // Si una carpeta tiene miles de archivos pequeños, conservar los 120 más grandes en la vista
                // mientras el tamaño total del directorio sigue siendo exacto.
                if childNodes.count > 120 {
                    childNodes = Array(childNodes.prefix(120))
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

            let rootNode = try scanDirectory(resolvedRoot, depth: 0)
            let duration = CFAbsoluteTimeGetCurrent() - start

            onProgress(DiskScanProgress(
                currentPath: resolvedRoot.path,
                scannedItems: scannedItems,
                scannedBytes: rootNode.sizeBytes,
                skippedProtectedCount: skippedProtected
            ))

            return DiskScanResult(
                root: rootNode,
                scannedItems: scannedItems,
                skippedProtectedCount: skippedProtected,
                durationSeconds: duration
            )
        }.value
    }
}
