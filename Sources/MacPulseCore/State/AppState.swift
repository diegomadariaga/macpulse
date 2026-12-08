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

    // MARK: - Visibilidad para ahorro inteligente
    public var isPopoverVisible: Bool = false {
        didSet {
            if isPopoverVisible && !oldValue {
                triggerImmediateSample(forceVolumeRefresh: true)
            }
        }
    }

    public var isDetailWindowVisible: Bool = false {
        didSet {
            if isDetailWindowVisible && !oldValue {
                triggerImmediateSample(forceVolumeRefresh: true)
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

    // MARK: - Callback para actualizar el NSStatusItem sin polling extra
    public var onMenuBarTextChanged: ((String?) -> Void)?

    // MARK: - Motores privados
    private let networkMonitor = NetworkMonitor()
    private let cpuMonitor = CPUMonitor()
    private let gpuMonitor = GPUMonitor()
    private let memoryMonitor = MemoryMonitor()
    private let processMonitor = ProcessMonitor()
    private let storageMonitor = StorageMonitor()
    private let diskScanner = DiskScanner()

    private let samplingQueue = DispatchQueue(label: "com.macpulse.sampler", qos: .utility)
    private var timerTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var tickCount: Int = 0
    private var volumeObservers: [NSObjectProtocol] = []

    private enum DefaultsKey {
        static let showNetwork = "macpulse.menubar.showNetwork"
        static let showCPU = "macpulse.menubar.showCPU"
        static let showGPU = "macpulse.menubar.showGPU"
        static let showMemory = "macpulse.menubar.showMemory"
        static let showDisk = "macpulse.menubar.showDisk"
    }

    public init() {
        self.menuBarConfig = Self.loadMenuBarConfig()
        observeVolumeChanges()
    }

    public func start() {
        guard timerTask == nil else { return }
        // Primera lectura rápida inicial para poblar la barra de menú inmediatamente
        triggerImmediateSample(forceVolumeRefresh: true)

        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                self.performScheduledTick()
            }
        }
    }

    public func stop() {
        timerTask?.cancel()
        timerTask = nil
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
            parts.append("↓\(Formatting.compactSpeed(network.downloadBytesPerSec)) ↑\(Formatting.compactSpeed(network.uploadBytesPerSec))")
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

    private func performScheduledTick() {
        tickCount += 1
        let expanded = isExpandedUIActive
        let config = menuBarConfig

        let needNetwork = expanded || config.showNetwork
        let needCPU = expanded || config.showCPU
        let needGPU = expanded || config.showGPU
        let needMemory = expanded || config.showMemory
        let needStorage = expanded || config.showDisk
        let needProcesses = expanded && (tickCount % 2 == 0 || topCPUProcesses.isEmpty)

        // Si no hay nada visible ni en barra ni en ventanas, no hacer trabajo innecesario
        if !needNetwork && !needCPU && !needGPU && !needMemory && !needStorage {
            onMenuBarTextChanged?(menuBarTitle)
            return
        }

        enqueueSample(
            needNetwork: needNetwork,
            needCPU: needCPU,
            needGPU: needGPU,
            needMemory: needMemory,
            needStorage: needStorage,
            needProcesses: needProcesses,
            forceVolumeRefresh: false
        )
    }

    private func triggerImmediateSample(forceVolumeRefresh: Bool) {
        let expanded = isExpandedUIActive
        let config = menuBarConfig
        enqueueSample(
            needNetwork: expanded || config.showNetwork,
            needCPU: expanded || config.showCPU,
            needGPU: expanded || config.showGPU,
            needMemory: expanded || config.showMemory,
            needStorage: expanded || config.showDisk,
            needProcesses: expanded,
            forceVolumeRefresh: forceVolumeRefresh
        )
    }

    private func enqueueSample(
        needNetwork: Bool,
        needCPU: Bool,
        needGPU: Bool,
        needMemory: Bool,
        needStorage: Bool,
        needProcesses: Bool,
        forceVolumeRefresh: Bool
    ) {
        let netMon = networkMonitor
        let cpuMon = cpuMonitor
        let gpuMon = gpuMonitor
        let memMon = memoryMonitor
        let procMon = processMonitor
        let stoMon = storageMonitor

        samplingQueue.async { [weak self] in
            let netSnap = needNetwork ? netMon.sample() : nil
            let cpuSnap = needCPU ? cpuMon.sample() : nil
            let gpuSnap = needGPU ? gpuMon.sample() : nil
            let memSnap = needMemory ? memMon.sample() : nil
            let stoSnap = needStorage ? stoMon.sample(forceVolumeRefresh: forceVolumeRefresh) : nil
            let procSnap = needProcesses ? procMon.sample(topCount: 8) : nil

            let payload = SamplePayload(
                network: netSnap,
                cpu: cpuSnap,
                gpu: gpuSnap,
                memory: memSnap,
                storage: stoSnap,
                processes: procSnap
            )

            Task { @MainActor [weak self] in
                self?.apply(payload)
            }
        }
    }

    private func apply(_ payload: SamplePayload) {
        if let net = payload.network {
            network = net
            networkDownloadHistory.append(net.downloadBytesPerSec)
            networkUploadHistory.append(net.uploadBytesPerSec)
        }
        if let c = payload.cpu {
            cpu = c
            cpuHistory.append(c.totalUsage)
        }
        if let g = payload.gpu {
            gpu = g
            gpuHistory.append(g.deviceUtilization)
        }
        if let m = payload.memory {
            memory = m
            memoryHistory.append(m.usagePercent)
        }
        if let s = payload.storage {
            storage = s
            diskReadHistory.append(s.readBytesPerSec)
            diskWriteHistory.append(s.writeBytesPerSec)
        }
        if let p = payload.processes {
            topCPUProcesses = p.topCPU
            topMemoryProcesses = p.topMemory
        }
        onMenuBarTextChanged?(menuBarTitle)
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
        onMenuBarTextChanged?(menuBarTitle)
    }
}
