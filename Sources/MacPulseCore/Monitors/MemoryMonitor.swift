import Foundation
import Darwin

public final class MemoryMonitor: @unchecked Sendable {
    private let hostPort: mach_port_t
    private let totalBytes: UInt64
    private let pageSize: UInt64

    public init() {
        let port = mach_host_self()
        self.hostPort = port
        self.totalBytes = ProcessInfo.processInfo.physicalMemory

        var rawPageSize: vm_size_t = 0
        host_page_size(port, &rawPageSize)
        self.pageSize = UInt64(rawPageSize > 0 ? rawPageSize : 16384)
    }

    deinit {
        mach_port_deallocate(mach_task_self_, hostPort)
    }

    public func sample(includeExtendedDetails: Bool = true) -> MemoryMetrics {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return .empty
        }

        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0

        let appBytes = appPages * pageSize
        let wiredBytes = UInt64(vmStats.wire_count) * pageSize
        let compressedBytes = UInt64(vmStats.compressor_page_count) * pageSize
        let usedBytes = min(totalBytes, appBytes + wiredBytes + compressedBytes)
        let freeBytes = totalBytes > usedBytes ? (totalBytes - usedBytes) : 0

        let swapUsed: UInt64
        let swapTotal: UInt64
        let pressure: MemoryPressureLevel
        if includeExtendedDetails {
            let swap = readSwapUsage()
            swapUsed = swap.used
            swapTotal = swap.total
            pressure = readMemoryPressure(usedPercent: totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) * 100.0 : 0)
        } else {
            swapUsed = 0
            swapTotal = 0
            pressure = .normal
        }

        return MemoryMetrics(
            totalBytes: totalBytes,
            usedBytes: usedBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            freeBytes: freeBytes,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
            pressure: pressure
        )
    }

    private func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        return (swap.xsu_used, swap.xsu_total)
    }

    private func readMemoryPressure(usedPercent: Double) -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            switch level {
            case 4: return .critical
            case 2: return .warning
            default: return .normal
            }
        }
        if usedPercent >= 90 { return .critical }
        if usedPercent >= 78 { return .warning }
        return .normal
    }
}
