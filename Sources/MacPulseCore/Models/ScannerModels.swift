import Foundation

public struct DiskNode: Identifiable, Sendable, Equatable {
    public let id: URL
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public var sizeBytes: UInt64
    public var children: [DiskNode]
    public var itemCount: Int

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        sizeBytes: UInt64,
        children: [DiskNode] = [],
        itemCount: Int = 1
    ) {
        self.id = url
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.children = children
        self.itemCount = itemCount
    }

    public mutating func removeNode(at targetURL: URL) -> UInt64? {
        let normalizedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL
        if let idx = children.firstIndex(where: { $0.url.resolvingSymlinksInPath().standardizedFileURL == normalizedTarget }) {
            let removed = children.remove(at: idx)
            sizeBytes = sizeBytes > removed.sizeBytes ? sizeBytes - removed.sizeBytes : 0
            itemCount = max(0, itemCount - removed.itemCount)
            return removed.sizeBytes
        }

        for idx in children.indices where children[idx].isDirectory {
            if let freed = children[idx].removeNode(at: normalizedTarget) {
                sizeBytes = sizeBytes > freed ? sizeBytes - freed : 0
                children.sort { $0.sizeBytes > $1.sizeBytes }
                return freed
            }
        }
        return nil
    }

    @discardableResult
    public mutating func replaceSubtree(at targetURL: URL, with replacement: DiskNode) -> Bool {
        let normalizedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL
        if url.resolvingSymlinksInPath().standardizedFileURL == normalizedTarget {
            self.children = replacement.children
            self.itemCount = replacement.itemCount
            return true
        }
        for idx in children.indices where children[idx].isDirectory {
            if children[idx].replaceSubtree(at: normalizedTarget, with: replacement) {
                return true
            }
        }
        return false
    }
}

public struct DiskScanProgress: Sendable, Equatable {
    public let currentPath: String
    public let scannedItems: Int
    public let scannedBytes: UInt64
    public let skippedProtectedCount: Int

    public init(
        currentPath: String,
        scannedItems: Int,
        scannedBytes: UInt64,
        skippedProtectedCount: Int
    ) {
        self.currentPath = currentPath
        self.scannedItems = scannedItems
        self.scannedBytes = scannedBytes
        self.skippedProtectedCount = skippedProtectedCount
    }
}

public struct DiskScanResult: Sendable, Equatable {
    public let root: DiskNode
    public let scannedItems: Int
    public let skippedProtectedCount: Int
    public let durationSeconds: Double

    public init(
        root: DiskNode,
        scannedItems: Int,
        skippedProtectedCount: Int,
        durationSeconds: Double
    ) {
        self.root = root
        self.scannedItems = scannedItems
        self.skippedProtectedCount = skippedProtectedCount
        self.durationSeconds = durationSeconds
    }
}
