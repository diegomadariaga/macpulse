import Foundation

public enum NetworkSpeedUnit: String, CaseIterable, Sendable, Equatable {
    case bytes
    case bits

    public var label: String {
        switch self {
        case .bytes: return "MB/s"
        case .bits: return "Mbps"
        }
    }
}

public enum Formatting {
    public static func speed(_ bytesPerSec: Double, unit: NetworkSpeedUnit = .bytes, fixedUnit: Bool = false) -> String {
        let clamped = bytesPerSec.isFinite ? max(0, bytesPerSec) : 0
        if fixedUnit {
            switch unit {
            case .bytes:
                let mb = clamped / (1024.0 * 1024.0)
                return mb >= 100 ? String(format: "%.0f MB/s", mb) : String(format: "%.2f MB/s", mb)
            case .bits:
                let mb = (clamped * 8.0) / 1_000_000.0
                return mb >= 100 ? String(format: "%.0f Mbps", mb) : String(format: "%.2f Mbps", mb)
            }
        }
        switch unit {
        case .bytes:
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
        case .bits:
            let bits = clamped * 8.0
            if bits < 1000 {
                return String(format: "%.0f bps", bits)
            } else if bits < 1_000_000 {
                let kb = bits / 1000.0
                return kb >= 100 ? String(format: "%.0f Kbps", kb) : String(format: "%.1f Kbps", kb)
            } else if bits < 1_000_000_000 {
                let mb = bits / 1_000_000.0
                return mb >= 100 ? String(format: "%.0f Mbps", mb) : String(format: "%.1f Mbps", mb)
            } else {
                let gb = bits / 1_000_000_000.0
                return String(format: "%.2f Gbps", gb)
            }
        }
    }

    public static func compactSpeed(_ bytesPerSec: Double, unit: NetworkSpeedUnit = .bytes, fixedUnit: Bool = false) -> String {
        let clamped = bytesPerSec.isFinite ? max(0, bytesPerSec) : 0
        if fixedUnit {
            switch unit {
            case .bytes:
                let mb = clamped / (1024.0 * 1024.0)
                if mb >= 100 {
                    return String(format: "%.0f MB/s", mb)
                }
                return mb >= 10 ? String(format: "%.1f MB/s", mb) : String(format: "%.2f MB/s", mb)
            case .bits:
                let mb = (clamped * 8.0) / 1_000_000.0
                if mb >= 100 {
                    return String(format: "%.0f Mbps", mb)
                }
                return mb >= 10 ? String(format: "%.1f Mbps", mb) : String(format: "%.2f Mbps", mb)
            }
        }
        switch unit {
        case .bytes:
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
        case .bits:
            let bits = clamped * 8.0
            if bits < 1000 {
                return String(format: "%.0f bps", bits)
            } else if bits < 1_000_000 {
                let kb = bits / 1000.0
                return kb >= 10 ? String(format: "%.0f Kbps", kb) : String(format: "%.1f Kbps", kb)
            } else if bits < 1_000_000_000 {
                let mb = bits / 1_000_000.0
                if mb >= 100 {
                    return String(format: "%.0f Mbps", mb)
                }
                return mb >= 10 ? String(format: "%.1f Mbps", mb) : String(format: "%.2f Mbps", mb)
            } else {
                let gb = bits / 1_000_000_000.0
                return String(format: "%.2f Gbps", gb)
            }
        }
    }

    public static func relativeTimeAgo(seconds: Double) -> String {
        let rounded = Int(max(0, seconds).rounded())
        if rounded == 0 {
            return "Ahora"
        }
        if rounded < 60 {
            return "Hace \(rounded) s"
        }
        let mins = rounded / 60
        let secs = rounded % 60
        if secs == 0 {
            return "Hace \(mins) min"
        }
        return "Hace \(mins)m \(secs)s"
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

    public static func watts(_ value: Double, decimals: Int = 1) -> String {
        let safe = value.isFinite ? max(0, value) : 0
        return String(format: "%.\(decimals)f W", safe)
    }

    public static func signedWatts(_ value: Double, decimals: Int = 1) -> String {
        let safe = value.isFinite ? value : 0
        let sign = safe > 0.05 ? "+" : (safe < -0.05 ? "−" : "")
        return String(format: "%@%.\(decimals)f W", sign, abs(safe))
    }

    public static func compactWatts(_ value: Double) -> String {
        let safe = value.isFinite ? max(0, value) : 0
        if safe >= 100 {
            return String(format: "%.0fW", safe)
        } else if safe >= 10 {
            return String(format: "%.1fW", safe)
        } else {
            return String(format: "%.1fW", safe)
        }
    }

    public static func temperature(_ celsius: Double, decimals: Int = 1) -> String {
        let safe = celsius.isFinite ? celsius : 0
        return String(format: "%.\(decimals)f °C", safe)
    }

    public static func rpm(_ value: Double) -> String {
        let safe = value.isFinite ? max(0, value) : 0
        return String(format: "%.0f RPM", safe)
    }

    public static func duration(minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let mins = clamped % 60
        if hours > 0 {
            return "\(hours) h \(mins) min"
        }
        return "\(mins) min"
    }
}
