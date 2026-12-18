import Foundation
import Darwin

public final class CPUMonitor: @unchecked Sendable {
    private struct CoreTicks {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32
    }

    public static let defaultMinimumSampleInterval: TimeInterval = 0.25

    private let lock = NSLock()
    private let hostPort: mach_port_t
    private let minimumSampleInterval: TimeInterval
    private var previousTicks: [CoreTicks] = []
    private var scratchTicks: [CoreTicks] = []
    private var hasPreviousDelta = false
    private var lastSampleTime: ContinuousClock.Instant?
    private var lastMetrics: CPUMetrics?
    private var lastMetricsIncludesPerCore = false
    public let performanceCoreCount: Int
    public let efficiencyCoreCount: Int

    public init(minimumSampleInterval: TimeInterval = CPUMonitor.defaultMinimumSampleInterval) {
        self.hostPort = mach_host_self()
        self.minimumSampleInterval = max(0, minimumSampleInterval)
        self.performanceCoreCount = Self.sysctlInt("hw.perflevel0.logicalcpu") ?? 0
        self.efficiencyCoreCount = Self.sysctlInt("hw.perflevel1.logicalcpu") ?? 0
    }

    deinit {
        mach_port_deallocate(mach_task_self_, hostPort)
    }

    public func sample(includePerCore: Bool = true) -> CPUMetrics {
        lock.lock()
        defer { lock.unlock() }

        let now = ContinuousClock.now
        if let lastTime = lastSampleTime, let cached = lastMetrics {
            let elapsed = Self.seconds(from: lastTime, to: now)
            if elapsed < minimumSampleInterval {
                if !includePerCore || lastMetricsIncludesPerCore {
                    return cached
                }
                let upgraded = upgradeCachedMetricsWithPerCore(cached)
                lastMetrics = upgraded
                lastMetricsIncludesPerCore = true
                return upgraded
            }
        }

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

        let hadValidBaseline = previousTicks.count == coreCount
        let metrics: CPUMetrics
        if !hadValidBaseline {
            let zeroCores: [CPUCoreUsage] =
                includePerCore
                ? (0..<coreCount).map { idx in
                    CPUCoreUsage(id: idx, kind: coreKind(for: idx, total: coreCount), usage: 0)
                }
                : []
            metrics = CPUMetrics(
                totalUsage: 0,
                userUsage: 0,
                systemUsage: 0,
                idleUsage: 100,
                cores: zeroCores,
                performanceCoreCount: performanceCoreCount,
                efficiencyCoreCount: efficiencyCoreCount
            )
        } else {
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

            metrics = CPUMetrics(
                totalUsage: totalPct,
                userUsage: userPct,
                systemUsage: systemPct,
                idleUsage: idlePct,
                cores: coreUsages,
                performanceCoreCount: performanceCoreCount,
                efficiencyCoreCount: efficiencyCoreCount
            )
        }

        // Tras swap, previousTicks guarda la última lectura y scratchTicks conserva el baseline anterior.
        swap(&previousTicks, &scratchTicks)
        hasPreviousDelta = hadValidBaseline
        lastSampleTime = now
        lastMetrics = metrics
        lastMetricsIncludesPerCore = includePerCore
        return metrics
    }

    private func upgradeCachedMetricsWithPerCore(_ cached: CPUMetrics) -> CPUMetrics {
        let coreCount = previousTicks.count
        guard coreCount > 0 else { return cached }

        var coreUsages: [CPUCoreUsage] = []
        coreUsages.reserveCapacity(coreCount)

        if hasPreviousDelta && scratchTicks.count == coreCount {
            for i in 0..<coreCount {
                let curr = previousTicks[i]
                let prev = scratchTicks[i]
                let userDelta = Double(curr.user &- prev.user) + Double(curr.nice &- prev.nice)
                let systemDelta = Double(curr.system &- prev.system)
                let idleDelta = Double(curr.idle &- prev.idle)
                let totalDelta = userDelta + systemDelta + idleDelta
                let usage = totalDelta > 0 ? min(100, max(0, ((userDelta + systemDelta) / totalDelta) * 100.0)) : 0
                coreUsages.append(CPUCoreUsage(id: i, kind: coreKind(for: i, total: coreCount), usage: usage))
            }
        } else {
            for i in 0..<coreCount {
                coreUsages.append(CPUCoreUsage(id: i, kind: coreKind(for: i, total: coreCount), usage: 0))
            }
        }

        return CPUMetrics(
            totalUsage: cached.totalUsage,
            userUsage: cached.userUsage,
            systemUsage: cached.systemUsage,
            idleUsage: cached.idleUsage,
            cores: coreUsages,
            performanceCoreCount: cached.performanceCoreCount,
            efficiencyCoreCount: cached.efficiencyCoreCount
        )
    }

    private static func seconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> TimeInterval {
        let components = start.duration(to: end).components
        return Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }

    private func coreKind(for index: Int, total: Int) -> CoreKind {
        guard performanceCoreCount > 0, efficiencyCoreCount > 0,
            performanceCoreCount + efficiencyCoreCount == total
        else {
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
