import Foundation
import Observation
import AppKit

public enum SystemPowerEvent: Sendable {
    case screensDidSleep
    case screensDidWake
    case willSleep
    case didWake
    case sessionDidResignActive
    case sessionDidBecomeActive
}

public struct MenuBarDisplaySnapshot: Equatable, Sendable {
    public struct SpeedKey: Equatable, Sendable {
        public let tier: UInt8
        public let scaledValue: Int

        public static func from(_ bytesPerSec: Double, unit: NetworkSpeedUnit, fixedUnit: Bool = false) -> SpeedKey {
            let clamped = bytesPerSec.isFinite ? max(0, bytesPerSec) : 0
            if fixedUnit {
                switch unit {
                case .bytes:
                    let mb = clamped / (1024.0 * 1024.0)
                    if mb >= 100 {
                        return SpeedKey(tier: 20, scaledValue: safeRoundedInt(mb))
                    } else if mb >= 10 {
                        return SpeedKey(tier: 21, scaledValue: safeRoundedInt(mb * 10.0))
                    } else {
                        return SpeedKey(tier: 22, scaledValue: safeRoundedInt(mb * 100.0))
                    }
                case .bits:
                    let mb = (clamped * 8.0) / 1_000_000.0
                    if mb >= 100 {
                        return SpeedKey(tier: 23, scaledValue: safeRoundedInt(mb))
                    } else if mb >= 10 {
                        return SpeedKey(tier: 24, scaledValue: safeRoundedInt(mb * 10.0))
                    } else {
                        return SpeedKey(tier: 25, scaledValue: safeRoundedInt(mb * 100.0))
                    }
                }
            }
            switch unit {
            case .bytes:
                if clamped < 1024 {
                    return SpeedKey(tier: 0, scaledValue: safeRoundedInt(clamped))
                } else if clamped < 1024 * 1024 {
                    let kb = clamped / 1024.0
                    if kb >= 10 {
                        return SpeedKey(tier: 1, scaledValue: safeRoundedInt(kb))
                    } else {
                        return SpeedKey(tier: 2, scaledValue: safeRoundedInt(kb * 10.0))
                    }
                } else if clamped < 1024 * 1024 * 1024 {
                    let mb = clamped / (1024.0 * 1024.0)
                    if mb >= 100 {
                        return SpeedKey(tier: 3, scaledValue: safeRoundedInt(mb))
                    } else if mb >= 10 {
                        return SpeedKey(tier: 4, scaledValue: safeRoundedInt(mb * 10.0))
                    } else {
                        return SpeedKey(tier: 5, scaledValue: safeRoundedInt(mb * 100.0))
                    }
                } else {
                    let gb = clamped / (1024.0 * 1024.0 * 1024.0)
                    return SpeedKey(tier: 6, scaledValue: safeRoundedInt(gb * 100.0))
                }
            case .bits:
                let bits = clamped * 8.0
                if bits < 1000 {
                    return SpeedKey(tier: 10, scaledValue: safeRoundedInt(bits))
                } else if bits < 1_000_000 {
                    let kb = bits / 1000.0
                    if kb >= 10 {
                        return SpeedKey(tier: 11, scaledValue: safeRoundedInt(kb))
                    } else {
                        return SpeedKey(tier: 12, scaledValue: safeRoundedInt(kb * 10.0))
                    }
                } else if bits < 1_000_000_000 {
                    let mb = bits / 1_000_000.0
                    if mb >= 100 {
                        return SpeedKey(tier: 13, scaledValue: safeRoundedInt(mb))
                    } else if mb >= 10 {
                        return SpeedKey(tier: 14, scaledValue: safeRoundedInt(mb * 10.0))
                    } else {
                        return SpeedKey(tier: 15, scaledValue: safeRoundedInt(mb * 100.0))
                    }
                } else {
                    let gb = bits / 1_000_000_000.0
                    return SpeedKey(tier: 16, scaledValue: safeRoundedInt(gb * 100.0))
                }
            }
        }

        private static func safeRoundedInt(_ value: Double) -> Int {
            guard value.isFinite else { return 0 }
            let bounded = min(Double(Int.max / 2), max(0, value))
            return Int(bounded.rounded(.toNearestOrEven))
        }
    }

    public let config: MenuBarConfig
    public let networkSpeedUnit: NetworkSpeedUnit
    public let downSpeed: SpeedKey?
    public let upSpeed: SpeedKey?
    public let cpuPercent: Int?
    public let gpuPercent: Int?
    public let memoryPercent: Int?
    public let memoryPressure: MemoryPressureLevel?
    public let diskPercent: Int?
    public let powerTenthsWatts: Int?
    public let thermalState: ThermalPressureLevel?
    public let batteryPercent: Int?
    public let batteryIsCharging: Bool?
    public let sparklineGeneration: UInt64

    public init(
        config: MenuBarConfig,
        unit: NetworkSpeedUnit,
        network: NetworkMetrics,
        cpu: CPUMetrics,
        gpu: GPUMetrics,
        memory: MemoryMetrics,
        storage: StorageMetrics,
        powerThermal: PowerThermalMetrics = .empty,
        siliconEnergy: SiliconEnergyMetrics = .empty,
        sparklineGeneration: UInt64 = 0
    ) {
        self.config = config
        self.networkSpeedUnit = unit
        self.downSpeed =
            config.showNetwork ? SpeedKey.from(network.downloadBytesPerSec, unit: unit, fixedUnit: config.fixedNetworkUnit) : nil
        self.upSpeed = config.showNetwork ? SpeedKey.from(network.uploadBytesPerSec, unit: unit, fixedUnit: config.fixedNetworkUnit) : nil
        self.cpuPercent = config.showCPU ? Self.percentKey(cpu.totalUsage) : nil
        self.gpuPercent = config.showGPU ? Self.percentKey(gpu.deviceUtilization) : nil
        self.memoryPercent = config.showMemory ? Self.percentKey(memory.usagePercent) : nil
        self.memoryPressure = (config.showMemory && config.enableAlertColors) ? memory.pressure : nil
        if config.showDisk {
            self.diskPercent = storage.rootVolume.map { Self.percentKey($0.usagePercent) } ?? -1
        } else {
            self.diskPercent = nil
        }
        if config.showPower {
            let watts = powerThermal.systemPowerWatts ?? (siliconEnergy.isAvailable ? siliconEnergy.totalPackagePowerWatts : nil)
            if let w = watts, w.isFinite {
                self.powerTenthsWatts = Int((max(0, w) * 10.0).rounded(.toNearestOrEven))
            } else {
                self.powerTenthsWatts = -1
            }
            self.thermalState = config.enableAlertColors ? powerThermal.thermalState : nil
        } else {
            self.powerTenthsWatts = nil
            self.thermalState = nil
        }
        if config.showBattery {
            self.batteryPercent = powerThermal.hasBattery ? Self.percentKey(powerThermal.chargePercent) : -1
            self.batteryIsCharging = config.enableAlertColors ? powerThermal.isCharging : nil
        } else {
            self.batteryPercent = nil
            self.batteryIsCharging = nil
        }
        let hasSparkline = config.enabledOrderedMetrics.contains { config.style(for: $0) == .sparkline }
        self.sparklineGeneration = hasSparkline ? sparklineGeneration : 0
    }

    private static func percentKey(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let clamped = min(100, max(0, value))
        return Int(clamped.rounded(.toNearestOrEven))
    }
}

@MainActor
@Observable
public final class AppState {
    private struct PendingObservations: OptionSet {
        let rawValue: UInt32
        static let network = PendingObservations(rawValue: 1 << 0)
        static let networkHistory = PendingObservations(rawValue: 1 << 1)
        static let cpu = PendingObservations(rawValue: 1 << 2)
        static let cpuHistory = PendingObservations(rawValue: 1 << 3)
        static let gpu = PendingObservations(rawValue: 1 << 4)
        static let gpuHistory = PendingObservations(rawValue: 1 << 5)
        static let memory = PendingObservations(rawValue: 1 << 6)
        static let memoryHistory = PendingObservations(rawValue: 1 << 7)
        static let storage = PendingObservations(rawValue: 1 << 8)
        static let diskHistory = PendingObservations(rawValue: 1 << 9)
        static let topCPUProcesses = PendingObservations(rawValue: 1 << 10)
        static let topMemoryProcesses = PendingObservations(rawValue: 1 << 11)
        static let powerThermal = PendingObservations(rawValue: 1 << 12)
        static let powerHistory = PendingObservations(rawValue: 1 << 13)
        static let siliconEnergy = PendingObservations(rawValue: 1 << 14)
        static let aneHistory = PendingObservations(rawValue: 1 << 15)
    }

    // MARK: - Almacenamiento interno (evita mutaciones @Observable en reposo cuando !isExpandedUIActive)
    @ObservationIgnored private var _network: NetworkMetrics = .empty
    @ObservationIgnored private var _cpu: CPUMetrics = .empty
    @ObservationIgnored private var _gpu: GPUMetrics = .empty
    @ObservationIgnored private var _memory: MemoryMetrics = .empty
    @ObservationIgnored private var _storage: StorageMetrics = .empty
    @ObservationIgnored private var _powerThermal: PowerThermalMetrics = .empty
    @ObservationIgnored private var _siliconEnergy: SiliconEnergyMetrics = .empty
    @ObservationIgnored private var _topCPUProcesses: [ProcessSample] = []
    @ObservationIgnored private var _topMemoryProcesses: [ProcessSample] = []

    @ObservationIgnored private var _networkDownloadHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _networkUploadHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _cpuHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _gpuHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _memoryHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _diskReadHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _diskWriteHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _powerWattsHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _socTempHistory = MetricHistoryBuffer()
    @ObservationIgnored private var _anePowerHistory = MetricHistoryBuffer()
    @ObservationIgnored private var historyGeneration: UInt64 = 0
    @ObservationIgnored private var pendingObservations: PendingObservations = []
    @ObservationIgnored private var lastMenuBarSnapshot: MenuBarDisplaySnapshot?

    // MARK: - Métricas actuales
    public var network: NetworkMetrics {
        get {
            access(keyPath: \.network)
            return _network
        }
        set {
            guard _network != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.network) { _network = newValue }
            } else {
                _network = newValue
                pendingObservations.insert(.network)
            }
        }
    }

    public var cpu: CPUMetrics {
        get {
            access(keyPath: \.cpu)
            return _cpu
        }
        set {
            guard _cpu != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.cpu) { _cpu = newValue }
            } else {
                _cpu = newValue
                pendingObservations.insert(.cpu)
            }
        }
    }

    public var gpu: GPUMetrics {
        get {
            access(keyPath: \.gpu)
            return _gpu
        }
        set {
            guard _gpu != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.gpu) { _gpu = newValue }
            } else {
                _gpu = newValue
                pendingObservations.insert(.gpu)
            }
        }
    }

    public var memory: MemoryMetrics {
        get {
            access(keyPath: \.memory)
            return _memory
        }
        set {
            guard _memory != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.memory) { _memory = newValue }
            } else {
                _memory = newValue
                pendingObservations.insert(.memory)
            }
        }
    }

    public var storage: StorageMetrics {
        get {
            access(keyPath: \.storage)
            return _storage
        }
        set {
            guard _storage != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.storage) { _storage = newValue }
            } else {
                _storage = newValue
                pendingObservations.insert(.storage)
            }
        }
    }

    public var powerThermal: PowerThermalMetrics {
        get {
            access(keyPath: \.powerThermal)
            return _powerThermal
        }
        set {
            guard _powerThermal != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.powerThermal) { _powerThermal = newValue }
            } else {
                _powerThermal = newValue
                pendingObservations.insert(.powerThermal)
            }
        }
    }

    public var siliconEnergy: SiliconEnergyMetrics {
        get {
            access(keyPath: \.siliconEnergy)
            return _siliconEnergy
        }
        set {
            guard _siliconEnergy != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.siliconEnergy) { _siliconEnergy = newValue }
            } else {
                _siliconEnergy = newValue
                pendingObservations.insert(.siliconEnergy)
            }
        }
    }

    public var effectiveSystemPowerWatts: Double? {
        if let watts = powerThermal.systemPowerWatts {
            return watts
        }
        if siliconEnergy.isAvailable && siliconEnergy.totalPackagePowerWatts > 0 {
            return siliconEnergy.totalPackagePowerWatts
        }
        return nil
    }

    public var topCPUProcesses: [ProcessSample] {
        get {
            access(keyPath: \.topCPUProcesses)
            return _topCPUProcesses
        }
        set {
            guard _topCPUProcesses != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.topCPUProcesses) { _topCPUProcesses = newValue }
            } else {
                _topCPUProcesses = newValue
                pendingObservations.insert(.topCPUProcesses)
            }
        }
    }

    public var topMemoryProcesses: [ProcessSample] {
        get {
            access(keyPath: \.topMemoryProcesses)
            return _topMemoryProcesses
        }
        set {
            guard _topMemoryProcesses != newValue else { return }
            if isExpandedUIActive {
                withMutation(keyPath: \.topMemoryProcesses) { _topMemoryProcesses = newValue }
            } else {
                _topMemoryProcesses = newValue
                pendingObservations.insert(.topMemoryProcesses)
            }
        }
    }

    // MARK: - Historial (1 min a 1 Hz + 1 hora agregada cada 15 s)
    public var networkDownloadHistory: RingBuffer<Double> {
        access(keyPath: \.networkDownloadHistory)
        return _networkDownloadHistory.fine
    }

    public var networkUploadHistory: RingBuffer<Double> {
        access(keyPath: \.networkUploadHistory)
        return _networkUploadHistory.fine
    }

    public var cpuHistory: RingBuffer<Double> {
        get {
            access(keyPath: \.cpuHistory)
            return _cpuHistory.fine
        }
        set {
            if isExpandedUIActive {
                withMutation(keyPath: \.cpuHistory) { _cpuHistory.replaceFine(newValue) }
            } else {
                _cpuHistory.replaceFine(newValue)
                pendingObservations.insert(.cpuHistory)
            }
        }
    }

    public var gpuHistory: RingBuffer<Double> {
        access(keyPath: \.gpuHistory)
        return _gpuHistory.fine
    }

    public var memoryHistory: RingBuffer<Double> {
        access(keyPath: \.memoryHistory)
        return _memoryHistory.fine
    }

    public var diskReadHistory: RingBuffer<Double> {
        access(keyPath: \.diskReadHistory)
        return _diskReadHistory.fine
    }

    public var diskWriteHistory: RingBuffer<Double> {
        access(keyPath: \.diskWriteHistory)
        return _diskWriteHistory.fine
    }

    public var powerWattsHistory: RingBuffer<Double> {
        access(keyPath: \.powerWattsHistory)
        return _powerWattsHistory.fine
    }

    public var socTempHistory: RingBuffer<Double> {
        access(keyPath: \.socTempHistory)
        return _socTempHistory.fine
    }

    public var anePowerHistory: RingBuffer<Double> {
        access(keyPath: \.anePowerHistory)
        return _anePowerHistory.fine
    }

    public func networkDownloadValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.networkDownloadHistory)
        return _networkDownloadHistory.values(for: window)
    }

    public func networkUploadValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.networkUploadHistory)
        return _networkUploadHistory.values(for: window)
    }

    public func cpuValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.cpuHistory)
        return _cpuHistory.values(for: window)
    }

    public func gpuValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.gpuHistory)
        return _gpuHistory.values(for: window)
    }

    public func memoryValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.memoryHistory)
        return _memoryHistory.values(for: window)
    }

    public func diskReadValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.diskReadHistory)
        return _diskReadHistory.values(for: window)
    }

    public func diskWriteValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.diskWriteHistory)
        return _diskWriteHistory.values(for: window)
    }

    public func powerWattsValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.powerWattsHistory)
        return _powerWattsHistory.values(for: window)
    }

    public func socTempValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.socTempHistory)
        return _socTempHistory.values(for: window)
    }

    public func anePowerValues(for window: HistoryWindow) -> [Double] {
        access(keyPath: \.anePowerHistory)
        return _anePowerHistory.values(for: window)
    }

    // MARK: - Configuración de barra de menú
    public var menuBarConfig: MenuBarConfig {
        didSet { saveMenuBarConfig() }
    }

    public var networkSpeedUnit: NetworkSpeedUnit {
        didSet {
            guard networkSpeedUnit != oldValue else { return }
            defaults.set(networkSpeedUnit.rawValue, forKey: DefaultsKey.networkSpeedUnit)
            notifyMenuBarIfNeeded(force: true)
        }
    }

    // MARK: - Visibilidad y energía para ahorro inteligente
    @ObservationIgnored public var isPopoverVisible: Bool = false {
        didSet {
            guard isPopoverVisible != oldValue else { return }
            syncSamplingPlan()
            tvRemote.setExpandedUIActive(isExpandedUIActive)
            if isPopoverVisible {
                flushPendingObservationsIfNeeded()
                launchAtLogin.refresh()
                triggerImmediateSample(forceVolumeRefresh: true)
            }
        }
    }

    @ObservationIgnored public var isDetailWindowVisible: Bool = false {
        didSet {
            guard isDetailWindowVisible != oldValue else { return }
            syncSamplingPlan()
            syncNetworkDiagnosticsLoop()
            tvRemote.setExpandedUIActive(isExpandedUIActive)
            if isDetailWindowVisible {
                flushPendingObservationsIfNeeded()
                networkUsageSummary = networkUsageStore.summary()
                triggerImmediateSample(forceVolumeRefresh: true)
            }
        }
    }

    @ObservationIgnored public var needsProcessSampling: Bool = false {
        didSet {
            guard needsProcessSampling != oldValue else { return }
            syncSamplingPlan()
            if needsProcessSampling && isDetailWindowVisible {
                triggerImmediateSample(forceVolumeRefresh: false)
            }
        }
    }

    public var isFloatingHUDVisible: Bool = false {
        didSet {
            guard isFloatingHUDVisible != oldValue else { return }
            syncSamplingPlan()
            if isFloatingHUDVisible {
                flushPendingObservationsIfNeeded()
                triggerImmediateSample(forceVolumeRefresh: false)
            }
        }
    }

    @ObservationIgnored private var isScreenAsleep: Bool = false
    @ObservationIgnored private var isSystemAsleep: Bool = false
    @ObservationIgnored private var isSessionInactive: Bool = false

    public var isExpandedUIActive: Bool {
        isPopoverVisible || isDetailWindowVisible || isFloatingHUDVisible
    }

    public var isSamplingSuspended: Bool {
        isScreenAsleep || isSystemAsleep || isSessionInactive
    }

    public var isTimerActive: Bool {
        coordinator.isTimerActive
    }

    // MARK: - Escáner de carpetas grandes y almacenamiento 2.0
    public var isScanning: Bool = false
    public var drillingDownURL: URL?
    public var scanProgress: DiskScanProgress?
    public var scanResult: DiskScanResult?
    public var scanError: String?
    public var nvmeSMARTDevices: [NVMeSMARTHealth] = []
    public var cleanupPresets: [CleanupPresetItem] = []
    public var isAnalyzingPresets: Bool = false
    public var presetsError: String?

    // MARK: - Diagnóstico de red, acumulado histórico y procesos opt-in
    public var networkDiagnostics: NetworkDiagnosticsSnapshot = .empty
    public var networkUsageSummary: NetworkUsageSummary = .empty
    public var publicIPState: PublicIPState = .idle

    public var latencyDNSTarget: String {
        didSet {
            guard latencyDNSTarget != oldValue else { return }
            let cleaned = latencyDNSTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = cleaned.isEmpty ? NetworkDiagnosticsMonitor.defaultDNSTarget : cleaned
            if value != latencyDNSTarget {
                latencyDNSTarget = value
                return
            }
            defaults.set(value, forKey: DefaultsKey.latencyDNSTarget)
            networkDiagnosticsMonitor.resetTrackers()
            if needsNetworkDiagnostics && isDetailWindowVisible {
                restartNetworkDiagnosticsLoop()
            }
        }
    }

    public var allowProcessTermination: Bool {
        didSet {
            guard allowProcessTermination != oldValue else { return }
            defaults.set(allowProcessTermination, forKey: DefaultsKey.allowProcessTermination)
        }
    }

    @ObservationIgnored public var needsNetworkDiagnostics: Bool = false {
        didSet {
            guard needsNetworkDiagnostics != oldValue else { return }
            syncNetworkDiagnosticsLoop()
        }
    }

    // MARK: - Inicio automático, actualizaciones, alertas, idioma, atajo global y control remoto TV
    public let launchAtLogin: LaunchAtLoginController
    public let updater: UpdateController
    public let tvRemote: TVRemoteController
    public let alerts: AlertController

    public var appLanguage: AppLanguage {
        didSet {
            guard appLanguage != oldValue else { return }
            defaults.set(appLanguage.rawValue, forKey: DefaultsKey.appLanguage)
            L10n.setLanguage(appLanguage)
            localizationRevision &+= 1
            onLanguageChanged?()
            notifyMenuBarIfNeeded(force: true)
        }
    }

    public private(set) var localizationRevision: UInt64 = 0

    public var globalHotkeyConfig: GlobalHotkeyConfig {
        didSet {
            guard globalHotkeyConfig != oldValue else { return }
            if let data = try? JSONEncoder().encode(globalHotkeyConfig) {
                defaults.set(data, forKey: DefaultsKey.globalHotkey)
            }
            onGlobalHotkeyChanged?(globalHotkeyConfig)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let snapshotStore: SystemSnapshotStore
    @ObservationIgnored private var lastWidgetSnapshotWrite: Date?

    // MARK: - Callbacks para NSStatusItem, atajo global e idioma sin polling extra
    @ObservationIgnored public var onMenuBarNeedsUpdate: (() -> Void)?
    @ObservationIgnored public var onGlobalHotkeyChanged: ((GlobalHotkeyConfig) -> Void)?
    @ObservationIgnored public var onLanguageChanged: (() -> Void)?

    // MARK: - Motores privados
    private let networkMonitor = NetworkMonitor()
    private let networkDiagnosticsMonitor = NetworkDiagnosticsMonitor()
    private let networkUsageStore: NetworkUsageStore
    private let cpuMonitor = CPUMonitor()
    private let gpuMonitor = GPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let processMonitor = ProcessMonitor()
    private let storageMonitor = StorageMonitor()
    private let nvmeSMARTMonitor = NVMeSMARTMonitor()
    private let powerThermalMonitor = PowerThermalMonitor()
    private let siliconEnergyMonitor = SiliconEnergyMonitor()
    private let diskScanner = DiskScanner()

    private let samplingQueue = DispatchQueue(label: "com.macpulse.sampler", qos: .utility)
    private let coordinator = SamplerCoordinator()
    private var scanTask: Task<Void, Never>?
    private var drillDownTask: Task<Void, Never>?
    private var presetsTask: Task<Void, Never>?
    private var networkDiagnosticsTask: Task<Void, Never>?
    private var publicIPTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private let workspaceNotificationCenter = NSWorkspace.shared.notificationCenter

    private struct SamplingPlan: Sendable, Equatable {
        var expanded: Bool
        var needsProcesses: Bool
        var config: MenuBarConfig
        var suspended: Bool
        var alertConfig: AlertConfig = AlertConfig()

        var alertsActive: Bool {
            alertConfig.isEnabled && alertConfig.hasAnyRuleEnabled
        }

        var hasAnyWork: Bool {
            !suspended && (expanded || config.hasAnyEnabled || alertsActive)
        }
    }

    private final class SamplerCoordinator: @unchecked Sendable {
        private let lock = NSLock()
        private var plan = SamplingPlan(expanded: false, needsProcesses: false, config: MenuBarConfig(), suspended: false)
        private var timer: DispatchSourceTimer?
        private var isTimerResumed = false
        private var isRunning = false
        private var isSamplingInFlight = false
        private var pendingImmediateSample = false
        private var pendingForceVolumeRefresh = false
        private var tickCount: Int = 0
        private var hasProcessSnapshot = false

        var isTimerActive: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isTimerResumed
        }

        var isRunningState: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isRunning
        }

        func updatePlan(_ newPlan: SamplingPlan) {
            lock.lock()
            plan = newPlan
            let shouldBeActive = isRunning && newPlan.hasAnyWork
            if let timer {
                if shouldBeActive && !isTimerResumed {
                    // Reprogramar a +1 s antes de reanudar evita que un timer vencido tras suspensión/reposo
                    // dispare de inmediato y colisione con el refresco inmediato de despertar o apertura de UI.
                    timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(150))
                    timer.resume()
                    isTimerResumed = true
                } else if !shouldBeActive && isTimerResumed {
                    timer.suspend()
                    isTimerResumed = false
                }
            }
            lock.unlock()
        }

        func markProcessSnapshotLoaded(_ loaded: Bool) {
            lock.lock()
            hasProcessSnapshot = loaded
            lock.unlock()
        }

        func currentPlan() -> SamplingPlan {
            lock.lock()
            defer { lock.unlock() }
            return plan
        }

        func beginSampling() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if isSamplingInFlight { return false }
            isSamplingInFlight = true
            return true
        }

        func beginOrQueueImmediateSample(forceVolumeRefresh: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if isSamplingInFlight {
                pendingImmediateSample = true
                pendingForceVolumeRefresh = pendingForceVolumeRefresh || forceVolumeRefresh
                return false
            }
            isSamplingInFlight = true
            rescheduleTimerLocked()
            return true
        }

        func finishSampleAndTakePendingImmediate() -> (plan: SamplingPlan, forceVolumeRefresh: Bool)? {
            lock.lock()
            defer { lock.unlock() }
            if pendingImmediateSample && plan.hasAnyWork {
                let forceVolume = pendingForceVolumeRefresh
                pendingImmediateSample = false
                pendingForceVolumeRefresh = false
                rescheduleTimerLocked()
                return (plan, forceVolume)
            }
            pendingImmediateSample = false
            pendingForceVolumeRefresh = false
            isSamplingInFlight = false
            return nil
        }

        func cancelInFlight() {
            lock.lock()
            pendingImmediateSample = false
            pendingForceVolumeRefresh = false
            isSamplingInFlight = false
            lock.unlock()
        }

        private func rescheduleTimerLocked() {
            if let timer, isTimerResumed {
                timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(150))
            }
        }

        func nextTickInfo() -> (plan: SamplingPlan, tick: Int, needsProcessBootstrap: Bool) {
            lock.lock()
            defer { lock.unlock() }
            tickCount &+= 1
            return (plan, tickCount, !hasProcessSnapshot)
        }

        func start(on queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard timer == nil else { return }
            isRunning = true

            let source = DispatchSource.makeTimerSource(flags: [], queue: queue)
            // Leeway de 150 ms permite timer coalescing en macOS para reducir wakeups de CPU
            source.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(150))
            source.setEventHandler(handler: handler)
            timer = source

            if plan.hasAnyWork {
                source.resume()
                isTimerResumed = true
            }
        }

        func stop() {
            lock.lock()
            let existing = timer
            let resumed = isTimerResumed
            timer = nil
            isTimerResumed = false
            isRunning = false
            pendingImmediateSample = false
            pendingForceVolumeRefresh = false
            lock.unlock()

            if let existing {
                if !resumed {
                    existing.resume()
                }
                existing.cancel()
            }
        }
    }

    private enum DefaultsKey {
        static let showNetwork = "macpulse.menubar.showNetwork"
        static let showCPU = "macpulse.menubar.showCPU"
        static let showGPU = "macpulse.menubar.showGPU"
        static let showMemory = "macpulse.menubar.showMemory"
        static let showDisk = "macpulse.menubar.showDisk"
        static let showPower = "macpulse.menubar.showPower"
        static let showBattery = "macpulse.menubar.showBattery"
        static let order = "macpulse.menubar.order"
        static let styles = "macpulse.menubar.styles"
        static let fixedNetworkUnit = "macpulse.menubar.fixedNetworkUnit"
        static let networkDisplayMode = "macpulse.menubar.networkDisplayMode"
        static let enableAlertColors = "macpulse.menubar.enableAlertColors"
        static let networkSpeedUnit = "macpulse.network.speedUnit"
        static let latencyDNSTarget = "macpulse.network.latencyDNSTarget"
        static let allowProcessTermination = "macpulse.processes.allowTermination"
        static let appLanguage = "macpulse.app.language"
        static let globalHotkey = "macpulse.app.globalHotkey.v1"
    }

    public init(
        defaults: UserDefaults = .standard,
        networkUsageStorageURL: URL? = nil,
        snapshotStorageURL: URL? = nil,
        alertDeliverer: AlertNotificationDelivering = UserNotificationDeliverer()
    ) {
        self.defaults = defaults
        self.networkUsageStore = NetworkUsageStore(storageURL: networkUsageStorageURL)
        self.snapshotStore = SystemSnapshotStore(storageURL: snapshotStorageURL)
        self.launchAtLogin = LaunchAtLoginController()
        self.updater = UpdateController(defaults: defaults)
        self.tvRemote = TVRemoteController(defaults: defaults)
        self.alerts = AlertController(defaults: defaults, deliverer: alertDeliverer)
        let savedLanguage = defaults.string(forKey: DefaultsKey.appLanguage).flatMap(AppLanguage.init(rawValue:)) ?? .system
        self.appLanguage = savedLanguage
        L10n.setLanguage(savedLanguage)
        if let hotkeyData = defaults.data(forKey: DefaultsKey.globalHotkey),
            let decodedHotkey = try? JSONDecoder().decode(GlobalHotkeyConfig.self, from: hotkeyData)
        {
            self.globalHotkeyConfig = decodedHotkey
        } else {
            self.globalHotkeyConfig = .defaultShortcut
        }
        self.menuBarConfig = Self.loadMenuBarConfig(from: defaults)
        self.networkSpeedUnit = Self.loadNetworkSpeedUnit(from: defaults)
        let savedDNS = defaults.string(forKey: DefaultsKey.latencyDNSTarget)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.latencyDNSTarget = (savedDNS?.isEmpty == false) ? savedDNS! : NetworkDiagnosticsMonitor.defaultDNSTarget
        self.allowProcessTermination = defaults.bool(forKey: DefaultsKey.allowProcessTermination)
        self.networkUsageSummary = self.networkUsageStore.summary()
        self.cleanupPresets = StorageCleanupPresets.defaultPresets()
        self.alerts.onConfigChanged = { [weak self] _ in
            self?.syncSamplingPlan()
        }
        observeWorkspaceEvents()
        syncSamplingPlan()
    }

    deinit {
        coordinator.stop()
        for observer in workspaceObservers {
            workspaceNotificationCenter.removeObserver(observer)
        }
    }

    public func handleSystemPowerEvent(_ event: SystemPowerEvent) {
        let wasSuspended = isSamplingSuspended
        switch event {
        case .screensDidSleep:
            isScreenAsleep = true
        case .screensDidWake:
            isScreenAsleep = false
        case .willSleep:
            isSystemAsleep = true
        case .didWake:
            isSystemAsleep = false
        case .sessionDidResignActive:
            isSessionInactive = true
        case .sessionDidBecomeActive:
            isSessionInactive = false
        }

        let isNowSuspended = isSamplingSuspended
        guard isNowSuspended != wasSuspended else { return }

        syncSamplingPlan()
        syncNetworkDiagnosticsLoop()
        tvRemote.setSystemSuspended(isNowSuspended)
        if !isNowSuspended {
            siliconEnergyMonitor.resetBaseline()
        }
        if !isNowSuspended, coordinator.isRunningState, isExpandedUIActive || menuBarConfig.hasAnyEnabled {
            triggerImmediateSample(forceVolumeRefresh: true)
        }
    }

    public func start() {
        observeWorkspaceEvents()
        syncSamplingPlan()
        // Primera lectura rápida inicial para poblar la barra de menú inmediatamente
        triggerImmediateSample(forceVolumeRefresh: false)

        let netMon = networkMonitor
        let netStore = networkUsageStore
        let cpuMon = cpuMonitor
        let gpuMon = gpuMonitor
        let memMon = memoryMonitor
        let procMon = processMonitor
        let stoMon = storageMonitor
        let pwrMon = powerThermalMonitor
        let silMon = siliconEnergyMonitor
        let coord = coordinator

        coord.start(on: samplingQueue) { [weak self] in
            guard coord.beginSampling() else { return }

            let info = coord.nextTickInfo()
            let plan = info.plan
            guard plan.hasAnyWork else {
                Self.drainPendingImmediateSamples(
                    target: self,
                    networkMonitor: netMon,
                    networkUsageStore: netStore,
                    cpuMonitor: cpuMon,
                    gpuMonitor: gpuMon,
                    memoryMonitor: memMon,
                    processMonitor: procMon,
                    storageMonitor: stoMon,
                    powerThermalMonitor: pwrMon,
                    siliconEnergyMonitor: silMon,
                    coord: coord
                )
                return
            }

            let expanded = plan.expanded
            let config = plan.config
            let alertCfg = plan.alertConfig
            let alertsOn = plan.alertsActive

            let needNetwork = expanded || config.showNetwork
            let needCPU = expanded || config.showCPU || (alertsOn && alertCfg.cpuEnabled)
            let needGPU = expanded || config.showGPU
            let needMemory = expanded || config.showMemory || (alertsOn && alertCfg.memoryEnabled)
            // Con UI cerrado, actualizar disco solo cada 30 s (statfs) en vez de cada 1 s
            let needStorage = expanded || ((config.showDisk || (alertsOn && alertCfg.diskEnabled)) && (info.tick % 30 == 0))
            let needProcesses = expanded && plan.needsProcesses && (info.tick % 2 == 0 || info.needsProcessBootstrap)
            let needPowerThermal =
                expanded || config.showPower || config.showBattery
                || (alertsOn && (alertCfg.thermalEnabled || alertCfg.batteryEnabled))
            let needSiliconEnergy = expanded || config.showPower

            if needNetwork || needCPU || needGPU || needMemory || needStorage || needProcesses || needPowerThermal || needSiliconEnergy {
                let payload = Self.collectSample(
                    networkMonitor: netMon,
                    networkUsageStore: netStore,
                    cpuMonitor: cpuMon,
                    gpuMonitor: gpuMon,
                    memoryMonitor: memMon,
                    processMonitor: procMon,
                    storageMonitor: stoMon,
                    powerThermalMonitor: pwrMon,
                    siliconEnergyMonitor: silMon,
                    needNetwork: needNetwork,
                    needCPU: needCPU,
                    needGPU: needGPU,
                    needMemory: needMemory,
                    needStorage: needStorage,
                    needProcesses: needProcesses,
                    needPowerThermal: needPowerThermal,
                    needSiliconEnergy: needSiliconEnergy,
                    expanded: expanded,
                    forceVolumeRefresh: false,
                    appendHistory: true
                )

                if payload.processes != nil {
                    coord.markProcessSnapshotLoaded(true)
                }

                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.apply(payload)
                    }
                }
            }

            Self.drainPendingImmediateSamples(
                target: self,
                networkMonitor: netMon,
                networkUsageStore: netStore,
                cpuMonitor: cpuMon,
                gpuMonitor: gpuMon,
                memoryMonitor: memMon,
                processMonitor: procMon,
                storageMonitor: stoMon,
                powerThermalMonitor: pwrMon,
                siliconEnergyMonitor: silMon,
                coord: coord
            )
        }
    }

    public func stop() {
        tvRemote.stop()
        coordinator.stop()
        scanTask?.cancel()
        scanTask = nil
        drillDownTask?.cancel()
        drillDownTask = nil
        drillingDownURL = nil
        presetsTask?.cancel()
        presetsTask = nil
        isAnalyzingPresets = false
        networkDiagnosticsTask?.cancel()
        networkDiagnosticsTask = nil
        publicIPTask?.cancel()
        publicIPTask = nil
        networkUsageStore.flush()
        removeWorkspaceObservers()
    }

    public func resetNetworkSession() {
        networkMonitor.resetSessionTotals()
        triggerImmediateSample(forceVolumeRefresh: false)
    }

    // MARK: - Diagnóstico de red, IP pública opt-in y acumulado histórico

    public func fetchPublicIP() {
        publicIPTask?.cancel()
        publicIPState = .loading
        publicIPTask = Task { [weak self] in
            do {
                let ip = try await NetworkDiagnosticsMonitor.fetchPublicIP()
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.publicIPState = .loaded(ip)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.publicIPState = .failed("No se pudo consultar la IP pública.")
                }
            }
        }
    }

    public func clearPublicIP() {
        publicIPTask?.cancel()
        publicIPTask = nil
        publicIPState = .idle
    }

    public func resetNetworkUsageHistory() {
        networkUsageStore.reset()
        networkUsageSummary = networkUsageStore.summary()
    }

    public func copyToClipboard(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    private func syncNetworkDiagnosticsLoop() {
        if needsNetworkDiagnostics && isDetailWindowVisible && !isSamplingSuspended {
            if networkDiagnosticsTask == nil {
                restartNetworkDiagnosticsLoop()
            }
        } else {
            networkDiagnosticsTask?.cancel()
            networkDiagnosticsTask = nil
        }
    }

    private func restartNetworkDiagnosticsLoop() {
        networkDiagnosticsTask?.cancel()
        let monitor = networkDiagnosticsMonitor
        networkDiagnosticsTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let targetDNS = self.latencyDNSTarget
                let snapshot = await monitor.sampleDiagnostics(dnsTarget: targetDNS)
                guard !Task.isCancelled else { return }
                self.networkDiagnostics = snapshot
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: - Acciones seguras sobre procesos (opt-in)

    @discardableResult
    public func terminateProcess(pid: Int32, signal: ProcessTerminationSignal) -> Result<Void, ProcessActionError> {
        guard allowProcessTermination else {
            return .failure(.permissionDenied)
        }
        let result = ProcessActions.sendSignal(signal, to: pid)
        if case .success = result {
            triggerImmediateSample(forceVolumeRefresh: false)
        }
        return result
    }

    // MARK: - Salud NVMe SMART y presets de limpieza (bajo demanda)

    public func refreshNVMeSMART(force: Bool = false) {
        let monitor = nvmeSMARTMonitor
        samplingQueue.async { [weak self] in
            let devices = monitor.sample(force: force)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.nvmeSMARTDevices = devices
                }
            }
        }
    }

    public func analyzeCleanupPresets() {
        presetsTask?.cancel()
        isAnalyzingPresets = true
        presetsError = nil
        let initial = StorageCleanupPresets.defaultPresets()
        cleanupPresets = initial
        let scanner = diskScanner
        presetsTask = Task { [weak self] in
            do {
                let analyzed = try await StorageCleanupPresets.analyzePresets(initial, using: scanner)
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.cleanupPresets = analyzed
                    self.isAnalyzingPresets = false
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    self?.isAnalyzingPresets = false
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isAnalyzingPresets = false
                    self?.presetsError = error.localizedDescription
                }
            }
        }
    }

    public func cancelCleanupPresetsAnalysis() {
        presetsTask?.cancel()
        presetsTask = nil
        isAnalyzingPresets = false
    }

    @discardableResult
    public func emptyUserTrash() throws -> Int {
        let removed = try StorageCleanupPresets.emptyTrash()
        if let idx = cleanupPresets.firstIndex(where: { $0.isTrash }) {
            cleanupPresets[idx].sizeBytes = 0
            cleanupPresets[idx].itemCount = 0
        }
        triggerImmediateSample(forceVolumeRefresh: true)
        return removed
    }

    public func refreshVolumesNow() {
        storageMonitor.invalidateBlockDriverCache()
        triggerImmediateSample(forceVolumeRefresh: true)
    }

    public func ejectVolume(_ volume: VolumeSnapshot) -> Bool {
        guard volume.isRemovable, !volume.isRoot else { return false }
        let url = URL(fileURLWithPath: volume.mountPath)
        storageMonitor.invalidateBlockDriverCache()
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            triggerImmediateSample(forceVolumeRefresh: true)
            return true
        } catch {
            return false
        }
    }

    public func openInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openVolumeInFinder(_ volume: VolumeSnapshot) {
        NSWorkspace.shared.open(URL(fileURLWithPath: volume.mountPath))
    }

    // MARK: - Escáner de carpetas grandes

    public func startDiskScan(at url: URL) {
        scanTask?.cancel()
        drillDownTask?.cancel()
        drillDownTask = nil
        drillingDownURL = nil
        isScanning = true
        scanError = nil
        scanProgress = DiskScanProgress(
            currentPath: url.path,
            scannedItems: 0,
            scannedBytes: 0,
            skippedProtectedCount: 0
        )

        let scanner = diskScanner
        scanTask = Task { [weak self] in
            let weakSelf = self
            do {
                let result = try await scanner.scan(rootURL: url) { progress in
                    Task { @MainActor in
                        guard let appState = weakSelf, appState.isScanning else { return }
                        appState.scanProgress = progress
                    }
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.scanResult = result
                    self.isScanning = false
                    self.scanProgress = nil
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.scanProgress = nil
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isScanning = false
                    self?.scanProgress = nil
                    self?.scanError = error.localizedDescription
                }
            }
        }
    }

    public func cancelDiskScan() {
        scanTask?.cancel()
        scanTask = nil
        drillDownTask?.cancel()
        drillDownTask = nil
        drillingDownURL = nil
        isScanning = false
        scanProgress = nil
    }

    public func drillDownScannedDirectory(at url: URL) {
        drillDownTask?.cancel()
        drillingDownURL = url
        let scanner = diskScanner
        drillDownTask = Task { [weak self] in
            do {
                let subResult = try await scanner.scan(rootURL: url) { _ in }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    if var currentResult = self.scanResult {
                        var updatedRoot = currentResult.root
                        if updatedRoot.replaceSubtree(at: url, with: subResult.root) {
                            currentResult = DiskScanResult(
                                root: updatedRoot,
                                scannedItems: currentResult.scannedItems,
                                skippedProtectedCount: currentResult.skippedProtectedCount,
                                durationSeconds: currentResult.durationSeconds
                            )
                            self.scanResult = currentResult
                        }
                    }
                    if self.drillingDownURL == url {
                        self.drillingDownURL = nil
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    if self?.drillingDownURL == url {
                        self?.drillingDownURL = nil
                    }
                }
            }
        }
    }

    public func trashScannedNode(_ node: DiskNode) throws {
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: node.url, resultingItemURL: &trashedURL)
        if let currentResult = scanResult {
            var updatedRoot = currentResult.root
            _ = updatedRoot.removeNode(at: node.url)
            scanResult = DiskScanResult(
                root: updatedRoot,
                scannedItems: currentResult.scannedItems,
                skippedProtectedCount: currentResult.skippedProtectedCount,
                durationSeconds: currentResult.durationSeconds
            )
        }
        triggerImmediateSample(forceVolumeRefresh: true)
    }

    // MARK: - Texto y alertas de la barra de menú

    public func alertSeverity(for metric: MenuBarMetric) -> MenuBarAlertSeverity {
        switch metric {
        case .network:
            return .none
        case .cpu:
            if _cpu.totalUsage >= 90 { return .critical }
            if _cpu.totalUsage >= 75 { return .warning }
            return .none
        case .gpu:
            if _gpu.deviceUtilization >= 90 { return .critical }
            if _gpu.deviceUtilization >= 80 { return .warning }
            return .none
        case .memory:
            switch _memory.pressure {
            case .critical: return .critical
            case .warning: return .warning
            case .normal:
                return _memory.usagePercent >= 92 ? .critical : .none
            }
        case .disk:
            guard let root = _storage.rootVolume else { return .none }
            if root.usagePercent >= 92 { return .critical }
            if root.usagePercent >= 85 { return .warning }
            return .none
        case .power:
            switch _powerThermal.thermalState {
            case .critical: return .critical
            case .serious: return .warning
            case .nominal, .fair: return .none
            }
        case .battery:
            guard _powerThermal.hasBattery, !_powerThermal.isCharging else { return .none }
            if _powerThermal.chargePercent <= 10 { return .critical }
            if _powerThermal.chargePercent <= 20 { return .warning }
            return .none
        }
    }

    public var menuBarTitle: String? {
        let ordered = menuBarConfig.enabledOrderedMetrics
        guard !ordered.isEmpty else { return nil }
        var parts: [String] = []
        let fixed = menuBarConfig.fixedNetworkUnit
        for metric in ordered {
            switch metric {
            case .network:
                let down = Formatting.compactSpeed(_network.downloadBytesPerSec, unit: networkSpeedUnit, fixedUnit: fixed)
                let up = Formatting.compactSpeed(_network.uploadBytesPerSec, unit: networkSpeedUnit, fixedUnit: fixed)
                switch menuBarConfig.networkDisplayMode {
                case .both:
                    parts.append("↓\(down) ↑\(up)")
                case .hideArrows:
                    parts.append("\(down) \(up)")
                case .activeOnly:
                    let downActive = _network.downloadBytesPerSec >= 1
                    let upActive = _network.uploadBytesPerSec >= 1
                    if downActive && upActive {
                        parts.append("↓\(down) ↑\(up)")
                    } else if downActive {
                        parts.append("↓\(down)")
                    } else if upActive {
                        parts.append("↑\(up)")
                    } else {
                        parts.append("↓\(down)")
                    }
                }
            case .cpu:
                parts.append("CPU \(Formatting.percent(_cpu.totalUsage))")
            case .gpu:
                parts.append("GPU \(Formatting.percent(_gpu.deviceUtilization))")
            case .memory:
                parts.append("RAM \(Formatting.percent(_memory.usagePercent))")
            case .disk:
                if let root = _storage.rootVolume {
                    parts.append("SSD \(Formatting.percent(root.usagePercent))")
                }
            case .power:
                let watts = _powerThermal.systemPowerWatts ?? (_siliconEnergy.isAvailable ? _siliconEnergy.totalPackagePowerWatts : nil)
                if let watts {
                    parts.append(Formatting.compactWatts(watts))
                }
            case .battery:
                if _powerThermal.hasBattery {
                    parts.append("BAT \(Formatting.percent(_powerThermal.chargePercent))")
                } else {
                    parts.append("AC")
                }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    public func syncMenuBarAppearanceIfNeeded() {
        notifyMenuBarIfNeeded(force: false)
    }

    // MARK: - Informe de diagnóstico

    public func makeDiagnosticSnapshot() -> DiagnosticSnapshot {
        DiagnosticSnapshot(
            appVersion: updater.currentVersionString,
            network: _network,
            networkSpeedUnit: networkSpeedUnit,
            cpu: _cpu,
            gpu: _gpu,
            memory: _memory,
            storage: _storage,
            powerThermal: _powerThermal,
            siliconEnergy: _siliconEnergy,
            topCPUProcesses: _topCPUProcesses,
            topMemoryProcesses: _topMemoryProcesses
        )
    }

    public func generateDiagnosticReport(format: DiagnosticReportFormat) -> String {
        DiagnosticReportExporter.generate(format: format, snapshot: makeDiagnosticSnapshot())
    }

    public func copyDiagnosticReport(format: DiagnosticReportFormat) {
        let report = generateDiagnosticReport(format: format)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)
    }

    // MARK: - Muestreo inteligente

    private struct SamplePayload: Sendable {
        let network: NetworkMetrics?
        let cpu: CPUMetrics?
        let gpu: GPUMetrics?
        let memory: MemoryMetrics?
        let storage: StorageMetrics?
        let powerThermal: PowerThermalMetrics?
        let siliconEnergy: SiliconEnergyMetrics?
        let processes: (topCPU: [ProcessSample], topMemory: [ProcessSample])?
        let appendHistory: Bool
        let includedDiskIO: Bool
    }

    private func syncSamplingPlan() {
        coordinator.updatePlan(
            SamplingPlan(
                expanded: isExpandedUIActive,
                needsProcesses: needsProcessSampling,
                config: menuBarConfig,
                suspended: isSamplingSuspended,
                alertConfig: alerts.config
            ))
    }

    private func notifyMenuBarIfNeeded(force: Bool = false) {
        let snapshot = MenuBarDisplaySnapshot(
            config: menuBarConfig,
            unit: networkSpeedUnit,
            network: _network,
            cpu: _cpu,
            gpu: _gpu,
            memory: _memory,
            storage: _storage,
            powerThermal: _powerThermal,
            siliconEnergy: _siliconEnergy,
            sparklineGeneration: historyGeneration
        )
        if force || snapshot != lastMenuBarSnapshot {
            lastMenuBarSnapshot = snapshot
            onMenuBarNeedsUpdate?()
        }
    }

    private func flushPendingObservationsIfNeeded() {
        guard isExpandedUIActive, !pendingObservations.isEmpty else { return }
        let pending = pendingObservations
        pendingObservations = []

        if pending.contains(.network) {
            withMutation(keyPath: \.network) {}
        }
        if pending.contains(.networkHistory) {
            withMutation(keyPath: \.networkDownloadHistory) {}
            withMutation(keyPath: \.networkUploadHistory) {}
        }
        if pending.contains(.cpu) {
            withMutation(keyPath: \.cpu) {}
        }
        if pending.contains(.cpuHistory) {
            withMutation(keyPath: \.cpuHistory) {}
        }
        if pending.contains(.gpu) {
            withMutation(keyPath: \.gpu) {}
        }
        if pending.contains(.gpuHistory) {
            withMutation(keyPath: \.gpuHistory) {}
        }
        if pending.contains(.memory) {
            withMutation(keyPath: \.memory) {}
        }
        if pending.contains(.memoryHistory) {
            withMutation(keyPath: \.memoryHistory) {}
        }
        if pending.contains(.storage) {
            withMutation(keyPath: \.storage) {}
        }
        if pending.contains(.diskHistory) {
            withMutation(keyPath: \.diskReadHistory) {}
            withMutation(keyPath: \.diskWriteHistory) {}
        }
        if pending.contains(.powerThermal) {
            withMutation(keyPath: \.powerThermal) {}
        }
        if pending.contains(.powerHistory) {
            withMutation(keyPath: \.powerWattsHistory) {}
            withMutation(keyPath: \.socTempHistory) {}
        }
        if pending.contains(.siliconEnergy) {
            withMutation(keyPath: \.siliconEnergy) {}
        }
        if pending.contains(.aneHistory) {
            withMutation(keyPath: \.anePowerHistory) {}
        }
        if pending.contains(.topCPUProcesses) {
            withMutation(keyPath: \.topCPUProcesses) {}
        }
        if pending.contains(.topMemoryProcesses) {
            withMutation(keyPath: \.topMemoryProcesses) {}
        }
    }

    private nonisolated static func collectSample(
        networkMonitor: NetworkMonitor,
        networkUsageStore: NetworkUsageStore,
        cpuMonitor: CPUMonitor,
        gpuMonitor: GPUMonitor,
        memoryMonitor: MemoryMonitor,
        processMonitor: ProcessMonitor,
        storageMonitor: StorageMonitor,
        powerThermalMonitor: PowerThermalMonitor,
        siliconEnergyMonitor: SiliconEnergyMonitor,
        needNetwork: Bool,
        needCPU: Bool,
        needGPU: Bool,
        needMemory: Bool,
        needStorage: Bool,
        needProcesses: Bool,
        needPowerThermal: Bool,
        needSiliconEnergy: Bool,
        expanded: Bool,
        forceVolumeRefresh: Bool,
        appendHistory: Bool
    ) -> SamplePayload {
        let netSnap = needNetwork ? networkMonitor.sample(includeDetails: expanded) : nil
        if needNetwork {
            let deltas = networkMonitor.drainUsageDeltas()
            if !deltas.isEmpty {
                networkUsageStore.record(deltas: deltas)
            }
        }
        let cpuSnap = needCPU ? cpuMonitor.sample(includePerCore: expanded) : nil
        let gpuSnap = needGPU ? gpuMonitor.sample() : nil
        let memSnap = needMemory ? memoryMonitor.sample(includeExtendedDetails: expanded) : nil
        let includeDiskIO = needStorage && expanded
        let stoSnap =
            needStorage
            ? storageMonitor.sample(
                forceVolumeRefresh: forceVolumeRefresh,
                includeDiskIO: includeDiskIO,
                includePurgeable: expanded
            ) : nil
        let pwrSnap = needPowerThermal ? powerThermalMonitor.sample(includeThermalDetails: expanded) : nil
        let silSnap = needSiliconEnergy ? siliconEnergyMonitor.sample() : nil
        let procSnap = needProcesses ? processMonitor.sample(topCount: 40) : nil

        return SamplePayload(
            network: netSnap,
            cpu: cpuSnap,
            gpu: gpuSnap,
            memory: memSnap,
            storage: stoSnap,
            powerThermal: pwrSnap,
            siliconEnergy: silSnap,
            processes: procSnap,
            appendHistory: appendHistory,
            includedDiskIO: includeDiskIO
        )
    }

    private nonisolated static func drainPendingImmediateSamples(
        target: AppState?,
        networkMonitor: NetworkMonitor,
        networkUsageStore: NetworkUsageStore,
        cpuMonitor: CPUMonitor,
        gpuMonitor: GPUMonitor,
        memoryMonitor: MemoryMonitor,
        processMonitor: ProcessMonitor,
        storageMonitor: StorageMonitor,
        powerThermalMonitor: PowerThermalMonitor,
        siliconEnergyMonitor: SiliconEnergyMonitor,
        coord: SamplerCoordinator
    ) {
        while let next = coord.finishSampleAndTakePendingImmediate() {
            guard target != nil else {
                coord.cancelInFlight()
                return
            }
            let plan = next.plan
            let expanded = plan.expanded
            let config = plan.config
            let needNetwork = expanded || config.showNetwork
            let needCPU = expanded || config.showCPU
            let needGPU = expanded || config.showGPU
            let needMemory = expanded || config.showMemory
            let needStorage = expanded || config.showDisk
            let needProcesses = expanded && plan.needsProcesses
            let needPowerThermal = expanded || config.showPower || config.showBattery
            let needSiliconEnergy = expanded || config.showPower

            guard needNetwork || needCPU || needGPU || needMemory || needStorage || needProcesses || needPowerThermal || needSiliconEnergy
            else {
                continue
            }

            let payload = Self.collectSample(
                networkMonitor: networkMonitor,
                networkUsageStore: networkUsageStore,
                cpuMonitor: cpuMonitor,
                gpuMonitor: gpuMonitor,
                memoryMonitor: memoryMonitor,
                processMonitor: processMonitor,
                storageMonitor: storageMonitor,
                powerThermalMonitor: powerThermalMonitor,
                siliconEnergyMonitor: siliconEnergyMonitor,
                needNetwork: needNetwork,
                needCPU: needCPU,
                needGPU: needGPU,
                needMemory: needMemory,
                needStorage: needStorage,
                needProcesses: needProcesses,
                needPowerThermal: needPowerThermal,
                needSiliconEnergy: needSiliconEnergy,
                expanded: expanded,
                forceVolumeRefresh: next.forceVolumeRefresh,
                appendHistory: false
            )

            if payload.processes != nil {
                coord.markProcessSnapshotLoaded(true)
            }

            DispatchQueue.main.async { [weak target] in
                MainActor.assumeIsolated {
                    target?.apply(payload)
                }
            }
        }
    }

    private func triggerImmediateSample(forceVolumeRefresh: Bool) {
        guard !isSamplingSuspended else { return }

        let expanded = isExpandedUIActive
        let config = menuBarConfig
        let needNetwork = expanded || config.showNetwork
        let needCPU = expanded || config.showCPU
        let needGPU = expanded || config.showGPU
        let needMemory = expanded || config.showMemory
        let needStorage = expanded || config.showDisk
        let needProcesses = expanded && needsProcessSampling
        let needPowerThermal = expanded || config.showPower || config.showBattery
        let needSiliconEnergy = expanded || config.showPower

        guard needNetwork || needCPU || needGPU || needMemory || needStorage || needProcesses || needPowerThermal || needSiliconEnergy
        else {
            notifyMenuBarIfNeeded()
            return
        }

        let netMon = networkMonitor
        let netStore = networkUsageStore
        let cpuMon = cpuMonitor
        let gpuMon = gpuMonitor
        let memMon = memoryMonitor
        let procMon = processMonitor
        let stoMon = storageMonitor
        let pwrMon = powerThermalMonitor
        let silMon = siliconEnergyMonitor
        let coord = coordinator

        guard coord.beginOrQueueImmediateSample(forceVolumeRefresh: forceVolumeRefresh) else {
            return
        }

        samplingQueue.async { [weak self] in
            guard self != nil else {
                coord.cancelInFlight()
                return
            }

            let plan = coord.currentPlan()
            if plan.hasAnyWork {
                let currentExpanded = plan.expanded
                let currentConfig = plan.config
                let currentNeedNetwork = currentExpanded || currentConfig.showNetwork
                let currentNeedCPU = currentExpanded || currentConfig.showCPU
                let currentNeedGPU = currentExpanded || currentConfig.showGPU
                let currentNeedMemory = currentExpanded || currentConfig.showMemory
                let currentNeedStorage = currentExpanded || currentConfig.showDisk
                let currentNeedProcesses = currentExpanded && plan.needsProcesses
                let currentNeedPowerThermal = currentExpanded || currentConfig.showPower || currentConfig.showBattery
                let currentNeedSiliconEnergy = currentExpanded || currentConfig.showPower

                if currentNeedNetwork || currentNeedCPU || currentNeedGPU || currentNeedMemory || currentNeedStorage
                    || currentNeedProcesses || currentNeedPowerThermal || currentNeedSiliconEnergy
                {
                    let payload = Self.collectSample(
                        networkMonitor: netMon,
                        networkUsageStore: netStore,
                        cpuMonitor: cpuMon,
                        gpuMonitor: gpuMon,
                        memoryMonitor: memMon,
                        processMonitor: procMon,
                        storageMonitor: stoMon,
                        powerThermalMonitor: pwrMon,
                        siliconEnergyMonitor: silMon,
                        needNetwork: currentNeedNetwork,
                        needCPU: currentNeedCPU,
                        needGPU: currentNeedGPU,
                        needMemory: currentNeedMemory,
                        needStorage: currentNeedStorage,
                        needProcesses: currentNeedProcesses,
                        needPowerThermal: currentNeedPowerThermal,
                        needSiliconEnergy: currentNeedSiliconEnergy,
                        expanded: currentExpanded,
                        forceVolumeRefresh: forceVolumeRefresh,
                        appendHistory: false
                    )

                    if payload.processes != nil {
                        coord.markProcessSnapshotLoaded(true)
                    }

                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated {
                            self?.apply(payload)
                        }
                    }
                }
            }

            Self.drainPendingImmediateSamples(
                target: self,
                networkMonitor: netMon,
                networkUsageStore: netStore,
                cpuMonitor: cpuMon,
                gpuMonitor: gpuMon,
                memoryMonitor: memMon,
                processMonitor: procMon,
                storageMonitor: stoMon,
                powerThermalMonitor: pwrMon,
                siliconEnergyMonitor: silMon,
                coord: coord
            )
        }
    }

    private func apply(_ payload: SamplePayload) {
        let publish = isExpandedUIActive
        let appendHistory = payload.appendHistory
        if appendHistory {
            historyGeneration &+= 1
        }

        if let net = payload.network {
            if _network != net {
                if publish {
                    withMutation(keyPath: \.network) { _network = net }
                } else {
                    _network = net
                    pendingObservations.insert(.network)
                }
            }
            if publish {
                let updatedUsage = networkUsageStore.summary()
                if networkUsageSummary != updatedUsage {
                    networkUsageSummary = updatedUsage
                }
            }
            if appendHistory {
                if publish {
                    withMutation(keyPath: \.networkDownloadHistory) {
                        _networkDownloadHistory.append(net.downloadBytesPerSec)
                    }
                    withMutation(keyPath: \.networkUploadHistory) {
                        _networkUploadHistory.append(net.uploadBytesPerSec)
                    }
                } else {
                    _networkDownloadHistory.append(net.downloadBytesPerSec)
                    _networkUploadHistory.append(net.uploadBytesPerSec)
                    pendingObservations.insert(.networkHistory)
                }
            }
        }
        if let c = payload.cpu {
            if _cpu != c {
                if publish {
                    withMutation(keyPath: \.cpu) { _cpu = c }
                } else {
                    _cpu = c
                    pendingObservations.insert(.cpu)
                }
            }
            if appendHistory {
                if publish {
                    withMutation(keyPath: \.cpuHistory) {
                        _cpuHistory.append(c.totalUsage)
                    }
                } else {
                    _cpuHistory.append(c.totalUsage)
                    pendingObservations.insert(.cpuHistory)
                }
            }
        }
        if let g = payload.gpu {
            if _gpu != g {
                if publish {
                    withMutation(keyPath: \.gpu) { _gpu = g }
                } else {
                    _gpu = g
                    pendingObservations.insert(.gpu)
                }
            }
            if appendHistory {
                if publish {
                    withMutation(keyPath: \.gpuHistory) {
                        _gpuHistory.append(g.deviceUtilization)
                    }
                } else {
                    _gpuHistory.append(g.deviceUtilization)
                    pendingObservations.insert(.gpuHistory)
                }
            }
        }
        if let m = payload.memory {
            if _memory != m {
                if publish {
                    withMutation(keyPath: \.memory) { _memory = m }
                } else {
                    _memory = m
                    pendingObservations.insert(.memory)
                }
            }
            if appendHistory {
                if publish {
                    withMutation(keyPath: \.memoryHistory) {
                        _memoryHistory.append(m.usagePercent)
                    }
                } else {
                    _memoryHistory.append(m.usagePercent)
                    pendingObservations.insert(.memoryHistory)
                }
            }
        }
        if let s = payload.storage {
            if _storage != s {
                if publish {
                    withMutation(keyPath: \.storage) { _storage = s }
                } else {
                    _storage = s
                    pendingObservations.insert(.storage)
                }
            }
            if appendHistory && payload.includedDiskIO {
                if publish {
                    withMutation(keyPath: \.diskReadHistory) {
                        _diskReadHistory.append(s.readBytesPerSec)
                    }
                    withMutation(keyPath: \.diskWriteHistory) {
                        _diskWriteHistory.append(s.writeBytesPerSec)
                    }
                } else {
                    _diskReadHistory.append(s.readBytesPerSec)
                    _diskWriteHistory.append(s.writeBytesPerSec)
                    pendingObservations.insert(.diskHistory)
                }
            }
        }
        if let pwr = payload.powerThermal {
            if _powerThermal != pwr {
                if publish {
                    withMutation(keyPath: \.powerThermal) { _powerThermal = pwr }
                } else {
                    _powerThermal = pwr
                    pendingObservations.insert(.powerThermal)
                }
            }
            if appendHistory {
                if let socTemp = pwr.socTemperatureC {
                    if publish {
                        withMutation(keyPath: \.socTempHistory) {
                            _socTempHistory.append(socTemp)
                        }
                    } else {
                        _socTempHistory.append(socTemp)
                        pendingObservations.insert(.powerHistory)
                    }
                }
            }
        }
        if let sil = payload.siliconEnergy {
            if _siliconEnergy != sil {
                if publish {
                    withMutation(keyPath: \.siliconEnergy) { _siliconEnergy = sil }
                } else {
                    _siliconEnergy = sil
                    pendingObservations.insert(.siliconEnergy)
                }
            }
            if appendHistory && sil.isAvailable {
                if publish {
                    withMutation(keyPath: \.anePowerHistory) {
                        _anePowerHistory.append(sil.anePowerWatts)
                    }
                } else {
                    _anePowerHistory.append(sil.anePowerWatts)
                    pendingObservations.insert(.aneHistory)
                }
            }
        }
        if appendHistory && (payload.powerThermal != nil || payload.siliconEnergy != nil) {
            let watts =
                _powerThermal.systemPowerWatts
                ?? (_siliconEnergy.isAvailable ? _siliconEnergy.totalPackagePowerWatts : nil)
            if let watts {
                if publish {
                    withMutation(keyPath: \.powerWattsHistory) {
                        _powerWattsHistory.append(watts)
                    }
                } else {
                    _powerWattsHistory.append(watts)
                    pendingObservations.insert(.powerHistory)
                }
            }
        }
        if let p = payload.processes {
            if _topCPUProcesses != p.topCPU {
                if publish {
                    withMutation(keyPath: \.topCPUProcesses) { _topCPUProcesses = p.topCPU }
                } else {
                    _topCPUProcesses = p.topCPU
                    pendingObservations.insert(.topCPUProcesses)
                }
            }
            if _topMemoryProcesses != p.topMemory {
                if publish {
                    withMutation(keyPath: \.topMemoryProcesses) { _topMemoryProcesses = p.topMemory }
                } else {
                    _topMemoryProcesses = p.topMemory
                    pendingObservations.insert(.topMemoryProcesses)
                }
            }
        }
        if alerts.config.isEnabled {
            alerts.evaluate(
                snapshot: AlertMetricsSnapshot(
                    cpuUsage: payload.cpu?.totalUsage,
                    memory: payload.memory,
                    rootVolume: payload.storage?.rootVolume,
                    powerThermal: payload.powerThermal
                )
            )
        }
        persistWidgetSnapshotIfNeeded()
        notifyMenuBarIfNeeded()
    }

    private func persistWidgetSnapshotIfNeeded(force: Bool = false) {
        let now = Date()
        if !force, let last = lastWidgetSnapshotWrite, now.timeIntervalSince(last) < 30 {
            return
        }
        lastWidgetSnapshotWrite = now
        let snapshot = SystemWidgetSnapshot.from(
            cpu: _cpu,
            gpu: _gpu,
            memory: _memory,
            storage: _storage,
            powerThermal: _powerThermal,
            siliconEnergy: _siliconEnergy,
            network: _network,
            now: now
        )
        let store = snapshotStore
        samplingQueue.async {
            store.save(snapshot)
        }
    }

    // MARK: - Observadores de workspace (volúmenes, energía y sesión) y persistencia

    private func observeWorkspaceEvents() {
        guard workspaceObservers.isEmpty else { return }
        let center = workspaceNotificationCenter

        let mountObs = center.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshVolumesNow()
            }
        }
        let unmountObs = center.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshVolumesNow()
            }
        }

        let powerBindings: [(NSNotification.Name, SystemPowerEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive)
        ]

        var observers: [NSObjectProtocol] = [mountObs, unmountObs]
        observers.reserveCapacity(2 + powerBindings.count)
        for (name, event) in powerBindings {
            let token = center.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSystemPowerEvent(event)
                }
            }
            observers.append(token)
        }
        workspaceObservers = observers
    }

    private func removeWorkspaceObservers() {
        guard !workspaceObservers.isEmpty else { return }
        for observer in workspaceObservers {
            workspaceNotificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    private static func loadNetworkSpeedUnit(from defaults: UserDefaults) -> NetworkSpeedUnit {
        guard let raw = defaults.string(forKey: DefaultsKey.networkSpeedUnit),
            let unit = NetworkSpeedUnit(rawValue: raw)
        else {
            return .bytes
        }
        return unit
    }

    private static func loadMenuBarConfig(from defaults: UserDefaults) -> MenuBarConfig {
        let hasSaved = defaults.object(forKey: DefaultsKey.showNetwork) != nil
        let rawOrder = defaults.stringArray(forKey: DefaultsKey.order) ?? []
        let parsedOrder = rawOrder.compactMap(MenuBarMetric.init(rawValue:))
        var parsedStyles: [MenuBarMetric: MenuBarMetricStyle] = [:]
        if let dict = defaults.dictionary(forKey: DefaultsKey.styles) as? [String: String] {
            for (k, v) in dict {
                if let metric = MenuBarMetric(rawValue: k), let style = MenuBarMetricStyle(rawValue: v) {
                    parsedStyles[metric] = style
                }
            }
        }
        let fixedNet = defaults.bool(forKey: DefaultsKey.fixedNetworkUnit)
        let displayMode =
            defaults.string(forKey: DefaultsKey.networkDisplayMode).flatMap(NetworkDisplayMode.init(rawValue:))
            ?? .both
        let alertColors = defaults.bool(forKey: DefaultsKey.enableAlertColors)

        if !hasSaved {
            return MenuBarConfig(
                showNetwork: true,
                showCPU: false,
                showGPU: false,
                showMemory: false,
                showDisk: false,
                showPower: false,
                showBattery: false,
                order: parsedOrder,
                styles: parsedStyles,
                fixedNetworkUnit: fixedNet,
                networkDisplayMode: displayMode,
                enableAlertColors: alertColors
            )
        }
        return MenuBarConfig(
            showNetwork: defaults.bool(forKey: DefaultsKey.showNetwork),
            showCPU: defaults.bool(forKey: DefaultsKey.showCPU),
            showGPU: defaults.bool(forKey: DefaultsKey.showGPU),
            showMemory: defaults.bool(forKey: DefaultsKey.showMemory),
            showDisk: defaults.bool(forKey: DefaultsKey.showDisk),
            showPower: defaults.bool(forKey: DefaultsKey.showPower),
            showBattery: defaults.bool(forKey: DefaultsKey.showBattery),
            order: parsedOrder,
            styles: parsedStyles,
            fixedNetworkUnit: fixedNet,
            networkDisplayMode: displayMode,
            enableAlertColors: alertColors
        )
    }

    private func saveMenuBarConfig() {
        defaults.set(menuBarConfig.showNetwork, forKey: DefaultsKey.showNetwork)
        defaults.set(menuBarConfig.showCPU, forKey: DefaultsKey.showCPU)
        defaults.set(menuBarConfig.showGPU, forKey: DefaultsKey.showGPU)
        defaults.set(menuBarConfig.showMemory, forKey: DefaultsKey.showMemory)
        defaults.set(menuBarConfig.showDisk, forKey: DefaultsKey.showDisk)
        defaults.set(menuBarConfig.showPower, forKey: DefaultsKey.showPower)
        defaults.set(menuBarConfig.showBattery, forKey: DefaultsKey.showBattery)
        defaults.set(menuBarConfig.normalizedOrder.map(\.rawValue), forKey: DefaultsKey.order)
        let stylesDict = Dictionary(
            uniqueKeysWithValues: menuBarConfig.styles.map { ($0.key.rawValue, $0.value.rawValue) }
        )
        defaults.set(stylesDict, forKey: DefaultsKey.styles)
        defaults.set(menuBarConfig.fixedNetworkUnit, forKey: DefaultsKey.fixedNetworkUnit)
        defaults.set(menuBarConfig.networkDisplayMode.rawValue, forKey: DefaultsKey.networkDisplayMode)
        defaults.set(menuBarConfig.enableAlertColors, forKey: DefaultsKey.enableAlertColors)
        syncSamplingPlan()
        notifyMenuBarIfNeeded(force: true)
        if menuBarConfig.hasAnyEnabled {
            triggerImmediateSample(forceVolumeRefresh: false)
        }
    }
}
