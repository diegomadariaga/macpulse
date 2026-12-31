import Foundation

public final class SiliconEnergyMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var reader: IOReportEnergyReader?
    private var initializationAttempted = false
    private var lastSample: CFDictionary?
    private var lastTimestampNs: UInt64 = 0
    private var lastMetrics: SiliconEnergyMetrics = .empty

    public init() {}

    public func sample() -> SiliconEnergyMetrics {
        lock.lock()
        defer { lock.unlock() }

        if !initializationAttempted {
            initializationAttempted = true
            reader = IOReportEnergyReader()
        }

        guard let reader else {
            return .empty
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard let currentSample = reader.copySample() else {
            return lastMetrics.isAvailable ? lastMetrics : .empty
        }

        guard let previousSample = lastSample, lastTimestampNs > 0 else {
            lastSample = currentSample
            lastTimestampNs = nowNs
            let initial = SiliconEnergyMetrics(
                isAvailable: true,
                cpuPowerWatts: 0,
                gpuPowerWatts: 0,
                anePowerWatts: 0,
                mediaEnginePowerWatts: 0,
                avePowerWatts: 0,
                ispPowerWatts: 0,
                dramPowerWatts: 0,
                totalPackagePowerWatts: 0,
                aneActivityPercent: 0
            )
            lastMetrics = initial
            return initial
        }

        let elapsedNs = nowNs >= lastTimestampNs ? (nowNs - lastTimestampNs) : 0
        let elapsedSeconds = Double(elapsedNs) / 1_000_000_000.0

        // Evitar divisiones por intervalos diminutos (< 50 ms) si se dispara un refresco inmediato
        guard elapsedSeconds >= 0.05 else {
            return lastMetrics
        }

        let entries = reader.readDeltaEntries(from: previousSample, to: currentSample)
        lastSample = currentSample
        lastTimestampNs = nowNs

        let metrics = Self.parseChannelReadings(entries, elapsedSeconds: elapsedSeconds)
        lastMetrics = metrics
        return metrics
    }

    public func resetBaseline() {
        lock.lock()
        lastSample = nil
        lastTimestampNs = 0
        lock.unlock()
    }

    // MARK: - Pure parsing (testeable sin IOReport)

    public struct EnergyChannelEntry: Sendable, Equatable {
        public let name: String
        public let value: Int64
        public let unit: String

        public init(name: String, value: Int64, unit: String) {
            self.name = name
            self.value = value
            self.unit = unit
        }
    }

    public static func convertEnergyToJoules(value: Int64, unit: String) -> Double {
        guard value > 0 else { return 0 }
        let raw = Double(value)
        let trimmed = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "nJ":
            return raw * 1e-9
        case "uJ", "µJ", "μJ":
            return raw * 1e-6
        case "mJ":
            return raw * 1e-3
        case "J":
            return raw
        default:
            return 0
        }
    }

    public static func parseChannelReadings(
        _ entries: [EnergyChannelEntry],
        elapsedSeconds: Double
    ) -> SiliconEnergyMetrics {
        guard elapsedSeconds > 0 else {
            return SiliconEnergyMetrics(
                isAvailable: true,
                cpuPowerWatts: 0,
                gpuPowerWatts: 0,
                anePowerWatts: 0,
                mediaEnginePowerWatts: 0,
                avePowerWatts: 0,
                ispPowerWatts: 0,
                dramPowerWatts: 0,
                totalPackagePowerWatts: 0,
                aneActivityPercent: 0
            )
        }

        var cpuAggregateJ: Double = 0
        var cpuClusterSumJ: Double = 0
        var gpuAggregateJ: Double = 0
        var gpuFallbackJ: Double = 0
        var aneJ: Double = 0
        var aveJ: Double = 0
        var ispJ: Double = 0
        var msrJ: Double = 0
        var dramJ: Double = 0

        for entry in entries {
            let joules = convertEnergyToJoules(value: entry.value, unit: entry.unit)
            guard joules > 0 else { continue }
            let name = entry.name

            if name == "CPU Energy" {
                cpuAggregateJ += joules
            } else if name == "EACC_CPU" || (name.hasPrefix("PACC") && name.hasSuffix("_CPU")) {
                cpuClusterSumJ += joules
            } else if name == "GPU Energy" {
                gpuAggregateJ += joules
            } else if name == "GPU" || name == "GPU SRAM" {
                gpuFallbackJ += joules
            } else if name == "ANE" || name.hasPrefix("ANE ") || name.hasPrefix("ANE0") {
                aneJ += joules
            } else if name == "AVE" || name.hasPrefix("AVE_") {
                aveJ += joules
            } else if name == "ISP" || name.hasPrefix("ISP_") {
                ispJ += joules
            } else if name == "MSR" || name.hasPrefix("MSR_") {
                msrJ += joules
            } else if name == "DRAM" || name.hasPrefix("DRAM") {
                dramJ += joules
            }
        }

        let cpuW = (cpuAggregateJ > 0 ? cpuAggregateJ : cpuClusterSumJ) / elapsedSeconds
        let gpuW = (gpuAggregateJ > 0 ? gpuAggregateJ : gpuFallbackJ) / elapsedSeconds
        let aneW = aneJ / elapsedSeconds
        let aveW = aveJ / elapsedSeconds
        let ispW = ispJ / elapsedSeconds
        let msrW = msrJ / elapsedSeconds
        let mediaW = aveW + ispW + msrW
        let dramW = dramJ / elapsedSeconds
        let totalW = cpuW + gpuW + aneW + mediaW + dramW

        // Referencia aproximada del pico de potencia del Apple Neural Engine (~8 W en Apple Silicon M-series)
        let anePercent = min(100.0, max(0.0, (aneW / 8.0) * 100.0))

        return SiliconEnergyMetrics(
            isAvailable: true,
            cpuPowerWatts: max(0, cpuW),
            gpuPowerWatts: max(0, gpuW),
            anePowerWatts: max(0, aneW),
            mediaEnginePowerWatts: max(0, mediaW),
            avePowerWatts: max(0, aveW),
            ispPowerWatts: max(0, ispW),
            dramPowerWatts: max(0, dramW),
            totalPackagePowerWatts: max(0, totalW),
            aneActivityPercent: anePercent
        )
    }
}

/// Wrapper seguro con carga dinámica (`dlopen`) sobre `libIOReport.dylib`.
/// Se degrada limpiamente devolviendo `nil` si Apple cambia símbolos o no existen canales `Energy Model`.
private final class IOReportEnergyReader {
    private typealias CopyChannelsFn =
        @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias CreateSubFn =
        @convention(c) (
            UnsafeMutableRawPointer?,
            CFMutableDictionary,
            UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>,
            UInt64,
            CFTypeRef?
        ) -> UnsafeMutableRawPointer?
    private typealias CreateSamplesFn =
        @convention(c) (UnsafeMutableRawPointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDeltaFn =
        @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias IterateFn =
        @convention(c) (CFDictionary, @convention(block) (CFDictionary) -> Int32) -> Void
    private typealias GetStrFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias GetSimpleIntFn = @convention(c) (CFDictionary, Int32) -> Int64

    private let handle: UnsafeMutableRawPointer
    private let subscription: UnsafeMutableRawPointer
    private let subscribedChannels: CFMutableDictionary
    private let createSamples: CreateSamplesFn
    private let createDelta: CreateDeltaFn
    private let iterate: IterateFn
    private let getChannelName: GetStrFn
    private let getUnitLabel: GetStrFn
    private let getSimpleInt: GetSimpleIntFn

    init?() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else {
            return nil
        }

        guard
            let pCopy = dlsym(h, "IOReportCopyChannelsInGroup"),
            let pSub = dlsym(h, "IOReportCreateSubscription"),
            let pSamples = dlsym(h, "IOReportCreateSamples"),
            let pDelta = dlsym(h, "IOReportCreateSamplesDelta"),
            let pIterate = dlsym(h, "IOReportIterate"),
            let pName = dlsym(h, "IOReportChannelGetChannelName"),
            let pUnit = dlsym(h, "IOReportChannelGetUnitLabel"),
            let pSimple = dlsym(h, "IOReportSimpleGetIntegerValue")
        else {
            dlclose(h)
            return nil
        }

        let copyChannels = unsafeBitCast(pCopy, to: CopyChannelsFn.self)
        let createSub = unsafeBitCast(pSub, to: CreateSubFn.self)

        guard
            let rawChannels = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
            let mutableChannels = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawChannels)
        else {
            dlclose(h)
            return nil
        }

        var subbedRef: Unmanaged<CFMutableDictionary>?
        guard
            let sub = createSub(nil, mutableChannels, &subbedRef, 0, nil),
            let subbedDict = subbedRef?.takeRetainedValue()
        else {
            dlclose(h)
            return nil
        }

        self.handle = h
        self.subscription = sub
        self.subscribedChannels = subbedDict
        self.createSamples = unsafeBitCast(pSamples, to: CreateSamplesFn.self)
        self.createDelta = unsafeBitCast(pDelta, to: CreateDeltaFn.self)
        self.iterate = unsafeBitCast(pIterate, to: IterateFn.self)
        self.getChannelName = unsafeBitCast(pName, to: GetStrFn.self)
        self.getUnitLabel = unsafeBitCast(pUnit, to: GetStrFn.self)
        self.getSimpleInt = unsafeBitCast(pSimple, to: GetSimpleIntFn.self)
    }

    deinit {
        dlclose(handle)
    }

    func copySample() -> CFDictionary? {
        createSamples(subscription, subscribedChannels, nil)?.takeRetainedValue()
    }

    func readDeltaEntries(from previous: CFDictionary, to current: CFDictionary) -> [SiliconEnergyMonitor.EnergyChannelEntry] {
        guard let delta = createDelta(previous, current, nil)?.takeRetainedValue() else {
            return []
        }

        var entries: [SiliconEnergyMonitor.EnergyChannelEntry] = []
        let getName = self.getChannelName
        let getUnit = self.getUnitLabel
        let getVal = self.getSimpleInt

        iterate(delta) { channel in
            let name = (getName(channel)?.takeUnretainedValue() as String?) ?? ""
            guard !name.isEmpty else { return 0 }
            let unit = (getUnit(channel)?.takeUnretainedValue() as String?) ?? ""
            let val = getVal(channel, 0)
            if val > 0 {
                entries.append(SiliconEnergyMonitor.EnergyChannelEntry(name: name, value: val, unit: unit))
            }
            return 0
        }

        return entries
    }
}
