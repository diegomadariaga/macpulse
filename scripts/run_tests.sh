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
        assertTrue(Formatting.memoryBytes(1024 * 1024 * 1024) == "1.00 GB", "memory GB")
        assertTrue(Formatting.diskBytes(1_000_000_000) == "1.00 GB", "disk GB")
        print("✓ FormattingTests")

        // 2b. NetworkSpeedSmoother
        var smoother = NetworkSpeedSmoother(windowSize: 3, noiseFloorBytesPerSec: 1024, refreshIntervalTicks: 2)
        smoother.record(download: 500, upload: 2048)
        assertTrue(smoother.displayedDownloadBytesPerSec == 0, "Smoother noise floor")
        assertTrue(smoother.displayedUploadBytesPerSec == 2048, "Smoother initial publish")
        let changed1 = smoother.record(download: 6000, upload: 4096)
        assertTrue(!changed1 && smoother.displayedDownloadBytesPerSec == 0, "Smoother cadence wait")
        let changed2 = smoother.record(download: 5500, upload: 6144)
        assertTrue(changed2 && abs(smoother.displayedDownloadBytesPerSec - 4000) < 0.01, "Smoother 3s average down")
        assertTrue(abs(smoother.displayedUploadBytesPerSec - 4096) < 0.01, "Smoother 3s average up")
        print("✓ NetworkSpeedSmootherTests")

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
