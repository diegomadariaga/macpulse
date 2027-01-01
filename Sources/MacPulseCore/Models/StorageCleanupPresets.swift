import Foundation

public enum CleanupPresetKind: String, CaseIterable, Sendable, Equatable, Identifiable {
    case xcodeDerivedData
    case userCaches
    case dockerOrbStack
    case homebrew
    case nodePackages
    case trash

    public var id: String { rawValue }
}

public struct CleanupPresetItem: Identifiable, Sendable, Equatable {
    public let id: CleanupPresetKind
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let candidatePaths: [URL]
    public let existingPaths: [URL]
    public var sizeBytes: UInt64?
    public var itemCount: Int
    public let isTrash: Bool

    public var primaryURL: URL? {
        existingPaths.first ?? candidatePaths.first
    }

    public var exists: Bool {
        !existingPaths.isEmpty
    }

    public init(
        id: CleanupPresetKind,
        title: String,
        subtitle: String,
        systemImage: String,
        candidatePaths: [URL],
        existingPaths: [URL],
        sizeBytes: UInt64? = nil,
        itemCount: Int = 0,
        isTrash: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.candidatePaths = candidatePaths
        self.existingPaths = existingPaths
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.isTrash = isTrash
    }
}

public enum StorageCleanupPresets {
    public static func defaultPresets(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> [CleanupPresetItem] {
        func makeItem(
            id: CleanupPresetKind,
            title: String,
            subtitle: String,
            systemImage: String,
            relativePaths: [String],
            isTrash: Bool = false
        ) -> CleanupPresetItem {
            let candidates = relativePaths.map { homeDirectory.appendingPathComponent($0, isDirectory: true) }
            let existing = candidates.filter { fileManager.fileExists(atPath: $0.path) }
            return CleanupPresetItem(
                id: id,
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                candidatePaths: candidates,
                existingPaths: existing,
                sizeBytes: nil,
                itemCount: 0,
                isTrash: isTrash
            )
        }

        return [
            makeItem(
                id: .xcodeDerivedData,
                title: "Xcode DerivedData",
                subtitle: "~/Library/Developer/Xcode/DerivedData",
                systemImage: "hammer.fill",
                relativePaths: ["Library/Developer/Xcode/DerivedData"]
            ),
            makeItem(
                id: .userCaches,
                title: "Cachés de usuario",
                subtitle: "~/Library/Caches",
                systemImage: "archivebox.fill",
                relativePaths: ["Library/Caches"]
            ),
            makeItem(
                id: .dockerOrbStack,
                title: "Docker / OrbStack",
                subtitle: "Imágenes y volúmenes locales",
                systemImage: "shippingbox.fill",
                relativePaths: [
                    "Library/Containers/com.docker.docker/Data",
                    "OrbStack",
                    "Library/Group Containers/HUAQ24HBR6.dev.orbstack"
                ]
            ),
            makeItem(
                id: .homebrew,
                title: "Caché de Homebrew",
                subtitle: "~/Library/Caches/Homebrew",
                systemImage: "mug.fill",
                relativePaths: ["Library/Caches/Homebrew"]
            ),
            makeItem(
                id: .nodePackages,
                title: "npm / pnpm / Yarn",
                subtitle: "~/.npm · pnpm store · Yarn",
                systemImage: "cube.box.fill",
                relativePaths: [
                    ".npm",
                    "Library/pnpm/store",
                    "Library/Caches/Yarn"
                ]
            ),
            makeItem(
                id: .trash,
                title: "Papelera",
                subtitle: "~/.Trash",
                systemImage: "trash.fill",
                relativePaths: [".Trash"],
                isTrash: true
            )
        ]
    }

    /// Calcula el tamaño real de todos los presets existentes bajo demanda usando `DiskScanner`.
    public static func analyzePresets(
        _ presets: [CleanupPresetItem],
        using scanner: DiskScanner
    ) async throws -> [CleanupPresetItem] {
        var results: [CleanupPresetItem] = []
        results.reserveCapacity(presets.count)

        for var preset in presets {
            try Task.checkCancellation()
            guard !preset.existingPaths.isEmpty else {
                preset.sizeBytes = 0
                preset.itemCount = 0
                results.append(preset)
                continue
            }

            var totalBytes: UInt64 = 0
            var totalItems = 0
            for url in preset.existingPaths {
                try Task.checkCancellation()
                let scanResult = try await scanner.scan(rootURL: url) { _ in }
                totalBytes &+= scanResult.root.sizeBytes
                totalItems += scanResult.scannedItems
            }
            preset.sizeBytes = totalBytes
            preset.itemCount = totalItems
            results.append(preset)
        }

        return results
    }

    /// Vacía el contenido de la Papelera del usuario (`~/.Trash`) sin eliminar la carpeta en sí.
    @discardableResult
    public static func emptyTrash(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) throws -> Int {
        let trashURL = homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        guard fileManager.fileExists(atPath: trashURL.path) else { return 0 }
        let items = try fileManager.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: [])
        var removedCount = 0
        var firstError: Error?
        for item in items {
            do {
                try fileManager.removeItem(at: item)
                removedCount += 1
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }
        if let firstError, removedCount == 0 {
            throw firstError
        }
        return removedCount
    }
}
