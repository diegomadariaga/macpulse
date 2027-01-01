import Foundation
import AppKit
import Darwin

public final class ProcessMonitor: @unchecked Sendable {
    private struct RawProcessEntry {
        let pid: Int32
        let cpuPercent: Double
        let memoryBytes: UInt64
        let startAbsTime: UInt64
    }

    private struct CachedProcessMeta {
        let name: String
        let path: String?
        let bundlePath: String?
        let groupName: String
        let startAbsTime: UInt64
    }

    private let lock = NSLock()
    private var previousCPUTimeNs: [Int32: UInt64] = [:]
    private var scratchCPUTimeNs: [Int32: UInt64] = [:]
    private var cachedMeta: [Int32: CachedProcessMeta] = [:]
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

        // Fase 1: leer tiempos de CPU y physical footprint (ri_phys_footprint) vía proc_pid_rusage,
        // con fallback a PROC_PIDTASKINFO si rusage falla transitoriamente.
        for i in 0..<pidCount {
            let pid = pidBuffer[i]
            guard pid > 0 else { continue }

            let totalTicks: UInt64
            let memBytes: UInt64
            let startAbsTime: UInt64

            var rusage = rusage_info_v4()
            let rusageRes = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { infoPtr in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, infoPtr)
                }
            }

            if rusageRes == 0 {
                totalTicks = rusage.ri_user_time &+ rusage.ri_system_time
                memBytes = rusage.ri_phys_footprint > 0 ? rusage.ri_phys_footprint : rusage.ri_resident_size
                startAbsTime = rusage.ri_proc_start_abstime
            } else {
                var taskInfo = proc_taskinfo()
                let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
                guard res == taskInfoSize else { continue }
                totalTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
                memBytes = taskInfo.pti_resident_size
                startAbsTime = 0
            }

            let totalNs = (totalTicks / timebaseDenom) * timebaseNumer + ((totalTicks % timebaseDenom) * timebaseNumer) / timebaseDenom
            scratchCPUTimeNs[pid] = totalNs

            var cpuPct: Double = 0
            if let elapsedNs, let prevNs = previousCPUTimeNs[pid], totalNs >= prevNs {
                let deltaNs = Double(totalNs - prevNs)
                cpuPct = (deltaNs / elapsedNs) * 100.0
            }

            if cpuPct < 0.05 && memBytes < 4 * 1024 * 1024 {
                continue
            }

            let entry = RawProcessEntry(pid: pid, cpuPercent: cpuPct, memoryBytes: memBytes, startAbsTime: startAbsTime)
            insertTopK(entry, into: &topCPUEntries, limit: limit) { $0.cpuPercent > $1.cpuPercent }
            insertTopK(entry, into: &topMemEntries, limit: limit) { $0.memoryBytes > $1.memoryBytes }
        }

        swap(&previousCPUTimeNs, &scratchCPUTimeNs)

        // Purgar caché de metadatos in-place cada 30 muestras para evitar realojar el diccionario en cada tick
        sampleCounter &+= 1
        if sampleCounter >= 30 {
            sampleCounter = 0
            if !cachedMeta.isEmpty {
                deadPIDs.removeAll(keepingCapacity: true)
                for pid in cachedMeta.keys where previousCPUTimeNs[pid] == nil {
                    deadPIDs.append(pid)
                }
                for pid in deadPIDs {
                    cachedMeta.removeValue(forKey: pid)
                }
            }
        }

        // Fase 2: resolver nombre completo y ruta únicamente para los <= 2*K ganadores
        func resolveMeta(for pid: Int32, startAbsTime: UInt64) -> CachedProcessMeta {
            if let cached = cachedMeta[pid], startAbsTime == 0 || cached.startAbsTime == startAbsTime {
                return cached
            }

            pathBuffer[0] = 0
            let pathLen = pathBuffer.withUnsafeMutableBytes { rawBuf in
                proc_pidpath(pid, rawBuf.baseAddress, UInt32(rawBuf.count))
            }
            var resolvedPath: String?
            if pathLen > 0 {
                let safeLen = min(Int(pathLen), pathBuffer.count)
                let end = pathBuffer[..<safeLen].firstIndex(of: 0) ?? safeLen
                let pathStr = String(decoding: pathBuffer[..<end], as: UTF8.self)
                if !pathStr.isEmpty {
                    resolvedPath = pathStr
                }
            }

            let runningApp = NSRunningApplication(processIdentifier: pid)
            var procName = ""
            if let localized = runningApp?.localizedName, !localized.isEmpty {
                procName = localized
            } else if let resolvedPath {
                procName = (resolvedPath as NSString).lastPathComponent
            }

            if procName.isEmpty {
                nameBuffer[0] = 0
                let nameLen = nameBuffer.withUnsafeMutableBytes { rawBuf in
                    proc_name(pid, rawBuf.baseAddress, UInt32(rawBuf.count))
                }
                if nameLen > 0 {
                    let safeLen = min(Int(nameLen), nameBuffer.count)
                    let end = nameBuffer[..<safeLen].firstIndex(of: 0) ?? safeLen
                    procName = String(decoding: nameBuffer[..<end], as: UTF8.self)
                }
            }

            if procName.isEmpty {
                procName = "PID \(pid)"
            }

            let outerFromPath = ProcessGrouping.extractOuterAppBundle(from: resolvedPath)
            let outerFromApp = ProcessGrouping.extractOuterAppBundle(from: runningApp?.bundleURL?.path)
            let bundlePath = outerFromPath?.bundlePath ?? outerFromApp?.bundlePath
            let groupName = outerFromPath?.appName ?? outerFromApp?.appName ?? procName

            let meta = CachedProcessMeta(
                name: procName,
                path: resolvedPath,
                bundlePath: bundlePath,
                groupName: groupName,
                startAbsTime: startAbsTime
            )
            cachedMeta[pid] = meta
            return meta
        }

        let topCPU = topCPUEntries.map { entry in
            let meta = resolveMeta(for: entry.pid, startAbsTime: entry.startAbsTime)
            return ProcessSample(
                pid: entry.pid,
                name: meta.name,
                path: meta.path,
                cpuPercent: entry.cpuPercent,
                memoryBytes: entry.memoryBytes,
                bundlePath: meta.bundlePath,
                groupName: meta.groupName
            )
        }

        let topMemory = topMemEntries.map { entry in
            let meta = resolveMeta(for: entry.pid, startAbsTime: entry.startAbsTime)
            return ProcessSample(
                pid: entry.pid,
                name: meta.name,
                path: meta.path,
                cpuPercent: entry.cpuPercent,
                memoryBytes: entry.memoryBytes,
                bundlePath: meta.bundlePath,
                groupName: meta.groupName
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
