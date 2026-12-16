#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_DIR="$ROOT_DIR/.build/test-runner"
SDK="$(xcrun --show-sdk-path)"

cd "$ROOT_DIR"

if xcrun --find xctest >/dev/null 2>&1; then
    swift test
    exit $?
fi

echo "→ Ejecutando suite de pruebas con swiftc..."
rm -rf "$TEST_DIR"
mkdir -p "$TEST_DIR"

CORE_FILES=()
while IFS= read -r f; do CORE_FILES+=("$f"); done < <(find Sources/MacPulseCore -name '*.swift' | sort)

swiftc -Onone -wmo -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network \
    -emit-module -emit-object -parse-as-library \
    -module-name MacPulseCore \
    -emit-module-path "$TEST_DIR/MacPulseCore.swiftmodule" \
    -o "$TEST_DIR/MacPulseCore.o" \
    "${CORE_FILES[@]}"

cat > "$TEST_DIR/TestMain.swift" <<'EOF'
import Foundation
import Observation
import MacPulseCore

func assertTrue(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

@main
struct MacPulseTestRunner {
    static func main() async throws {
        // 1. RingBuffer
        var buf = RingBuffer<Int>(capacity: 3)
        for v in 1...5 { buf.append(v) }
        assertTrue(buf.elements == [3, 4, 5], "RingBuffer order")
        assertTrue(buf.latest == 5, "RingBuffer latest")
        print("✓ RingBufferTests")

        // 2. Formatting
        assertTrue(Formatting.speed(0) == "0 B/s", "speed 0")
        assertTrue(Formatting.speed(1536) == "1.5 KB/s", "speed KB")
        assertTrue(Formatting.compactSpeed(150 * 1024 * 1024) == "150 MB/s", "compactSpeed >= 100 MB/s")
        assertTrue(Formatting.speed(5_000_000, unit: .bits) == "40.0 Mbps", "speed Mbps")
        assertTrue(Formatting.compactSpeed(15_000_000, unit: .bits) == "120 Mbps", "compactSpeed >= 100 Mbps")
        assertTrue(Formatting.memoryBytes(1024 * 1024 * 1024) == "1.00 GB", "memory GB")
        assertTrue(Formatting.diskBytes(1_000_000_000) == "1.00 GB", "disk GB")
        print("✓ FormattingTests")

        // 3. CPU
        let cpuMon = CPUMonitor()
        _ = cpuMon.sample()
        try await Task.sleep(for: .milliseconds(200))
        let cpu2 = cpuMon.sample()
        assertTrue(cpu2.cores.count > 0, "CPU cores > 0")
        assertTrue(cpu2.totalUsage >= 0 && cpu2.totalUsage <= 100, "CPU range")
        print("✓ CPUMonitor: \(Formatting.percent(cpu2.totalUsage, decimals: 1)) (\(cpu2.performanceCoreCount)P / \(cpu2.efficiencyCoreCount)E, \(cpu2.cores.count) total)")

        // 4. GPU
        let gpuMon = GPUMonitor()
        let gpu = gpuMon.sample()
        if ProcessInfo.processInfo.environment["CI"] != nil && !gpu.isAvailable {
            print("↷ GPUMonitor: omitido en runner CI virtualizado (sin IOAccelerator)")
        } else {
            assertTrue(gpu.isAvailable, "GPU IOAccelerator available")
            assertTrue(gpu.deviceUtilization >= 0 && gpu.deviceUtilization <= 100, "GPU util range")
            print("✓ GPUMonitor: \(gpu.modelName) — \(Formatting.percent(gpu.deviceUtilization, decimals: 1)) (VRAM en uso: \(Formatting.memoryBytes(gpu.inUseMemoryBytes)))")
        }

        // 5. Memory
        let memMon = MemoryMonitor()
        let mem = memMon.sample()
        assertTrue(mem.totalBytes > 0 && mem.usedBytes > 0 && mem.usedBytes <= mem.totalBytes, "Memory valid")
        print("✓ MemoryMonitor: \(Formatting.memoryBytes(mem.usedBytes)) / \(Formatting.memoryBytes(mem.totalBytes)) (\(Formatting.percent(mem.usagePercent, decimals: 1)), Presión: \(mem.pressure.rawValue), Swap: \(Formatting.memoryBytes(mem.swapUsedBytes)))")

        // 6. Network
        let netMon = NetworkMonitor()
        _ = netMon.sample()
        try await Task.sleep(for: .milliseconds(200))
        let net = netMon.sample()
        assertTrue(net.downloadBytesPerSec >= 0 && net.uploadBytesPerSec >= 0, "Network non-negative")
        print("✓ NetworkMonitor: ↓\(Formatting.speed(net.downloadBytesPerSec)) ↑\(Formatting.speed(net.uploadBytesPerSec)) · \(net.primaryInterfaceDisplayName) (\(net.localIPAddress ?? "sin IP"))")

        // 7. ProcessMonitor
        let procMon = ProcessMonitor()
        _ = procMon.sample(topCount: 5)
        try await Task.sleep(for: .milliseconds(200))
        let (topCPU, topMem) = procMon.sample(topCount: 5)
        assertTrue(!topMem.isEmpty && topMem[0].memoryBytes > 0, "ProcessMonitor topMem")
        print("✓ ProcessMonitor: Top RAM = \(topMem[0].name) (\(Formatting.memoryBytes(topMem[0].memoryBytes))), Top CPU = \(topCPU.first?.name ?? "-")")

        // 8. StorageMonitor
        let stoMon = StorageMonitor()
        _ = stoMon.sample(forceVolumeRefresh: true)
        try await Task.sleep(for: .milliseconds(150))
        let sto = stoMon.sample(forceVolumeRefresh: false)
        assertTrue(sto.rootVolume != nil && (sto.rootVolume?.totalBytes ?? 0) > 0, "Storage root volume")
        if let root = sto.rootVolume {
            print("✓ StorageMonitor: \(root.name) \(Formatting.diskBytes(root.usedBytes)) / \(Formatting.diskBytes(root.totalBytes)) (disp: \(Formatting.diskBytes(root.availableBytes)), purgable: \(Formatting.diskBytes(root.purgeableBytes))) · \(sto.volumes.count) volumen(es)")
        }

        // 9. DiskScanner
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-scanner-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let subDir = tempDir.appendingPathComponent("big-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 128 * 1024).write(to: subDir.appendingPathComponent("payload.bin"))
        try Data("hola".utf8).write(to: tempDir.appendingPathComponent("small.txt"))

        let scanner = DiskScanner()
        let scanRes = try await scanner.scan(rootURL: tempDir) { _ in }
        assertTrue(scanRes.root.sizeBytes >= 128 * 1024, "Scanner size")
        assertTrue(scanRes.root.children.first?.name == "big-folder", "Scanner sort order")
        var mutableRoot = scanRes.root
        let freed = mutableRoot.removeNode(at: subDir)
        assertTrue((freed ?? 0) >= 128 * 1024, "Scanner removeNode")
        print("✓ DiskScanner: escaneo y actualización tras borrado OK")

        // 10. Updates (SemVer, Release JSON, SHA-256, Install Target)
        assertTrue(SemVer("v1.2.3") == SemVer(major: 1, minor: 2, patch: 3), "SemVer v-prefix")
        assertTrue(SemVer("1.2.0-beta.1")! < SemVer("1.2.0")!, "SemVer prerelease order")
        assertTrue(SemVer("1.0.9")! < SemVer("1.1.0")!, "SemVer minor bump")
        let sampleReleaseJSON = """
        {
          "tag_name": "v1.3.0",
          "name": "MacPulse v1.3.0",
          "body": "Notas",
          "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.3.0",
          "draft": false,
          "assets": [
            { "name": "MacPulse.dmg", "browser_download_url": "https://example.com/MacPulse.dmg" },
            { "name": "MacPulse.zip", "browser_download_url": "https://example.com/MacPulse.zip" },
            { "name": "MacPulse.zip.sha256", "browser_download_url": "https://example.com/MacPulse.zip.sha256" }
          ]
        }
        """
        let parsedRelease = try UpdateService.parseGitHubReleaseJSON(Data(sampleReleaseJSON.utf8))
        assertTrue(parsedRelease.assetKind == .zip && parsedRelease.version == SemVer("1.3.0"), "Release JSON prefers zip")
        let sha = String(repeating: "a", count: 64)
        assertTrue(UpdateService.parseSHA256Text("\(sha)  MacPulse.zip\n") == sha, "SHA-256 parse")
        if case .success = UpdateService.validateInstallTarget(bundleURL: URL(fileURLWithPath: "/tmp/MacPulse")) {
            assertTrue(false, "Non-.app should be rejected")
        }
        print("✓ UpdateTests: SemVer, GitHub Release JSON, SHA-256 y validación OK")

        // 11. LaunchAtLogin
        let launchTempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-launchagent-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: launchTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: launchTempDir) }

        let nonAppService = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/tmp/MacPulse"),
            launchAgentsDirectory: launchTempDir
        )
        assertTrue(nonAppService.currentStatus == .unavailable, "Non-.app should be unavailable")

        let appLaunchService = LaunchAgentLoginService(
            bundleURL: URL(fileURLWithPath: "/Applications/MacPulse.app"),
            bundleIdentifier: "com.diegomadariaga.macpulse.test",
            launchAgentsDirectory: launchTempDir
        )
        assertTrue(appLaunchService.currentStatus == .notRegistered, "Initial LaunchAgent status")
        try appLaunchService.register()
        assertTrue(appLaunchService.currentStatus == .enabled, "LaunchAgent registered")
        assertTrue(FileManager.default.fileExists(atPath: appLaunchService.plistURL.path), "LaunchAgent plist exists")
        try appLaunchService.unregister()
        assertTrue(appLaunchService.currentStatus == .notRegistered, "LaunchAgent unregistered")
        assertTrue(!FileManager.default.fileExists(atPath: appLaunchService.plistURL.path), "LaunchAgent plist removed")
        print("✓ LaunchAtLoginTests: creación, estado y borrado de LaunchAgent OK")

        // 12. OPT-01 & OPT-02: Power suspension, MenuBarDisplaySnapshot & Idle Observation gating
        let prefKeys = [
            "macpulse.menubar.showNetwork",
            "macpulse.menubar.showCPU",
            "macpulse.menubar.showGPU",
            "macpulse.menubar.showMemory",
            "macpulse.menubar.showDisk",
            "macpulse.network.speedUnit"
        ]
        var savedPrefs: [String: Any] = [:]
        for k in prefKeys {
            if let v = UserDefaults.standard.object(forKey: k) { savedPrefs[k] = v }
        }
        defer {
            for k in prefKeys {
                if let v = savedPrefs[k] { UserDefaults.standard.set(v, forKey: k) }
                else { UserDefaults.standard.removeObject(forKey: k) }
            }
        }

        await MainActor.run {
            let state = AppState()
            defer { state.stop() }

            state.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true)
            state.start()
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer active after start")

            state.handleSystemPowerEvent(.screensDidSleep)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer suspended on screensDidSleep")

            state.handleSystemPowerEvent(.willSleep)
            state.handleSystemPowerEvent(.didWake)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer stays suspended on Dark Wake")

            state.handleSystemPowerEvent(.screensDidWake)
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer resumed on screensDidWake")

            state.handleSystemPowerEvent(.sessionDidResignActive)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer suspended on session resign")

            state.handleSystemPowerEvent(.sessionDidBecomeActive)
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer resumed on session active")

            var menuBarUpdates = 0
            state.onMenuBarNeedsUpdate = { menuBarUpdates += 1 }
            state.cpu = CPUMetrics(totalUsage: 12.1, userUsage: 10, systemUsage: 2.1, idleUsage: 87.9, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuBarUpdates == 1, "Initial menu bar sync fires")

            state.cpu = CPUMetrics(totalUsage: 12.4, userUsage: 10, systemUsage: 2.4, idleUsage: 87.6, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuBarUpdates == 1, "Unchanged rounded % suppresses menu bar redraw")

            state.cpu = CPUMetrics(totalUsage: 13.0, userUsage: 10, systemUsage: 3.0, idleUsage: 87.0, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuBarUpdates == 2, "Changed rounded % triggers menu bar redraw")

            var idleNotified = false
            withObservationTracking {
                _ = state.cpu
                _ = state.cpuHistory
            } onChange: {
                idleNotified = true
            }
            state.cpu = CPUMetrics(totalUsage: 31.0, userUsage: 25, systemUsage: 6, idleUsage: 69, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            var h = state.cpuHistory
            h.append(31.0)
            state.cpuHistory = h
            assertTrue(!idleNotified, "No @Observable notification while !isExpandedUIActive")

            state.isDetailWindowVisible = true
            assertTrue(idleNotified, "Pending observations flush when DetailWindow becomes visible")
        }
        print("✓ PowerAndMenuBarOptimizationTests: suspensión por energía, dedup de barra y Observation gating OK")

        // 13. OPT-03: DiskScanner getattrlistbulk, Top-K=120, árbol profundo y symlinks cíclicos
        let optScanDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-opt03-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: optScanDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: optScanDir) }

        let manyFilesDir = optScanDir.appendingPathComponent("many-files", isDirectory: true)
        try FileManager.default.createDirectory(at: manyFilesDir, withIntermediateDirectories: true)
        let smallPayload = Data(repeating: 0x01, count: 4096)
        for i in 0..<140 {
            try smallPayload.write(to: manyFilesDir.appendingPathComponent(String(format: "small-%03d.bin", i)))
        }
        for i in 0..<10 {
            try Data(repeating: 0x02, count: (16 + i) * 4096)
                .write(to: manyFilesDir.appendingPathComponent(String(format: "big-%02d.bin", i)))
        }
        let deepDir = optScanDir.appendingPathComponent("d1/d2/d3/d4/d5/d6", isDirectory: true)
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
        try Data(repeating: 0xCC, count: 64 * 1024).write(to: deepDir.appendingPathComponent("deep.bin"))
        for b in 0..<4 {
            for c in 0..<3 {
                let branch = optScanDir.appendingPathComponent("branch-\(b)/sub-\(c)", isDirectory: true)
                try FileManager.default.createDirectory(at: branch, withIntermediateDirectories: true)
                try Data(repeating: 0x03, count: 8192).write(to: branch.appendingPathComponent("leaf.bin"))
            }
        }
        try FileManager.default.createSymbolicLink(
            at: optScanDir.appendingPathComponent("loop-link"),
            withDestinationURL: optScanDir
        )

        let optResult = try await scanner.scan(rootURL: optScanDir) { _ in }
        let manyNode = optResult.root.children.first(where: { $0.name == "many-files" })
        assertTrue(manyNode?.children.count == 120, "DiskScanner Top-K cap 120")
        assertTrue(manyNode?.itemCount == 150, "DiskScanner itemCount includes all 150 files")
        assertTrue(manyNode?.children.first?.name == "big-09.bin", "DiskScanner largest file first")
        let d5Node = optResult.root.children.first(where: { $0.name == "d1" })?
            .children.first(where: { $0.name == "d2" })?
            .children.first(where: { $0.name == "d3" })?
            .children.first(where: { $0.name == "d4" })?
            .children.first(where: { $0.name == "d5" })
        assertTrue(d5Node != nil && d5Node!.children.isEmpty && d5Node!.sizeBytes >= 64 * 1024, "DiskScanner deep subtree totals")
        assertTrue(!optResult.root.children.contains(where: { $0.name == "loop-link" }), "DiskScanner ignores cyclic symlink")
        assertTrue(optResult.scannedItems == 163, "DiskScanner exact scannedItems count (\(optResult.scannedItems))")
        print("✓ DiskScannerOptimizationTests: getattrlistbulk, Top-K=120, profundidad >5 y symlinks OK")

        // 12-13. OPT-01 y OPT-02 (Energía, suspensión del timer, supresión de menú y @Observable en reposo)
        let savedKeys = [
            "macpulse.menubar.showNetwork",
            "macpulse.menubar.showCPU",
            "macpulse.menubar.showGPU",
            "macpulse.menubar.showMemory",
            "macpulse.menubar.showDisk",
            "macpulse.network.speedUnit"
        ]
        var defaultsBackup: [String: Any] = [:]
        for key in savedKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                defaultsBackup[key] = value
            }
        }
        defer {
            for key in savedKeys {
                if let value = defaultsBackup[key] {
                    UserDefaults.standard.set(value, forKey: key)
                } else {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        }

        await MainActor.run {
            let state = AppState()
            defer { state.stop() }

            state.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true)
            state.networkSpeedUnit = .bytes
            state.start()
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer active after start")

            state.handleSystemPowerEvent(.screensDidSleep)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer suspended on screensDidSleep")

            state.handleSystemPowerEvent(.willSleep)
            state.handleSystemPowerEvent(.didWake)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer stays suspended on Dark Wake")

            state.handleSystemPowerEvent(.screensDidWake)
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer resumed on screensDidWake")

            state.handleSystemPowerEvent(.sessionDidResignActive)
            assertTrue(state.isSamplingSuspended && !state.isTimerActive, "Timer suspended on session resign")

            state.handleSystemPowerEvent(.sessionDidBecomeActive)
            assertTrue(!state.isSamplingSuspended && state.isTimerActive, "Timer resumed on session active")

            var menuUpdates = 0
            state.onMenuBarNeedsUpdate = { menuUpdates += 1 }

            state.network = NetworkMetrics(
                downloadBytesPerSec: 10.01 * 1024 * 1024,
                uploadBytesPerSec: 0,
                sessionDownloadBytes: 0,
                sessionUploadBytes: 0,
                primaryInterfaceName: "en0",
                primaryInterfaceDisplayName: "Wi-Fi",
                localIPAddress: nil,
                interfaces: []
            )
            state.cpu = CPUMetrics(totalUsage: 12.1, userUsage: 10, systemUsage: 2.1, idleUsage: 87.9, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuUpdates == 1, "Initial menu bar render fires once")

            state.network = NetworkMetrics(
                downloadBytesPerSec: 10.04 * 1024 * 1024,
                uploadBytesPerSec: 0,
                sessionDownloadBytes: 100,
                sessionUploadBytes: 0,
                primaryInterfaceName: "en0",
                primaryInterfaceDisplayName: "Wi-Fi",
                localIPAddress: nil,
                interfaces: []
            )
            state.cpu = CPUMetrics(totalUsage: 12.4, userUsage: 10, systemUsage: 2.4, idleUsage: 87.6, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuUpdates == 1, "Unchanged menu bar display suppresses redraw")

            state.cpu = CPUMetrics(totalUsage: 13.0, userUsage: 10, systemUsage: 3.0, idleUsage: 87.0, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            state.syncMenuBarAppearanceIfNeeded()
            assertTrue(menuUpdates == 2, "Visible CPU percent change triggers menu bar update")

            final class ChangeFlag: @unchecked Sendable {
                private let lock = NSLock()
                private var triggered = false
                var value: Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    return triggered
                }
                func mark() {
                    lock.lock()
                    triggered = true
                    lock.unlock()
                }
            }

            let observedInIdle = ChangeFlag()
            withObservationTracking {
                _ = state.cpu
                _ = state.cpuHistory
            } onChange: {
                observedInIdle.mark()
            }

            state.cpu = CPUMetrics(totalUsage: 42.0, userUsage: 30, systemUsage: 12, idleUsage: 58, cores: [], performanceCoreCount: 0, efficiencyCoreCount: 0)
            var hist = state.cpuHistory
            hist.append(42.0)
            state.cpuHistory = hist
            assertTrue(!observedInIdle.value, "@Observable suppressed when expanded UI is inactive")

            state.isDetailWindowVisible = true
            assertTrue(observedInIdle.value, "Pending @Observable mutations flushed when detail window becomes visible")
        }
        print("✓ Power & MenuBar Optimization Tests (OPT-01 / OPT-02) OK")

        // 14. OPT-03 (DiskScanner getattrlistbulk: top-120 min-heap, profundidad > 5, paralelismo y symlinks)
        let opt3Dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-opt03-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: opt3Dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: opt3Dir) }

        let manyDir = opt3Dir.appendingPathComponent("many-files", isDirectory: true)
        try FileManager.default.createDirectory(at: manyDir, withIntermediateDirectories: true)
        let smallChunk = Data(repeating: 0x01, count: 4 * 1024)
        for i in 0..<140 {
            try smallChunk.write(to: manyDir.appendingPathComponent(String(format: "small-%03d.bin", i)))
        }
        for i in 0..<10 {
            try Data(repeating: 0xFF, count: (32 + i * 8) * 1024)
                .write(to: manyDir.appendingPathComponent(String(format: "big-%02d.bin", i)))
        }

        var deepDir = opt3Dir.appendingPathComponent("deep-tree", isDirectory: true)
        for level in 1...6 {
            deepDir = deepDir.appendingPathComponent("lvl-\(level)", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
        try Data(repeating: 0x77, count: 256 * 1024).write(to: deepDir.appendingPathComponent("deep-payload.bin"))

        for branch in 1...4 {
            let bDir = opt3Dir.appendingPathComponent("branch-\(branch)", isDirectory: true)
            try FileManager.default.createDirectory(at: bDir, withIntermediateDirectories: true)
            for sub in 1...3 {
                let sDir = bDir.appendingPathComponent("sub-\(sub)", isDirectory: true)
                try FileManager.default.createDirectory(at: sDir, withIntermediateDirectories: true)
                try Data(repeating: UInt8(branch), count: 8 * 1024).write(to: sDir.appendingPathComponent("item.dat"))
            }
        }

        try FileManager.default.createSymbolicLink(
            at: opt3Dir.appendingPathComponent("loop-link"),
            withDestinationURL: opt3Dir
        )

        let opt3Res = try await scanner.scan(rootURL: opt3Dir) { _ in }
        guard let manyNode = opt3Res.root.children.first(where: { $0.name == "many-files" }) else {
            assertTrue(false, "many-files missing")
            return
        }
        assertTrue(manyNode.children.count == 120, "Top-K retains 120 children")
        assertTrue(manyNode.itemCount == 150, "All 150 files counted")
        assertTrue(manyNode.children.first?.name == "big-09.bin", "Largest file first")
        for idx in 1..<manyNode.children.count {
            assertTrue(manyNode.children[idx - 1].sizeBytes >= manyNode.children[idx].sizeBytes, "Descending sort")
        }

        guard let deepNode = opt3Res.root.children.first(where: { $0.name == "deep-tree" }) else {
            assertTrue(false, "deep-tree missing")
            return
        }
        assertTrue(deepNode.sizeBytes >= 256 * 1024, "Deep payload (> depth 5) included in totals")
        var depthCursor: DiskNode? = deepNode
        var retainedDepth = 1
        while let next = depthCursor?.children.first {
            depthCursor = next
            retainedDepth += 1
        }
        assertTrue(retainedDepth == 5, "Retained tree capped at depth 5 (got \(retainedDepth))")
        assertTrue(!opt3Res.root.children.contains(where: { $0.name == "loop-link" }), "Cyclic symlink ignored")
        print("✓ DiskScanner Optimization Tests (OPT-03: getattrlistbulk, top-120, depth > 5, paralelismo, symlinks) OK")

        print("\n✅ Todas las pruebas pasaron correctamente.")
    }
}
EOF

swiftc -Onone -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -I "$TEST_DIR" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network \
    -parse-as-library \
    "$TEST_DIR/MacPulseCore.o" \
    "$TEST_DIR/TestMain.swift" \
    -o "$TEST_DIR/MacPulseTestRunner"

"$TEST_DIR/MacPulseTestRunner"
