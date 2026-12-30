import Foundation

/// Representación SemVer 2.0.0 comparable (soporta prefijo `v`, pre-release y metadata de build).
public struct SemVer: Sendable, Equatable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return base
        }
        return "\(base)-\(prerelease.joined(separator: "."))"
    }

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Ignorar metadata de build (+...) según SemVer 2.0.0
        if let plusIdx = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIdx])
        }

        let corePart: String
        let prereleaseParts: [String]
        if let dashIdx = trimmed.firstIndex(of: "-") {
            corePart = String(trimmed[..<dashIdx])
            let pre = String(trimmed[trimmed.index(after: dashIdx)...])
            guard !pre.isEmpty else { return nil }
            let split = pre.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !split.contains(where: \.isEmpty) else { return nil }
            prereleaseParts = split
        } else {
            corePart = trimmed
            prereleaseParts = []
        }

        let numbers = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3,
            let maj = Int(numbers[0]), maj >= 0,
            let min = Int(numbers[1]), min >= 0,
            let pat = Int(numbers[2]), pat >= 0
        else {
            return nil
        }

        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = prereleaseParts
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Sin pre-release siempre es mayor que con pre-release (1.0.0-beta.1 < 1.0.0)
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let count = max(lhs.prerelease.count, rhs.prerelease.count)
        for i in 0..<count {
            if i >= lhs.prerelease.count { return true }
            if i >= rhs.prerelease.count { return false }

            let a = lhs.prerelease[i]
            let b = rhs.prerelease[i]
            if a == b { continue }

            let aInt = Int(a)
            let bInt = Int(b)
            switch (aInt, bInt) {
            case let (ai?, bi?):
                return ai < bi
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return a < b
            }
        }
        return false
    }
}
