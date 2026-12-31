import XCTest
import Observation
@testable import MacPulseCore

final class PowerAndScannerOptimizationTests: XCTestCase {
    private final class AtomicFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = false

        var value: Bool {
            get {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
            set {
                lock.lock()
                storage = newValue
                lock.unlock()
            }
        }
    }

    private let defaultsKeys = [
        "macpulse.menubar.showNetwork",
        "macpulse.menubar.showCPU",
        "macpulse.menubar.showGPU",
        "macpulse.menubar.showMemory",
        "macpulse.menubar.showDisk",
        "macpulse.network.speedUnit"
    ]

    @MainActor
    private func withPreservedUserDefaultsAsync(_ body: () async throws -> Void) async rethrows {
        let defaults = UserDefaults.standard
        var saved: [String: Any] = [:]
        for key in defaultsKeys {
            if let value = defaults.object(forKey: key) {
                saved[key] = value
            }
        }
        defer {
            for key in defaultsKeys {
                if let value = saved[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
        try await body()
    }

    @MainActor
    private func withPreservedUserDefaults(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        var saved: [String: Any] = [:]
        for key in defaultsKeys {
            if let value = defaults.object(forKey: key) {
                saved[key] = value
            }
        }
        defer {
            for key in defaultsKeys {
                if let value = saved[key] {
                    defaults.set(value, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
        try body()
    }

    @MainActor
    func testPowerEventsSuspendAndResumeSamplingTimer() {
        withPreservedUserDefaults {
            let state = AppState()
            defer { state.stop() }

            state.menuBarConfig = MenuBarConfig(showNetwork: true)
            state.start()
            XCTAssertFalse(state.isSamplingSuspended)
            XCTAssertTrue(state.isTimerActive)

            state.handleSystemPowerEvent(.screensDidSleep)
            XCTAssertTrue(state.isSamplingSuspended)
            XCTAssertFalse(state.isTimerActive)

            // Dark Wake: el sistema despierta pero la pantalla sigue dormida -> mantener suspendido
            state.handleSystemPowerEvent(.willSleep)
            state.handleSystemPowerEvent(.didWake)
            XCTAssertTrue(state.isSamplingSuspended)
            XCTAssertFalse(state.isTimerActive)

            state.handleSystemPowerEvent(.screensDidWake)
            XCTAssertFalse(state.isSamplingSuspended)
            XCTAssertTrue(state.isTimerActive)

            state.handleSystemPowerEvent(.sessionDidResignActive)
            XCTAssertTrue(state.isSamplingSuspended)
            XCTAssertFalse(state.isTimerActive)

            state.handleSystemPowerEvent(.sessionDidBecomeActive)
            XCTAssertFalse(state.isSamplingSuspended)
            XCTAssertTrue(state.isTimerActive)
        }
    }

    @MainActor
    func testMenuBarDisplaySnapshotSuppressesRedundantUpdates() {
        withPreservedUserDefaults {
            let state = AppState()
            defer { state.stop() }

            var updates = 0
            state.onMenuBarNeedsUpdate = { updates += 1 }
            state.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true)
            updates = 0

            // 12.1% y 12.4% ambos formatean a "12%"; 0 B/s y 0.2 B/s ambos formatean a "0 B/s"
            state.cpu = CPUMetrics(
                totalUsage: 12.1,
                userUsage: 10,
                systemUsage: 2.1,
                idleUsage: 87.9,
                cores: [],
                performanceCoreCount: 0,
                efficiencyCoreCount: 0
            )
            state.syncMenuBarAppearanceIfNeeded()
            XCTAssertEqual(updates, 1)

            state.cpu = CPUMetrics(
                totalUsage: 12.4,
                userUsage: 10,
                systemUsage: 2.4,
                idleUsage: 87.6,
                cores: [],
                performanceCoreCount: 0,
                efficiencyCoreCount: 0
            )
            state.syncMenuBarAppearanceIfNeeded()
            XCTAssertEqual(updates, 1, "No debe invocar onMenuBarNeedsUpdate si el % redondeado no cambió")

            state.cpu = CPUMetrics(
                totalUsage: 13.0,
                userUsage: 10,
                systemUsage: 3.0,
                idleUsage: 87.0,
                cores: [],
                performanceCoreCount: 0,
                efficiencyCoreCount: 0
            )
            state.syncMenuBarAppearanceIfNeeded()
            XCTAssertEqual(updates, 2, "Debe invocar onMenuBarNeedsUpdate cuando cambia el % visible")
        }
    }

    @MainActor
    func testIdleObservationGatingFlushesOnExpandedUIReveal() {
        withPreservedUserDefaults {
            let state = AppState()
            defer { state.stop() }

            XCTAssertFalse(state.isExpandedUIActive)

            let didNotify = AtomicFlag()
            withObservationTracking {
                _ = state.cpu
                _ = state.cpuHistory
            } onChange: {
                didNotify.value = true
            }

            state.cpu = CPUMetrics(
                totalUsage: 25.0,
                userUsage: 20.0,
                systemUsage: 5.0,
                idleUsage: 75.0,
                cores: [],
                performanceCoreCount: 0,
                efficiencyCoreCount: 0
            )
            var history = state.cpuHistory
            history.append(25.0)
            state.cpuHistory = history

            XCTAssertFalse(didNotify.value, "No debe emitir mutaciones @Observable mientras !isExpandedUIActive")

            // Al volver visible DetailWindow, debe hacer flush inmediato de observaciones pendientes
            state.isDetailWindowVisible = true
            XCTAssertTrue(didNotify.value, "Debe hacer flush de observaciones pendientes al mostrar la UI expandida")

            // Con UI expandida activa, las mutaciones se publican inmediatamente
            let liveNotified = AtomicFlag()
            withObservationTracking {
                _ = state.cpu
            } onChange: {
                liveNotified.value = true
            }

            state.cpu = CPUMetrics(
                totalUsage: 42.0,
                userUsage: 35.0,
                systemUsage: 7.0,
                idleUsage: 58.0,
                cores: [],
                performanceCoreCount: 0,
                efficiencyCoreCount: 0
            )
            XCTAssertTrue(liveNotified.value)
        }
    }

    func testDiskScannerTopKLimitDeepTreeSymlinksAndParallelSubdirs() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-opt03-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Carpeta con 150 archivos para verificar el límite Top-K = 120 y suma total exacta
        let manyFilesDir = tempDir.appendingPathComponent("many-files", isDirectory: true)
        try fm.createDirectory(at: manyFilesDir, withIntermediateDirectories: true)
        let smallData = Data(repeating: 0x01, count: 4096)
        for i in 0..<140 {
            try smallData.write(to: manyFilesDir.appendingPathComponent(String(format: "small-%03d.bin", i)))
        }
        for i in 0..<10 {
            let bigData = Data(repeating: 0x02, count: (16 + i) * 4096)
            try bigData.write(to: manyFilesDir.appendingPathComponent(String(format: "big-%02d.bin", i)))
        }

        // 2. Árbol profundo (> depth 5) para verificar que suma archivos profundos sin retener hijos en depth >= 5
        let deepDir = tempDir.appendingPathComponent("d1/d2/d3/d4/d5/d6", isDirectory: true)
        try fm.createDirectory(at: deepDir, withIntermediateDirectories: true)
        let deepPayload = Data(repeating: 0xCC, count: 64 * 1024)
        try deepPayload.write(to: deepDir.appendingPathComponent("deep.bin"))

        // 3. Múltiples subcarpetas paralelas a profundidad 1..3
        for b in 0..<4 {
            for c in 0..<3 {
                let branch = tempDir.appendingPathComponent("branch-\(b)/sub-\(c)", isDirectory: true)
                try fm.createDirectory(at: branch, withIntermediateDirectories: true)
                try Data(repeating: 0x03, count: 8192).write(to: branch.appendingPathComponent("leaf.bin"))
            }
        }

        // 4. Symlink cíclico hacia la raíz (no debe duplicar ni entrar en bucle infinito)
        try fm.createSymbolicLink(
            at: tempDir.appendingPathComponent("loop-link"),
            withDestinationURL: tempDir
        )

        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: tempDir) { _ in }

        guard let manyNode = result.root.children.first(where: { $0.name == "many-files" }) else {
            XCTFail("Falta carpeta many-files")
            return
        }
        XCTAssertEqual(manyNode.children.count, 120, "Top-K debe acotar hijos retenidos a 120")
        XCTAssertEqual(manyNode.itemCount, 150, "itemCount debe contar los 150 archivos completos")
        XCTAssertEqual(manyNode.children.first?.name, "big-09.bin", "El archivo más grande debe quedar primero")
        for idx in 1..<manyNode.children.count {
            XCTAssertGreaterThanOrEqual(manyNode.children[idx - 1].sizeBytes, manyNode.children[idx].sizeBytes)
        }

        guard let d1 = result.root.children.first(where: { $0.name == "d1" }),
            let d2 = d1.children.first(where: { $0.name == "d2" }),
            let d3 = d2.children.first(where: { $0.name == "d3" }),
            let d4 = d3.children.first(where: { $0.name == "d4" }),
            let d5 = d4.children.first(where: { $0.name == "d5" })
        else {
            XCTFail("Faltan nodos hasta profundidad 5")
            return
        }
        XCTAssertTrue(d5.children.isEmpty, "Profundidad 5 no debe retener hijos")
        XCTAssertGreaterThanOrEqual(d5.sizeBytes, 64 * 1024, "El tamaño de d5 debe incluir deep.bin de d6")
        XCTAssertFalse(result.root.children.contains(where: { $0.name == "loop-link" }), "Los symlinks deben omitirse")
        XCTAssertEqual(result.scannedItems, 150 + 1 + 12, "Total de archivos escaneados exacto")
    }

    func testMinimumSampleIntervalCachesBackToBackSamples() async throws {
        let cpuMon = CPUMonitor(minimumSampleInterval: 0.25)
        let firstCPU = cpuMon.sample(includePerCore: false)
        let cachedCPU = cpuMon.sample(includePerCore: false)
        XCTAssertEqual(firstCPU, cachedCPU, "Muestras consecutivas < 250 ms deben reutilizar caché")

        let perCoreWithinInterval = cpuMon.sample(includePerCore: true)
        XCTAssertFalse(
            perCoreWithinInterval.cores.isEmpty, "Si se solicitan núcleos dentro del intervalo, debe poblarlos sin perder baseline")

        let netMon = NetworkMonitor(minimumSampleInterval: 0.25)
        let firstNet = netMon.sample(includeDetails: false)
        let cachedNet = netMon.sample(includeDetails: false)
        XCTAssertEqual(firstNet, cachedNet, "Muestras de red consecutivas < 250 ms deben reutilizar caché")

        try await Task.sleep(for: .milliseconds(280))
        let refreshedNoCores = cpuMon.sample(includePerCore: false)
        XCTAssertTrue(refreshedNoCores.cores.isEmpty)
        XCTAssertGreaterThanOrEqual(refreshedNoCores.totalUsage, 0)
        XCTAssertLessThanOrEqual(refreshedNoCores.totalUsage, 100)

        let upgradedWithinInterval = cpuMon.sample(includePerCore: true)
        XCTAssertFalse(upgradedWithinInterval.cores.isEmpty, "Upgrade a per-core dentro de 250 ms debe poblar núcleos")
        XCTAssertEqual(
            upgradedWithinInterval.totalUsage,
            refreshedNoCores.totalUsage,
            "Upgrade per-core no debe distorsionar totalUsage"
        )
        XCTAssertEqual(upgradedWithinInterval.userUsage, refreshedNoCores.userUsage)
        XCTAssertEqual(upgradedWithinInterval.systemUsage, refreshedNoCores.systemUsage)
        XCTAssertEqual(upgradedWithinInterval.idleUsage, refreshedNoCores.idleUsage)

        let refreshedNetNoDetails = netMon.sample(includeDetails: false)
        let upgradedNetWithinInterval = netMon.sample(includeDetails: true)
        XCTAssertEqual(upgradedNetWithinInterval.downloadBytesPerSec, refreshedNetNoDetails.downloadBytesPerSec)
        XCTAssertEqual(upgradedNetWithinInterval.uploadBytesPerSec, refreshedNetNoDetails.uploadBytesPerSec)

        // Reset mientras lastMetricsIncludesDetails == false y posterior upgrade dentro de 250 ms debe mantener sesión en 0
        try await Task.sleep(for: .milliseconds(280))
        _ = netMon.sample(includeDetails: false)
        netMon.resetSessionTotals()
        let resetUpgraded = netMon.sample(includeDetails: true)
        XCTAssertEqual(resetUpgraded.sessionDownloadBytes, 0)
        XCTAssertEqual(resetUpgraded.sessionUploadBytes, 0)
    }

    @MainActor
    func testImmediateSamplesDoNotAppendHistory() async throws {
        try await withPreservedUserDefaultsAsync {
            let state = AppState()
            defer { state.stop() }
            state.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true, showGPU: true, showMemory: true, showDisk: true)
            state.isPopoverVisible = true
            state.isPopoverVisible = false
            state.isDetailWindowVisible = true

            try await Task.sleep(for: .milliseconds(250))

            XCTAssertEqual(state.cpuHistory.count, 0, "Refrescos inmediatos no deben ensuciar cpuHistory")
            XCTAssertEqual(state.networkDownloadHistory.count, 0, "Refrescos inmediatos no deben ensuciar networkDownloadHistory")
            XCTAssertEqual(state.memoryHistory.count, 0, "Refrescos inmediatos no deben ensuciar memoryHistory")
            XCTAssertEqual(state.gpuHistory.count, 0, "Refrescos inmediatos no deben ensuciar gpuHistory")
            XCTAssertEqual(state.diskReadHistory.count, 0, "Refrescos inmediatos no deben ensuciar diskReadHistory")
        }
    }

    @MainActor
    func testWakeFromSuspendReschedulesTimerWithoutImmediateHistorySpike() async throws {
        try await withPreservedUserDefaultsAsync {
            let state = AppState()
            defer { state.stop() }
            state.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true)
            state.start()
            state.handleSystemPowerEvent(.screensDidSleep)
            // Esperar a que el deadline original (1 s) haya vencido mientras está suspendido
            try await Task.sleep(for: .milliseconds(1150))
            state.handleSystemPowerEvent(.screensDidWake)
            // Si el timer no se reprogramara a +1 s antes de resume(), dispararía de inmediato y añadiría historial
            try await Task.sleep(for: .milliseconds(250))

            XCTAssertEqual(state.cpuHistory.count, 0, "Despertar no debe disparar un tick vencido ni añadir historial inmediato")
            XCTAssertEqual(state.networkDownloadHistory.count, 0, "Despertar no debe disparar un tick vencido en red")
        }
    }

    func testDiskScannerDeduplicatesHardlinksAndSupportsLazyDrillDown() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-bug06-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Hardlink: dos nombres apuntando al mismo inodo de 64 KB deben sumar 64 KB, no 128 KB
        let hlDir = tempDir.appendingPathComponent("hardlinks", isDirectory: true)
        try fm.createDirectory(at: hlDir, withIntermediateDirectories: true)
        let original = hlDir.appendingPathComponent("original.bin")
        let link = hlDir.appendingPathComponent("linked.bin")
        try Data(repeating: 0x42, count: 64 * 1024).write(to: original)
        try fm.linkItem(at: original, to: link)

        // 2. Árbol profundo para probar lazy drill-down en profundidad 5
        let deepDir = tempDir.appendingPathComponent("d1/d2/d3/d4/d5/d6", isDirectory: true)
        try fm.createDirectory(at: deepDir, withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 16 * 1024).write(to: deepDir.appendingPathComponent("leaf.bin"))

        let scanner = DiskScanner()
        let result = try await scanner.scan(rootURL: tempDir) { _ in }

        guard let hlNode = result.root.children.first(where: { $0.name == "hardlinks" }) else {
            XCTFail("Falta carpeta hardlinks")
            return
        }
        XCTAssertLessThan(
            hlNode.sizeBytes,
            100 * 1024,
            "Los hardlinks no deben contarse dos veces (sizeBytes=\(hlNode.sizeBytes))"
        )
        XCTAssertGreaterThanOrEqual(hlNode.sizeBytes, 64 * 1024)

        guard let d1 = result.root.children.first(where: { $0.name == "d1" }),
            let d2 = d1.children.first(where: { $0.name == "d2" }),
            let d3 = d2.children.first(where: { $0.name == "d3" }),
            let d4 = d3.children.first(where: { $0.name == "d4" }),
            let d5 = d4.children.first(where: { $0.name == "d5" })
        else {
            XCTFail("Faltan nodos hasta profundidad 5")
            return
        }
        XCTAssertTrue(d5.children.isEmpty)

        let subResult = try await scanner.scan(rootURL: d5.url) { _ in }
        var updatedRoot = result.root
        XCTAssertTrue(updatedRoot.replaceSubtree(at: d5.url, with: subResult.root))

        let refreshedD5 =
            updatedRoot.children.first(where: { $0.name == "d1" })?
            .children.first(where: { $0.name == "d2" })?
            .children.first(where: { $0.name == "d3" })?
            .children.first(where: { $0.name == "d4" })?
            .children.first(where: { $0.name == "d5" })
        XCTAssertEqual(refreshedD5?.children.first?.name, "d6")
    }
}
