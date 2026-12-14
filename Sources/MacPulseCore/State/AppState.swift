import Foundation
import Observation
import AppKit

public struct MenuBarConfig: Sendable, Equatable {
    public var showNetwork: Bool
    public var showCPU: Bool
    public var showGPU: Bool
    public var showMemory: Bool
    public var showDisk: Bool

    public var hasAnyEnabled: Bool {
        showNetwork || showCPU || showGPU || showMemory || showDisk
    }

    public init(
        showNetwork: Bool = true,
        showCPU: Bool = false,
        showGPU: Bool = false,
        showMemory: Bool = false,
        showDisk: Bool = false
    ) {
        self.showNetwork = showNetwork
        self.showCPU = showCPU
        self.showGPU = showGPU
        self.showMemory = showMemory
        self.showDisk = showDisk
    }
}

@MainActor
@Observable
public final class AppState {
    // MARK: - Métricas actuales
    public var network: NetworkMetrics = .empty
    public var networkDisplayDownloadBytesPerSec: Double = 0
    public var networkDisplayUploadBytesPerSec: Double = 0
    public var cpu: CPUMetrics = .empty
    public var gpu: GPUMetrics = .empty
    public var memory: MemoryMetrics = .empty
    public var storage: StorageMetrics = .empty
    public var topCPUProcesses: [ProcessSample] = []
    public var topMemoryProcesses: [ProcessSample] = []

    // MARK: - Historial (60 muestras = 1 minuto a 1 Hz)
    public var networkDownloadHistory = RingBuffer<Double>(capacity: 60)
    public var networkUploadHistory = RingBuffer<Double>(capacity: 60)
    public var cpuHistory = RingBuffer<Double>(capacity: 60)
    public var gpuHistory = RingBuffer<Double>(capacity: 60)
    public var memoryHistory = RingBuffer<Double>(capacity: 60)
    public var diskReadHistory = RingBuffer<Double>(capacity: 60)
    public var diskWriteHistory = RingBuffer<Double>(capacity: 60)

    // MARK: - Configuración de barra de menú
    public var menuBarConfig: MenuBarConfig {
        didSet { saveMenuBarConfig() }
    }

    /// Intervalo de refresco visual (1, 2 o 3 s) para los valores numéricos de red suavizados.
    public var networkRefreshInterval: Int {
        didSet {
            let clamped = NetworkSpeedSmoother.clampInterval(networkRefreshInterval)
            if networkRefreshInterval != clamped {
                networkRefreshInterval = clamped
                return
            }
            guard networkRefreshInterval != oldValue else { return }
            networkSmoother.refreshIntervalTicks = clamped
            UserDefaults.standard.set(clamped, forKey: DefaultsKey.networkRefreshInterval)
            if networkSmoother.publishCurrentAverage() {
                networkDisplayDownloadBytesPerSec = networkSmoother.displayedDownloadBytesPerSec
                networkDisplayUploadBytesPerSec = networkSmoother.displayedUploadBytesPerSec
                onMenuBarNeedsUpdate?()
            }
        }
    }

    // MARK: - Visibilidad para ahorro inteligente
    public var isPopoverVisible: Bool = false {
        didSet {
            guard isPopoverVisible != oldValue else { return }
            syncSamplingPlan()
            if isPopoverVisible {
                launchAtLogin.refresh()
                triggerImmediateSample(forceVolumeRefresh: true)
            }
        }
    }

    public var isDetailWindowVisible: Bool = false {
        didSet {
            guard isDetailWindowVisible != oldValue else { return }
            syncSamplingPlan()
            if isDetailWindowVisible {
                triggerImmediateSample(forceVolumeRefresh: true)
            }
        }
    }

    public var needsProcessSampling: Bool = false {
        didSet {
            guard needsProcessSampling != oldValue else { return }
            syncSamplingPlan()
            if needsProcessSampling && isDetailWindowVisible {
                triggerImmediateSample(forceVolumeRefresh: false)
            }
        }
    }

    public var isExpandedUIActive: Bool {
        isPopoverVisible || isDetailWindowVisible
    }

    // MARK: - Escáner de carpetas grandes
    public var isScanning: Bool = false
    public var scanProgress: DiskScanProgress?
    public var scanResult: DiskScanResult?
    public var scanError: String?

    // MARK: - Inicio automático y actualizaciones
    public let launchAtLogin = LaunchAtLoginController()
    public let updater = UpdateController()

    // MARK: - Callback para actualizar el NSStatusItem sin polling extra
    public var onMenuBarNeedsUpdate: (() -> Void)?

    // MARK: - Motores privados
    private var networkSmoother: NetworkSpeedSmoother
    private let networkMonitor = NetworkMonitor()
    private let cpuMonitor = CPUMonitor()
    private let gpuMonitor = GPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let processMonitor = ProcessMonitor()
    private let storageMonitor = StorageMonitor()
    private let diskScanner = DiskScanner()

    private let samplingQueue = DispatchQueue(label: "com.macpulse.sampler", qos: .utility)
    private let coordinator = SamplerCoordinator()
    private var scanTask: Task<Void, Never>?
    private var volumeObservers: [NSObjectProtocol] = []

    private struct SamplingPlan: Sendable, Equatable {
        var expanded: Bool
        var needsProcesses: Bool
        var config: MenuBarConfig

        var hasAnyWork: Bool {
            expanded || config.hasAnyEnabled
        }
    }

    private final class SamplerCoordinator: @unchecked Sendable {
        private let lock = NSLock()
        private var plan = SamplingPlan(expanded: false, needsProcesses: false, config: MenuBarConfig())
        private var timer: DispatchSourceTimer?
        private var isTimerResumed = false
        private var isRunning = false
        private var isSamplingInFlight = false
        private var tickCount: Int = 0
        private var hasProcessSnapshot = false

        func updatePlan(_ newPlan: SamplingPlan) {
            lock.lock()
            plan = newPlan
            let shouldBeActive = isRunning && newPlan.hasAnyWork
            if let timer {
                if shouldBeActive && !isTimerResumed {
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

        func endSampling() {
            lock.lock()
            isSamplingInFlight = false
            lock.unlock()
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
        static let networkRefreshInterval = "macpulse.network.refreshInterval"
    }

    public init() {
        let refreshInterval = Self.loadNetworkRefreshInterval()
        self.menuBarConfig = Self.loadMenuBarConfig()
        self.networkRefreshInterval = refreshInterval
        self.networkSmoother = NetworkSpeedSmoother(
            windowSize: 3,
            noiseFloorBytesPerSec: 1024.0,
            refreshIntervalTicks: refreshInterval
        )
        observeVolumeChanges()
        syncSamplingPlan()
    }

    public func start() {
        syncSamplingPlan()
        // Primera lectura rápida inicial para poblar la barra de menú inmediatamente
        triggerImmediateSample(forceVolumeRefresh: false)

        let netMon = networkMonitor
        let cpuMon = cpuMonitor
        let gpuMon = gpuMonitor
        let memMon = memoryMonitor
        let procMon = processMonitor
        let stoMon = storageMonitor
        let coord = coordinator

        coord.start(on: samplingQueue) { [weak self] in
            guard coord.beginSampling() else { return }
            defer { coord.endSampling() }

            let info = coord.nextTickInfo()
            let plan = info.plan
            guard plan.hasAnyWork else { return }

            let expanded = plan.expanded
            let config = plan.config

            let needNetwork = expanded || config.showNetwork
            let needCPU = expanded || config.showCPU
            let needGPU = expanded || config.showGPU
            let needMemory = expanded || config.showMemory
            // Con UI cerrado, actualizar disco solo cada 30 s (statfs) en vez de cada 1 s
            let needStorage = expanded || (config.showDisk && (info.tick % 30 == 0))
            let needProcesses = expanded && plan.needsProcesses && (info.tick % 2 == 0 || info.needsProcessBootstrap)

            guard needNetwork || needCPU || needGPU || needMemory || needStorage || needProcesses else {
                return
            }

            let payload = Self.collectSample(
                networkMonitor: netMon,
                cpuMonitor: cpuMon,
                gpuMonitor: gpuMon,
                memoryMonitor: memMon,
                processMonitor: procMon,
                storageMonitor: stoMon,
                needNetwork: needNetwork,
                needCPU: needCPU,
                needGPU: needGPU,
                needMemory: needMemory,
                needStorage: needStorage,
                needProcesses: needProcesses,
                expanded: expanded,
                forceVolumeRefresh: false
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

    public func stop() {
        coordinator.stop()
        scanTask?.cancel()
        scanTask = nil
    }

    public func resetNetworkSession() {
        networkMonitor.resetSessionTotals()
        triggerImmediateSample(forceVolumeRefresh: false)
    }

    public func refreshVolumesNow() {
        triggerImmediateSample(forceVolumeRefresh: true)
    }

    public func ejectVolume(_ volume: VolumeSnapshot) -> Bool {
        guard volume.isRemovable, !volume.isRoot else { return false }
        let url = URL(fileURLWithPath: volume.mountPath)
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
        isScanning = false
        scanProgress = nil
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

    // MARK: - Texto de la barra de menú

    public var menuBarTitle: String? {
        guard menuBarConfig.hasAnyEnabled else { return nil }
        var parts: [String] = []
        if menuBarConfig.showNetwork {
            parts.append("↓\(Formatting.compactSpeed(networkDisplayDownloadBytesPerSec)) ↑\(Formatting.compactSpeed(networkDisplayUploadBytesPerSec))")
        }
        if menuBarConfig.showCPU {
            parts.append("CPU \(Formatting.percent(cpu.totalUsage))")
        }
        if menuBarConfig.showGPU {
            parts.append("GPU \(Formatting.percent(gpu.deviceUtilization))")
        }
        if menuBarConfig.showMemory {
            parts.append("RAM \(Formatting.percent(memory.usagePercent))")
        }
        if menuBarConfig.showDisk, let root = storage.rootVolume {
            parts.append("SSD \(Formatting.percent(root.usagePercent))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }

    // MARK: - Muestreo inteligente

    private struct SamplePayload: Sendable {
        let network: NetworkMetrics?
        let cpu: CPUMetrics?
        let gpu: GPUMetrics?
        let memory: MemoryMetrics?
        let storage: StorageMetrics?
        let processes: (topCPU: [ProcessSample], topMemory: [ProcessSample])?
    }

    private func syncSamplingPlan() {
        coordinator.updatePlan(SamplingPlan(
            expanded: isExpandedUIActive,
            needsProcesses: needsProcessSampling,
            config: menuBarConfig
        ))
    }

    private nonisolated static func collectSample(
        networkMonitor: NetworkMonitor,
        cpuMonitor: CPUMonitor,
        gpuMonitor: GPUMonitor,
        memoryMonitor: MemoryMonitor,
        processMonitor: ProcessMonitor,
        storageMonitor: StorageMonitor,
        needNetwork: Bool,
        needCPU: Bool,
        needGPU: Bool,
        needMemory: Bool,
        needStorage: Bool,
        needProcesses: Bool,
        expanded: Bool,
        forceVolumeRefresh: Bool
    ) -> SamplePayload {
        let netSnap = needNetwork ? networkMonitor.sample(includeDetails: expanded) : nil
        let cpuSnap = needCPU ? cpuMonitor.sample(includePerCore: expanded) : nil
        let gpuSnap = needGPU ? gpuMonitor.sample() : nil
        let memSnap = needMemory ? memoryMonitor.sample(includeExtendedDetails: expanded) : nil
        let stoSnap = needStorage ? storageMonitor.sample(
            forceVolumeRefresh: forceVolumeRefresh,
            includeDiskIO: expanded,
            includePurgeable: expanded
        ) : nil
        let procSnap = needProcesses ? processMonitor.sample(topCount: 8) : nil

        return SamplePayload(
            network: netSnap,
            cpu: cpuSnap,
            gpu: gpuSnap,
            memory: memSnap,
            storage: stoSnap,
            processes: procSnap
        )
    }

    private func triggerImmediateSample(forceVolumeRefresh: Bool) {
        let expanded = isExpandedUIActive
        let config = menuBarConfig
        let needNetwork = expanded || config.showNetwork
        let needCPU = expanded || config.showCPU
        let needGPU = expanded || config.showGPU
        let needMemory = expanded || config.showMemory
        let needStorage = expanded || config.showDisk
        let needProcesses = expanded && needsProcessSampling

        guard needNetwork || needCPU || needGPU || needMemory || needStorage || needProcesses else {
            onMenuBarNeedsUpdate?()
            return
        }

        let netMon = networkMonitor
        let cpuMon = cpuMonitor
        let gpuMon = gpuMonitor
        let memMon = memoryMonitor
        let procMon = processMonitor
        let stoMon = storageMonitor
        let coord = coordinator

        samplingQueue.async { [weak self] in
            let payload = Self.collectSample(
                networkMonitor: netMon,
                cpuMonitor: cpuMon,
                gpuMonitor: gpuMon,
                memoryMonitor: memMon,
                processMonitor: procMon,
                storageMonitor: stoMon,
                needNetwork: needNetwork,
                needCPU: needCPU,
                needGPU: needGPU,
                needMemory: needMemory,
                needStorage: needStorage,
                needProcesses: needProcesses,
                expanded: expanded,
                forceVolumeRefresh: forceVolumeRefresh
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

    private func apply(_ payload: SamplePayload) {
        if let net = payload.network {
            if network != net { network = net }
            networkDownloadHistory.append(net.downloadBytesPerSec)
            networkUploadHistory.append(net.uploadBytesPerSec)
            networkSmoother.record(download: net.downloadBytesPerSec, upload: net.uploadBytesPerSec)
            if networkDisplayDownloadBytesPerSec != networkSmoother.displayedDownloadBytesPerSec {
                networkDisplayDownloadBytesPerSec = networkSmoother.displayedDownloadBytesPerSec
            }
            if networkDisplayUploadBytesPerSec != networkSmoother.displayedUploadBytesPerSec {
                networkDisplayUploadBytesPerSec = networkSmoother.displayedUploadBytesPerSec
            }
        }
        if let c = payload.cpu {
            if cpu != c { cpu = c }
            cpuHistory.append(c.totalUsage)
        }
        if let g = payload.gpu {
            if gpu != g { gpu = g }
            gpuHistory.append(g.deviceUtilization)
        }
        if let m = payload.memory {
            if memory != m { memory = m }
            memoryHistory.append(m.usagePercent)
        }
        if let s = payload.storage {
            if storage != s { storage = s }
            if isExpandedUIActive {
                diskReadHistory.append(s.readBytesPerSec)
                diskWriteHistory.append(s.writeBytesPerSec)
            }
        }
        if let p = payload.processes {
            if topCPUProcesses != p.topCPU { topCPUProcesses = p.topCPU }
            if topMemoryProcesses != p.topMemory { topMemoryProcesses = p.topMemory }
        }
        onMenuBarNeedsUpdate?()
    }

    // MARK: - Observadores de volúmenes y persistencia

    private func observeVolumeChanges() {
        let center = NSWorkspace.shared.notificationCenter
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
        volumeObservers = [mountObs, unmountObs]
    }

    private static func loadNetworkRefreshInterval() -> Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: DefaultsKey.networkRefreshInterval) != nil else {
            return 2
        }
        return NetworkSpeedSmoother.clampInterval(defaults.integer(forKey: DefaultsKey.networkRefreshInterval))
    }

    private static func loadMenuBarConfig() -> MenuBarConfig {
        let defaults = UserDefaults.standard
        let hasSaved = defaults.object(forKey: DefaultsKey.showNetwork) != nil
        if !hasSaved {
            return MenuBarConfig(showNetwork: true, showCPU: false, showGPU: false, showMemory: false, showDisk: false)
        }
        return MenuBarConfig(
            showNetwork: defaults.bool(forKey: DefaultsKey.showNetwork),
            showCPU: defaults.bool(forKey: DefaultsKey.showCPU),
            showGPU: defaults.bool(forKey: DefaultsKey.showGPU),
            showMemory: defaults.bool(forKey: DefaultsKey.showMemory),
            showDisk: defaults.bool(forKey: DefaultsKey.showDisk)
        )
    }

    private func saveMenuBarConfig() {
        let defaults = UserDefaults.standard
        defaults.set(menuBarConfig.showNetwork, forKey: DefaultsKey.showNetwork)
        defaults.set(menuBarConfig.showCPU, forKey: DefaultsKey.showCPU)
        defaults.set(menuBarConfig.showGPU, forKey: DefaultsKey.showGPU)
        defaults.set(menuBarConfig.showMemory, forKey: DefaultsKey.showMemory)
        defaults.set(menuBarConfig.showDisk, forKey: DefaultsKey.showDisk)
        syncSamplingPlan()
        onMenuBarNeedsUpdate?()
        if menuBarConfig.hasAnyEnabled {
            triggerImmediateSample(forceVolumeRefresh: false)
        }
    }
}
