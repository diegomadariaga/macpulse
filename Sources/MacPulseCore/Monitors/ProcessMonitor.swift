import Foundation
import Darwin

public final class ProcessMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCPUTimeNs: [Int32: UInt64] = [:]
    private var lastSampleTime: CFAbsoluteTime?
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer > 0 ? info.numer : 1)
        self.timebaseDenom = UInt64(info.denom > 0 ? info.denom : 1)
    }

    public func sample(topCount: Int = 8) -> (topCPU: [ProcessSample], topMemory: [ProcessSample]) {
        lock.lock()
        defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = lastSampleTime.map { max(0.1, now - $0) }
        lastSampleTime = now

        let bufferSize = proc_listallpids(nil, 0)
        guard bufferSize > 0 else {
            return ([], [])
        }

        let pidCapacity = Int(bufferSize) + 64
        var pids = [Int32](repeating: 0, count: pidCapacity)
        let bytesReturned = proc_listallpids(&pids, Int32(pidCapacity * MemoryLayout<Int32>.stride))
        guard bytesReturned > 0 else {
            return ([], [])
        }

        let pidCount = Int(bytesReturned) / MemoryLayout<Int32>.stride
        var currentCPUTimeNs: [Int32: UInt64] = [:]
        currentCPUTimeNs.reserveCapacity(pidCount)

        var samples: [ProcessSample] = []
        samples.reserveCapacity(pidCount)

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
        var nameBuffer = [CChar](repeating: 0, count: 256)
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))

        for i in 0..<pidCount {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var taskInfo = proc_taskinfo()
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
            guard res == taskInfoSize else { continue }

            let totalTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let totalNs = (totalTicks / timebaseDenom) * timebaseNumer + ((totalTicks % timebaseDenom) * timebaseNumer) / timebaseDenom
            currentCPUTimeNs[pid] = totalNs

            var cpuPct: Double = 0
            if let elapsed, let prevNs = previousCPUTimeNs[pid], totalNs >= prevNs {
                let deltaNs = Double(totalNs - prevNs)
                cpuPct = (deltaNs / (elapsed * 1_000_000_000.0)) * 100.0
            }

            let memBytes = taskInfo.pti_resident_size

            // Evitar resolver nombres de procesos completamente inactivos con 0 bytes
            if cpuPct < 0.05 && memBytes < 4 * 1024 * 1024 {
                continue
            }

            nameBuffer.withUnsafeMutableBufferPointer { buf in
                buf.initialize(repeating: 0)
                _ = proc_name(pid, buf.baseAddress, UInt32(buf.count))
            }
            var procName = String(decoding: nameBuffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)

            var procPath: String?
            let pathLen = pathBuffer.withUnsafeMutableBufferPointer { buf -> Int32 in
                buf.initialize(repeating: 0)
                return proc_pidpath(pid, buf.baseAddress, UInt32(buf.count))
            }
            if pathLen > 0 {
                let pathStr = String(decoding: pathBuffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                procPath = pathStr
                if procName.isEmpty {
                    procName = URL(fileURLWithPath: pathStr).lastPathComponent
                }
            }

            if procName.isEmpty {
                procName = "PID \(pid)"
            }

            samples.append(ProcessSample(
                pid: pid,
                name: procName,
                path: procPath,
                cpuPercent: cpuPct,
                memoryBytes: memBytes
            ))
        }

        previousCPUTimeNs = currentCPUTimeNs

        let topCPU = Array(
            samples
                .sorted { $0.cpuPercent > $1.cpuPercent }
                .prefix(topCount)
        )
        let topMemory = Array(
            samples
                .sorted { $0.memoryBytes > $1.memoryBytes }
                .prefix(topCount)
        )

        return (topCPU, topMemory)
    }
}
