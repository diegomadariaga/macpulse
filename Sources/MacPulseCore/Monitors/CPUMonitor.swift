import Foundation
import Darwin

public final class CPUMonitor: @unchecked Sendable {
    private struct CoreTicks {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32
    }

    private let lock = NSLock()
    private let hostPort: mach_port_t
    private var previousTicks: [CoreTicks] = []
    private var scratchTicks: [CoreTicks] = []
    public let performanceCoreCount: Int
    public let efficiencyCoreCount: Int

    public init() {
        self.hostPort = mach_host_self()
        self.performanceCoreCount = Self.sysctlInt("hw.perflevel0.logicalcpu") ?? 0
        self.efficiencyCoreCount = Self.sysctlInt("hw.perflevel1.logicalcpu") ?? 0
    }

    deinit {
        mach_port_deallocate(mach_task_self_, hostPort)
    }

    public func sample(includePerCore: Bool = true) -> CPUMetrics {
        lock.lock()
        defer { lock.unlock() }

        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            hostPort,
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return .empty
        }

        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let coreCount = Int(numCPUs)
        scratchTicks.removeAll(keepingCapacity: true)
        if scratchTicks.capacity < coreCount {
            scratchTicks.reserveCapacity(coreCount)
        }

        let stride = Int(CPU_STATE_MAX)
        for i in 0..<coreCount {
            let base = i * stride
            let user = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
            let system = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
            let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
            let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            scratchTicks.append(CoreTicks(user: user, system: system, idle: idle, nice: nice))
        }

        defer { swap(&previousTicks, &scratchTicks) }

        guard previousTicks.count == coreCount else {
            let zeroCores: [CPUCoreUsage] = includePerCore
                ? (0..<coreCount).map { idx in
                    CPUCoreUsage(id: idx, kind: coreKind(for: idx, total: coreCount), usage: 0)
                }
                : []
            return CPUMetrics(
                totalUsage: 0,
                userUsage: 0,
                systemUsage: 0,
                idleUsage: 100,
                cores: zeroCores,
                performanceCoreCount: performanceCoreCount,
                efficiencyCoreCount: efficiencyCoreCount
            )
        }

        var totalUserDelta: Double = 0
        var totalSystemDelta: Double = 0
        var totalIdleDelta: Double = 0
        var coreUsages: [CPUCoreUsage] = []
        if includePerCore {
            coreUsages.reserveCapacity(coreCount)
        }

        for i in 0..<coreCount {
            let curr = scratchTicks[i]
            let prev = previousTicks[i]

            let userDelta = Double(curr.user &- prev.user) + Double(curr.nice &- prev.nice)
            let systemDelta = Double(curr.system &- prev.system)
            let idleDelta = Double(curr.idle &- prev.idle)
            let totalDelta = userDelta + systemDelta + idleDelta

            totalUserDelta += userDelta
            totalSystemDelta += systemDelta
            totalIdleDelta += idleDelta

            if includePerCore {
                let usage = totalDelta > 0 ? min(100, max(0, ((userDelta + systemDelta) / totalDelta) * 100.0)) : 0
                coreUsages.append(CPUCoreUsage(id: i, kind: coreKind(for: i, total: coreCount), usage: usage))
            }
        }

        let allDelta = totalUserDelta + totalSystemDelta + totalIdleDelta
        let userPct = allDelta > 0 ? (totalUserDelta / allDelta) * 100.0 : 0
        let systemPct = allDelta > 0 ? (totalSystemDelta / allDelta) * 100.0 : 0
        let idlePct = allDelta > 0 ? (totalIdleDelta / allDelta) * 100.0 : 100
        let totalPct = min(100, max(0, userPct + systemPct))

        return CPUMetrics(
            totalUsage: totalPct,
            userUsage: userPct,
            systemUsage: systemPct,
            idleUsage: idlePct,
            cores: coreUsages,
            performanceCoreCount: performanceCoreCount,
            efficiencyCoreCount: efficiencyCoreCount
        )
    }

    private func coreKind(for index: Int, total: Int) -> CoreKind {
        guard performanceCoreCount > 0, efficiencyCoreCount > 0,
              performanceCoreCount + efficiencyCoreCount == total else {
            return .standard
        }
        // En Apple Silicon, los primeros índices lógicos corresponden a E-cores y los siguientes a P-cores.
        return index < efficiencyCoreCount ? .efficiency : .performance
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
