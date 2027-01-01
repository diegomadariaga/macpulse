import Foundation

public final class NetworkUsageStore: @unchecked Sendable {
    private struct StoredBucket: Codable {
        var downloadBytes: UInt64
        var uploadBytes: UInt64
    }

    private struct StoredData: Codable {
        var version: Int = 1
        var daily: [String: [String: StoredBucket]] = [:]
        var monthly: [String: [String: StoredBucket]] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL
    private let flushIntervalSeconds: TimeInterval
    private var data: StoredData
    private var isDirty: Bool = false
    private var lastFlushTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    public static func defaultStorageURL() -> URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return
            base
            .appendingPathComponent("MacPulse", isDirectory: true)
            .appendingPathComponent("network-usage.json", isDirectory: false)
    }

    public init(storageURL: URL? = nil, flushIntervalSeconds: TimeInterval = 30.0) {
        self.fileURL = storageURL ?? Self.defaultStorageURL()
        self.flushIntervalSeconds = max(0, flushIntervalSeconds)
        self.data = Self.load(from: self.fileURL)
    }

    public func record(deltas: [String: (download: UInt64, upload: UInt64)], now: Date = Date()) {
        guard !deltas.isEmpty else { return }
        let dayKey = Self.dayKey(for: now)
        let monthKey = Self.monthKey(for: now)

        lock.lock()
        var recordedAny = false
        for (iface, delta) in deltas where delta.download > 0 || delta.upload > 0 {
            recordedAny = true
            var dayMap = data.daily[dayKey] ?? [:]
            var dayBucket = dayMap[iface] ?? StoredBucket(downloadBytes: 0, uploadBytes: 0)
            dayBucket.downloadBytes &+= delta.download
            dayBucket.uploadBytes &+= delta.upload
            dayMap[iface] = dayBucket
            data.daily[dayKey] = dayMap

            var monthMap = data.monthly[monthKey] ?? [:]
            var monthBucket = monthMap[iface] ?? StoredBucket(downloadBytes: 0, uploadBytes: 0)
            monthBucket.downloadBytes &+= delta.download
            monthBucket.uploadBytes &+= delta.upload
            monthMap[iface] = monthBucket
            data.monthly[monthKey] = monthMap
        }

        if recordedAny {
            isDirty = true
            pruneLocked(referenceDate: now)
            let nowMono = CFAbsoluteTimeGetCurrent()
            if (nowMono - lastFlushTime) >= flushIntervalSeconds {
                flushLocked(nowMono: nowMono)
            }
        }
        lock.unlock()
    }

    public func flush() {
        lock.lock()
        if isDirty {
            flushLocked(nowMono: CFAbsoluteTimeGetCurrent())
        }
        lock.unlock()
    }

    public func reset() {
        lock.lock()
        data = StoredData()
        isDirty = true
        flushLocked(nowMono: CFAbsoluteTimeGetCurrent())
        lock.unlock()
    }

    public func summary(for date: Date = Date()) -> NetworkUsageSummary {
        let dayKey = Self.dayKey(for: date)
        let monthKey = Self.monthKey(for: date)

        lock.lock()
        let dayMap = data.daily[dayKey] ?? [:]
        let monthMap = data.monthly[monthKey] ?? [:]
        lock.unlock()

        let todayList =
            dayMap
            .map { InterfaceTrafficTotal(interfaceName: $0.key, downloadBytes: $0.value.downloadBytes, uploadBytes: $0.value.uploadBytes) }
            .sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
                return lhs.interfaceName < rhs.interfaceName
            }

        let monthList =
            monthMap
            .map { InterfaceTrafficTotal(interfaceName: $0.key, downloadBytes: $0.value.downloadBytes, uploadBytes: $0.value.uploadBytes) }
            .sorted { lhs, rhs in
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
                return lhs.interfaceName < rhs.interfaceName
            }

        let todayDown = aggregateTotals(todayList).download
        let todayUp = aggregateTotals(todayList).upload
        let monthDown = aggregateTotals(monthList).download
        let monthUp = aggregateTotals(monthList).upload

        return NetworkUsageSummary(
            todayKey: dayKey,
            monthKey: monthKey,
            todayDownloadBytes: todayDown,
            todayUploadBytes: todayUp,
            monthDownloadBytes: monthDown,
            monthUploadBytes: monthUp,
            todayByInterface: todayList,
            monthByInterface: monthList
        )
    }

    private func aggregateTotals(_ items: [InterfaceTrafficTotal]) -> (download: UInt64, upload: UInt64) {
        let physical = items.filter { $0.interfaceName.hasPrefix("en") || $0.interfaceName.hasPrefix("pdp_ip") }
        let source = physical.isEmpty ? items : physical
        var down: UInt64 = 0
        var up: UInt64 = 0
        for item in source {
            down &+= item.downloadBytes
            up &+= item.uploadBytes
        }
        return (down, up)
    }

    private func pruneLocked(referenceDate: Date) {
        let calendar = Calendar(identifier: .gregorian)
        if data.daily.count > 65, let cutoff = calendar.date(byAdding: .day, value: -60, to: referenceDate) {
            let cutoffKey = Self.dayKey(for: cutoff)
            data.daily = data.daily.filter { $0.key >= cutoffKey }
        }
        if data.monthly.count > 26, let cutoff = calendar.date(byAdding: .month, value: -24, to: referenceDate) {
            let cutoffKey = Self.monthKey(for: cutoff)
            data.monthly = data.monthly.filter { $0.key >= cutoffKey }
        }
    }

    private func flushLocked(nowMono: CFAbsoluteTime) {
        let snapshot = data
        isDirty = false
        lastFlushTime = nowMono
        Self.save(snapshot, to: fileURL)
    }

    private static func load(from url: URL) -> StoredData {
        guard let raw = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode(StoredData.self, from: raw)
        else {
            return StoredData()
        }
        return decoded
    }

    private static func save(_ data: StoredData, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let encoded = try? encoder.encode(data) else { return }
        try? encoded.write(to: url, options: .atomic)
    }

    static func dayKey(for date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    static func monthKey(for date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", comps.year ?? 1970, comps.month ?? 1)
    }
}
