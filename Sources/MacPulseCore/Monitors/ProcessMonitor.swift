import Foundation
import Darwin

public final class ProcessMonitor: @unchecked Sendable {
    private struct RawProcessEntry {
        let pid: Int32
        let cpuPercent: Double
        let memoryBytes: UInt64
    }

    private let lock = NSLock()
    private var previousCPUTimeNs: [Int32: UInt64] = [:]
    private var scratchCPUTimeNs: [Int32: UInt64] = [:]
    private var cachedNames: [Int32: String] = [:]
    private var deadPIDs: [Int32] = []
    private var pidBuffer: [Int32] = []
    private var nameBuffer = [UInt8](repeating: 0, count: 256)
    private var pathBuffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
    private var sampleCounter: Int = 0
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

        let limit = max(1, topCount)
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = lastSampleTime.map { max(0.1, now - $0) }
        lastSampleTime = now

        let bufferSize = proc_listallpids(nil, 0)
        guard bufferSize > 0 else {
            return ([], [])
        }

        let pidCapacity = Int(bufferSize) + 64
        if pidBuffer.count < pidCapacity {
            pidBuffer = [Int32](repeating: 0, count: pidCapacity)
        }
        let bytesReturned = pidBuffer.withUnsafeMutableBufferPointer { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<Int32>.stride))
        }
        guard bytesReturned > 0 else {
            return ([], [])
        }

        let pidCount = Int(bytesReturned) / MemoryLayout<Int32>.stride
        scratchCPUTimeNs.removeAll(keepingCapacity: true)
        if scratchCPUTimeNs.capacity < pidCount {
            scratchCPUTimeNs.reserveCapacity(pidCount)
        }

        var topCPUEntries: [RawProcessEntry] = []
        topCPUEntries.reserveCapacity(limit + 1)
        var topMemEntries: [RawProcessEntry] = []
        topMemEntries.reserveCapacity(limit + 1)

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
        let elapsedNs = elapsed.map { $0 * 1_000_000_000.0 }

        // Fase 1: solo leer tiempos de CPU y memoria residente; mantener top-K sin resolver nombres ni rutas
        for i in 0..<pidCount {
            let pid = pidBuffer[i]
            guard pid > 0 else { continue }

            var taskInfo = proc_taskinfo()
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
            guard res == taskInfoSize else { continue }

            let totalTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let totalNs = (totalTicks / timebaseDenom) * timebaseNumer + ((totalTicks % timebaseDenom) * timebaseNumer) / timebaseDenom
            scratchCPUTimeNs[pid] = totalNs

            var cpuPct: Double = 0
            if let elapsedNs, let prevNs = previousCPUTimeNs[pid], totalNs >= prevNs {
                let deltaNs = Double(totalNs - prevNs)
                cpuPct = (deltaNs / elapsedNs) * 100.0
            }

            let memBytes = taskInfo.pti_resident_size
            if cpuPct < 0.05 && memBytes < 4 * 1024 * 1024 {
                continue
            }

            let entry = RawProcessEntry(pid: pid, cpuPercent: cpuPct, memoryBytes: memBytes)
            insertTopK(entry, into: &topCPUEntries, limit: limit) { $0.cpuPercent > $1.cpuPercent }
            insertTopK(entry, into: &topMemEntries, limit: limit) { $0.memoryBytes > $1.memoryBytes }
        }

        swap(&previousCPUTimeNs, &scratchCPUTimeNs)

        // Purgar caché de nombres in-place cada 30 muestras para evitar realojar el diccionario en cada tick
        sampleCounter &+= 1
        if sampleCounter >= 30 {
            sampleCounter = 0
            if !cachedNames.isEmpty {
                deadPIDs.removeAll(keepingCapacity: true)
                for pid in cachedNames.keys where previousCPUTimeNs[pid] == nil {
                    deadPIDs.append(pid)
                }
                for pid in deadPIDs {
                    cachedNames.removeValue(forKey: pid)
                }
            }
        }

        // Fase 2: resolver proc_name (y proc_pidpath solo como fallback) únicamente para los <= 2*K ganadores
        func resolveName(for pid: Int32) -> String {
            if let cached = cachedNames[pid] {
                return cached
            }

            nameBuffer[0] = 0
            let nameLen = nameBuffer.withUnsafeMutableBytes { rawBuf in
                proc_name(pid, rawBuf.baseAddress, UInt32(rawBuf.count))
            }
            var procName = ""
            if nameLen > 0 {
                let safeLen = min(Int(nameLen), nameBuffer.count)
                let end = nameBuffer[..<safeLen].firstIndex(of: 0) ?? safeLen
                procName = String(decoding: nameBuffer[..<end], as: UTF8.self)
            }

            if procName.isEmpty {
                pathBuffer[0] = 0
                let pathLen = pathBuffer.withUnsafeMutableBytes { rawBuf in
                    proc_pidpath(pid, rawBuf.baseAddress, UInt32(rawBuf.count))
                }
                if pathLen > 0 {
                    let safeLen = min(Int(pathLen), pathBuffer.count)
                    let end = pathBuffer[..<safeLen].firstIndex(of: 0) ?? safeLen
                    let pathStr = String(decoding: pathBuffer[..<end], as: UTF8.self)
                    procName = (pathStr as NSString).lastPathComponent
                }
            }

            if procName.isEmpty {
                procName = "PID \(pid)"
            }
            cachedNames[pid] = procName
            return procName
        }

        let topCPU = topCPUEntries.map { entry in
            ProcessSample(
                pid: entry.pid,
                name: resolveName(for: entry.pid),
                path: nil,
                cpuPercent: entry.cpuPercent,
                memoryBytes: entry.memoryBytes
            )
        }

        let topMemory = topMemEntries.map { entry in
            ProcessSample(
                pid: entry.pid,
                name: resolveName(for: entry.pid),
                path: nil,
                cpuPercent: entry.cpuPercent,
                memoryBytes: entry.memoryBytes
            )
        }

        return (topCPU, topMemory)
    }

    private func insertTopK(
        _ entry: RawProcessEntry,
        into list: inout [RawProcessEntry],
        limit: Int,
        isBetter: (RawProcessEntry, RawProcessEntry) -> Bool
    ) {
        if list.count == limit, let last = list.last, !isBetter(entry, last) {
            return
        }
        var idx = list.count
        while idx > 0 && isBetter(entry, list[idx - 1]) {
            idx -= 1
        }
        list.insert(entry, at: idx)
        if list.count > limit {
            list.removeLast()
        }
    }
}
