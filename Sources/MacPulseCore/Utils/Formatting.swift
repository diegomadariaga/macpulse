import Foundation

public enum Formatting {
    public static func speed(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped < 1024 {
            return String(format: "%.0f B/s", clamped)
        } else if clamped < 1024 * 1024 {
            let kb = clamped / 1024.0
            return kb >= 100 ? String(format: "%.0f KB/s", kb) : String(format: "%.1f KB/s", kb)
        } else if clamped < 1024 * 1024 * 1024 {
            let mb = clamped / (1024.0 * 1024.0)
            return mb >= 100 ? String(format: "%.0f MB/s", mb) : String(format: "%.1f MB/s", mb)
        } else {
            let gb = clamped / (1024.0 * 1024.0 * 1024.0)
            return String(format: "%.2f GB/s", gb)
        }
    }

    public static func compactSpeed(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped < 1024 {
            return String(format: "%.0f B/s", clamped)
        } else if clamped < 1024 * 1024 {
            let kb = clamped / 1024.0
            return kb >= 10 ? String(format: "%.0f KB/s", kb) : String(format: "%.1f KB/s", kb)
        } else if clamped < 1024 * 1024 * 1024 {
            let mb = clamped / (1024.0 * 1024.0)
            if mb >= 100 {
                return String(format: "%.0f MB/s", mb)
            }
            return mb >= 10 ? String(format: "%.1f MB/s", mb) : String(format: "%.2f MB/s", mb)
        } else {
            let gb = clamped / (1024.0 * 1024.0 * 1024.0)
            return String(format: "%.2f GB/s", gb)
        }
    }

    public static func bytes(_ count: UInt64, decimal: Bool = false) -> String {
        let base: Double = decimal ? 1000.0 : 1024.0
        let value = Double(count)
        if value < base {
            return "\(count) B"
        } else if value < base * base {
            return String(format: "%.1f KB", value / base)
        } else if value < base * base * base {
            return String(format: "%.1f MB", value / (base * base))
        } else if value < base * base * base * base {
            return String(format: "%.2f GB", value / (base * base * base))
        } else {
            return String(format: "%.2f TB", value / (base * base * base * base))
        }
    }

    /// Formateo de almacenamiento al estilo macOS (base decimal: 1 GB = 1000^3 bytes).
    public static func diskBytes(_ count: UInt64) -> String {
        bytes(count, decimal: true)
    }

    /// Formateo de memoria RAM/VRAM en base binaria (1 GB = 1024^3 bytes).
    public static func memoryBytes(_ count: UInt64) -> String {
        bytes(count, decimal: false)
    }

    public static func percent(_ value: Double, decimals: Int = 0) -> String {
        let clamped = min(100, max(0, value))
        return String(format: "%.\(decimals)f%%", clamped)
    }
}
