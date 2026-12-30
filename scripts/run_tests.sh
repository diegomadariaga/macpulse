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
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework Security \
    -emit-module -emit-object -parse-as-library \
    -module-name MacPulseCore \
    -emit-module-path "$TEST_DIR/MacPulseCore.swiftmodule" \
    -o "$TEST_DIR/MacPulseCore.o" \
    "${CORE_FILES[@]}"

cat > "$TEST_DIR/TestMain.swift" <<'EOF'
import Foundation
import CryptoKit
import Network
import Security
import Observation
import MacPulseCore

final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func record(_ value: Double) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    func snapshot() -> [Double] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class MTLSHandshakeFlags: @unchecked Sendable {
    private let lock = NSLock()
    private var serverOK = false
    private var clientOK = false
    private var clientConn: NWConnection?

    func setClient(_ conn: NWConnection) {
        lock.withLock { clientConn = conn }
    }

    func cancelClient() {
        let conn = lock.withLock { () -> NWConnection? in
            let current = clientConn
            clientConn = nil
            return current
        }
        conn?.cancel()
    }

    func markServer() {
        lock.withLock { serverOK = true }
    }

    func markClient() {
        lock.withLock { clientOK = true }
    }

    var bothReady: Bool {
        lock.withLock { serverOK && clientOK }
    }
}

func verifyMTLSHandshake(identity: TVClientIdentityStore.LoadedIdentity) throws -> Bool {
    let tvQueue = DispatchQueue(label: "com.macpulse.runner.mtls")
    let serverTLS = NWProtocolTLS.Options()
    sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, identity.secIdentity)
    sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
    sec_protocol_options_set_verify_block(serverTLS.securityProtocolOptions, { _, _, cb in cb(true) }, tvQueue)

    let mtlsListener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
    let mtlsFlags = MTLSHandshakeFlags()
    let sem = DispatchSemaphore(value: 0)
    let didSignal = MTLSHandshakeFlags()

    mtlsListener.newConnectionHandler = { conn in
        conn.stateUpdateHandler = { state in
            if case .ready = state {
                mtlsFlags.markServer()
                if mtlsFlags.bothReady {
                    didSignal.markServer()
                    sem.signal()
                }
            }
        }
        conn.start(queue: tvQueue)
    }
    mtlsListener.stateUpdateHandler = { state in
        if case .ready = state, let port = mtlsListener.port {
            let clientTLS = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(clientTLS.securityProtocolOptions, identity.secIdentity)
            sec_protocol_options_set_verify_block(clientTLS.securityProtocolOptions, { _, _, cb in cb(true) }, tvQueue)
            let client = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: clientTLS, tcp: NWProtocolTCP.Options()))
            mtlsFlags.setClient(client)
            client.stateUpdateHandler = { cState in
                if case .ready = cState {
                    mtlsFlags.markClient()
                    if mtlsFlags.bothReady {
                        didSignal.markClient()
                        sem.signal()
                    }
                }
            }
            client.start(queue: tvQueue)
        }
    }
    mtlsListener.start(queue: tvQueue)
    _ = sem.wait(timeout: .now() + 5.0)
    mtlsFlags.cancelClient()
    mtlsListener.cancel()
    return mtlsFlags.bothReady
}

final class ChunkedDownloadStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var stubPayload = Data()

    static func setPayload(_ data: Data) {
        lock.lock()
        stubPayload = data
        lock.unlock()
    }

    private static func currentPayload() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return stubPayload
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let payload = Self.currentPayload()
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: 200,
                  httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Length": "\(payload.count)"]
              ) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let chunkSize = max(1, payload.count / 5)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var offset = 0
            while offset < payload.count {
                let end = min(offset + chunkSize, payload.count)
                self.client?.urlProtocol(self, didLoad: payload[offset..<end])
                offset = end
                if offset < payload.count {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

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
        try await Task.sleep(for: .milliseconds(300))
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
        try await Task.sleep(for: .milliseconds(300))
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
        let sampleReleaseNotes = """
        ## [1.4.1](https://github.com/diegomadariaga/macpulse/compare/v1.4.0...v1.4.1) (2026-12-18)

        ### Bug Fixes

        * **tests:** isolate withPreservedUserDefaults on MainActor ([3eb7677](https://github.com/diegomadariaga/macpulse/commit/3eb7677))
        """
        let parsedNotes = ReleaseNotesParser.parse(sampleReleaseNotes, releaseTag: "v1.4.1")
        assertTrue(parsedNotes == [
            .heading(level: 3, text: "Bug Fixes"),
            .bulletItem(text: "**tests:** isolate withPreservedUserDefaults on MainActor ([3eb7677](https://github.com/diegomadariaga/macpulse/commit/3eb7677))", indentLevel: 0)
        ], "ReleaseNotesParser skips redundant version heading and parses markdown blocks")
        assertTrue(ReleaseNotesParser.parse("  \n ", releaseTag: "v1.4.1").isEmpty, "ReleaseNotesParser handles empty notes")
        if case .success = UpdateService.validateInstallTarget(bundleURL: URL(fileURLWithPath: "/tmp/MacPulse")) {
            assertTrue(false, "Non-.app should be rejected")
        }
        do {
            let script = UpdateService.makeInstallerScript()
            assertTrue(script.contains("\"$OPEN_BIN\" -n \"$TARGET_APP\""), "Installer script uses open -n")

            let fm = FileManager.default
            let rootDir = fm.temporaryDirectory
                .appendingPathComponent("macpulse-relaunch-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: rootDir) }

            let appsDir = rootDir.appendingPathComponent("Applications", isDirectory: true)
            let targetAppURL = appsDir.appendingPathComponent("MacPulse.app", isDirectory: true)
            let stagingDir = rootDir.appendingPathComponent("staging", isDirectory: true)
            let newAppURL = stagingDir.appendingPathComponent("extracted/MacPulse.app", isDirectory: true)

            try fm.createDirectory(at: targetAppURL, withIntermediateDirectories: true)
            try fm.createDirectory(at: newAppURL, withIntermediateDirectories: true)
            try "1.0.0".write(to: targetAppURL.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)
            try "2.0.0".write(to: newAppURL.appendingPathComponent("version.txt"), atomically: true, encoding: .utf8)

            let callsLogURL = rootDir.appendingPathComponent("open-calls.log")
            let countFileURL = rootDir.appendingPathComponent("open-count.txt")
            let doneFlagURL = rootDir.appendingPathComponent("relaunch-succeeded.flag")
            let mockOpenURL = rootDir.appendingPathComponent("mock-open.sh")

            let mockOpenScript = """
                #!/bin/sh
                set -eu
                COUNT_FILE="\(countFileURL.path)"
                LOG_FILE="\(callsLogURL.path)"
                DONE_FILE="\(doneFlagURL.path)"
                COUNT=0
                if [ -f "$COUNT_FILE" ]; then
                    COUNT=$(cat "$COUNT_FILE")
                fi
                COUNT=$((COUNT + 1))
                printf '%s' "$COUNT" > "$COUNT_FILE"
                printf '%s\\n' "$*" >> "$LOG_FILE"
                if [ "$COUNT" -lt 2 ]; then
                    exit 1
                fi
                touch "$DONE_FILE"
                exit 0
                """
            try mockOpenScript.write(to: mockOpenURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockOpenURL.path)

            let dummyProcess = Process()
            dummyProcess.executableURL = URL(fileURLWithPath: "/bin/sleep")
            dummyProcess.arguments = ["0.15"]
            try dummyProcess.run()
            let oldPID = dummyProcess.processIdentifier

            let updateSvc = UpdateService()
            try updateSvc.launchInstallerAndRelaunch(
                newAppURL: newAppURL,
                targetAppURL: targetAppURL,
                stagingDirectory: stagingDir,
                currentPID: oldPID,
                openExecutablePath: mockOpenURL.path,
                relaunchDelaySeconds: 0.05,
                relaunchRetryDelaySeconds: 0.05,
                maxRelaunchAttempts: 4
            )

            let deadline = Date().addingTimeInterval(5.0)
            while Date() < deadline {
                if fm.fileExists(atPath: doneFlagURL.path) && !fm.fileExists(atPath: stagingDir.path) {
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            dummyProcess.waitUntilExit()

            assertTrue(fm.fileExists(atPath: doneFlagURL.path), "Installer relaunch succeeded after retry")
            assertTrue(!fm.fileExists(atPath: stagingDir.path), "Installer cleaned up staging directory")
            let installedVersion = try String(contentsOf: targetAppURL.appendingPathComponent("version.txt"), encoding: .utf8)
            assertTrue(installedVersion == "2.0.0", "Installer swapped app bundle atomically")
            let logLines = try String(contentsOf: callsLogURL, encoding: .utf8)
                .split(separator: "\n")
                .map(String.init)
            assertTrue(logLines == ["-n \(targetAppURL.path)", "-n \(targetAppURL.path)"], "Installer retried with -n (got \(logLines))")
        }
        print("✓ UpdateTests: SemVer, GitHub Release JSON, SHA-256, validación y relanzamiento OK")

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

        // 13. OPT-04..OPT-07 (IOKit cache, RingBuffer RandomAccessCollection, buffer reuse, download progress + chunked SHA-256)
        do {
            let gpuRepeat = gpuMon.sample()
            assertTrue(gpuRepeat.isAvailable == gpu.isAvailable, "GPU cached handle stable")
            stoMon.invalidateBlockDriverCache()
            let stoRepeat = stoMon.sample(forceVolumeRefresh: false)
            assertTrue(stoRepeat.rootVolume != nil, "Storage cached driver refresh OK")

            var rBuf = RingBuffer<Int>(capacity: 4)
            for v in [10, 20, 30, 40, 50, 60] { rBuf.append(v) }
            assertTrue(rBuf.count == 4 && rBuf.startIndex == 0 && rBuf.endIndex == 4, "RingBuffer RAC bounds")
            assertTrue(rBuf[0] == 30 && rBuf[3] == 60, "RingBuffer RAC indexing after wrap")
            assertTrue(Array(rBuf) == rBuf.elements, "RingBuffer RAC iteration matches elements")
            assertTrue(rBuf.reversed() == [60, 50, 40, 30], "RingBuffer RAC reversed")
            assertTrue(Array(rBuf[1..<3]) == [40, 50], "RingBuffer RAC slice")
            rBuf.append(70)
            rBuf.append(80)
            assertTrue(Array(rBuf) == [50, 60, 70, 80], "RingBuffer RAC exact wrap to head 0")

            for _ in 0..<32 {
                _ = procMon.sample(topCount: 5)
            }
            let netRepeat = netMon.sample(includeDetails: true)
            assertTrue(netRepeat.downloadBytesPerSec >= 0 && netRepeat.uploadBytesPerSec >= 0, "Network reused buffers OK")

            let shaTempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpulse-sha256-opt07-\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: shaTempURL) }
            let emptyData = Data()
            try emptyData.write(to: shaTempURL)
            let emptyHash = try UpdateService.computeSHA256Hex(of: shaTempURL, chunkSize: 256 * 1024)
            assertTrue(emptyHash == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "Empty SHA-256 chunked")
            let bigPayload = Data((0..<700_000).map { UInt8($0 & 0xFF) })
            try bigPayload.write(to: shaTempURL)
            let expectedBigHash = SHA256.hash(data: bigPayload).map { String(format: "%02x", $0) }.joined()
            let computedBigHash = try UpdateService.computeSHA256Hex(of: shaTempURL, chunkSize: 256 * 1024)
            assertTrue(computedBigHash == expectedBigHash, "Chunked SHA-256 matches CryptoKit digest")

            // End-to-end downloadAsset with chunked URLProtocol verifying live progress updates + SHA-256
            let dlPayload = Data((0..<600_000).map { UInt8(($0 * 7) & 0xFF) })
            ChunkedDownloadStubProtocol.setPayload(dlPayload)
            let dlCfg = URLSessionConfiguration.ephemeral
            dlCfg.protocolClasses = [ChunkedDownloadStubProtocol.self]
            let dlService = UpdateService(session: URLSession(configuration: dlCfg))
            let dlRelease = UpdateRelease(
                version: SemVer(major: 2, minor: 0, patch: 0),
                tagName: "v2.0.0",
                title: "MacPulse v2.0.0",
                notes: "",
                htmlURL: URL(string: "https://example.test/release")!,
                assetURL: URL(string: "https://example.test/MacPulse.zip")!,
                assetName: "MacPulse.zip",
                assetKind: .zip,
                sha256URL: nil,
                publishedAt: nil
            )
            let dlDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpulse-dl-opt07-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dlDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dlDir) }

            let recorder = ProgressRecorder()
            let (dlFileURL, dlHex) = try await dlService.downloadAsset(for: dlRelease, into: dlDir) { value in
                recorder.record(value)
            }
            let expectedDlHash = SHA256.hash(data: dlPayload).map { String(format: "%02x", $0) }.joined()
            assertTrue(dlHex == expectedDlHash, "downloadAsset SHA-256 matches payload")
            assertTrue((try Data(contentsOf: dlFileURL)) == dlPayload, "downloadAsset file contents intact")
            let progressEvents = recorder.snapshot()
            assertTrue(progressEvents.contains(where: { $0 > 0 && $0 < 1.0 }), "downloadAsset emits intermediate progress (got \(progressEvents))")
            assertTrue(progressEvents.last == 1.0, "downloadAsset ends at 1.0 progress")
            print("✓ Sensors & IOKit Optimization Tests (OPT-04..OPT-07) OK")
        }

        // 14. OPT-10 (intervalo mínimo en CPUMonitor/NetworkMonitor y refrescos inmediatos sin ensuciar historiales)
        do {
            let opt10CPU = CPUMonitor(minimumSampleInterval: 0.25)
            let c1 = opt10CPU.sample(includePerCore: false)
            let c2 = opt10CPU.sample(includePerCore: false)
            assertTrue(c1 == c2, "CPUMonitor returns cached reading within 250 ms")
            let c3 = opt10CPU.sample(includePerCore: true)
            assertTrue(!c3.cores.isEmpty, "CPUMonitor populates per-core details without disturbing baseline")

            let opt10Net = NetworkMonitor(minimumSampleInterval: 0.25)
            let n1 = opt10Net.sample(includeDetails: false)
            let n2 = opt10Net.sample(includeDetails: false)
            assertTrue(n1 == n2, "NetworkMonitor returns cached reading within 250 ms")
            opt10Net.resetSessionTotals()
            let n3 = opt10Net.sample(includeDetails: false)
            assertTrue(n3.sessionDownloadBytes == 0 && n3.sessionUploadBytes == 0, "NetworkMonitor resetSessionTotals reflected immediately")

            try await Task.sleep(for: .milliseconds(280))
            let c4 = opt10CPU.sample(includePerCore: false)
            let c5 = opt10CPU.sample(includePerCore: true)
            assertTrue(!c5.cores.isEmpty, "CPUMonitor per-core upgrade after real delta populates cores")
            assertTrue(
                c5.totalUsage == c4.totalUsage && c5.userUsage == c4.userUsage && c5.systemUsage == c4.systemUsage,
                "CPUMonitor per-core upgrade preserves cached totals without short-window noise"
            )

            let n4 = opt10Net.sample(includeDetails: false)
            let n5 = opt10Net.sample(includeDetails: true)
            assertTrue(
                n5.downloadBytesPerSec == n4.downloadBytesPerSec && n5.uploadBytesPerSec == n4.uploadBytesPerSec,
                "NetworkMonitor detail upgrade preserves cached rates"
            )
            try await Task.sleep(for: .milliseconds(280))
            _ = opt10Net.sample(includeDetails: false)
            opt10Net.resetSessionTotals()
            let n6 = opt10Net.sample(includeDetails: true)
            assertTrue(
                n6.sessionDownloadBytes == 0 && n6.sessionUploadBytes == 0,
                "NetworkMonitor detail upgrade after reset keeps session totals at 0"
            )

            let stateOpt10 = await MainActor.run { () -> AppState in
                let s = AppState()
                s.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true, showGPU: true, showMemory: true, showDisk: true)
                s.isPopoverVisible = true
                s.isPopoverVisible = false
                s.isDetailWindowVisible = true
                return s
            }
            defer { Task { @MainActor in stateOpt10.stop() } }
            try await Task.sleep(for: .milliseconds(250))
            await MainActor.run {
                assertTrue(stateOpt10.cpuHistory.count == 0, "Immediate samples do not append cpuHistory")
                assertTrue(stateOpt10.networkDownloadHistory.count == 0, "Immediate samples do not append networkDownloadHistory")
                assertTrue(stateOpt10.gpuHistory.count == 0, "Immediate samples do not append gpuHistory")
                assertTrue(stateOpt10.memoryHistory.count == 0, "Immediate samples do not append memoryHistory")
                assertTrue(stateOpt10.diskReadHistory.count == 0, "Immediate samples do not append diskReadHistory")
                stateOpt10.stop()
            }

            // Verificar que despertar tras suspensión reprograma el timer a +1 s y no dispara tick vencido inmediato
            let wakeState = await MainActor.run { () -> AppState in
                let s = AppState()
                s.menuBarConfig = MenuBarConfig(showNetwork: true, showCPU: true)
                s.start()
                s.handleSystemPowerEvent(.screensDidSleep)
                return s
            }
            defer { Task { @MainActor in wakeState.stop() } }
            try await Task.sleep(for: .milliseconds(1150))
            await MainActor.run {
                wakeState.handleSystemPowerEvent(.screensDidWake)
            }
            try await Task.sleep(for: .milliseconds(250))
            await MainActor.run {
                assertTrue(wakeState.cpuHistory.count == 0, "Wake reschedules overdue timer without immediate CPU history spike")
                assertTrue(wakeState.networkDownloadHistory.count == 0, "Wake reschedules overdue timer without immediate network history spike")
                wakeState.stop()
            }
            print("✓ Sampling Coordination Tests (OPT-10) OK")
        }

        // 15. TVRemote (Protobuf/framing, identidad TLS + handshake mTLS real, Polo, WoL, opt-in y grace period)
        do {
            let msg1 = TVRemoteMessageCodec.encodeKeyInject(keyCode: .dpadUp, direction: .short)
            let msg2 = TVRemoteMessageCodec.encodeAppLinkLaunch("https://www.youtube.com")
            var framer = TVMessageFramer()
            var frames: [Data] = []
            let stream = msg1 + msg2
            for byte in stream {
                frames.append(contentsOf: try framer.append(Data([byte])))
            }
            assertTrue(frames.count == 2, "TVMessageFramer fragmented stream count")

            let editRaw = try framer.append(
                TVRemoteMessageCodec.encodeImeBatchEdit(imeCounter: 4, fieldCounter: 7, text: "", start: 0, end: 5)
            )
            assertTrue(editRaw.count == 1, "TVRemoteMessageCodec encodeImeBatchEdit frame count")

            let tvTempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpulse-tv-runner-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tvTempDir) }

            let tvStore = TVClientIdentityStore(directoryURL: tvTempDir)
            let tvIdentity = try tvStore.loadOrCreateIdentity()
            assertTrue(SecCertificateCreateWithData(nil, tvIdentity.certificateDER as CFData) != nil, "X.509 DER valid")

            assertTrue(try verifyMTLSHandshake(identity: tvIdentity), "TVClientIdentityStore real mTLS handshake ready")

            // Corrupted key must not overwrite valid cert
            let corruptDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpulse-tv-corrupt-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: corruptDir) }
            try FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
            let cURL = corruptDir.appendingPathComponent("client-cert.der")
            let kURL = corruptDir.appendingPathComponent("client-key.der")
            try tvIdentity.certificateDER.write(to: cURL)
            try Data([0xDE, 0xAD, 0xBE, 0xEF]).write(to: kURL)
            var corruptThrew = false
            do {
                _ = try TVClientIdentityStore(directoryURL: corruptDir).loadOrCreateIdentity()
            } catch {
                corruptThrew = true
            }
            assertTrue(corruptThrew, "Corrupted existing identity throws instead of overwriting")
            assertTrue((try Data(contentsOf: cURL)) == tvIdentity.certificateDER, "Valid cert preserved on load error")

            // Polo secret SHA-256
            let cMod = Data([0xAA, 0xBB]), cExp = Data([0x01, 0x00, 0x01])
            let sMod = Data([0xCC, 0xDD]), sExp = Data([0x01, 0x00, 0x01])
            let suffix = Data([0x12, 0x34])
            var h = SHA256()
            h.update(data: cMod); h.update(data: cExp); h.update(data: sMod); h.update(data: sExp); h.update(data: suffix)
            let expDigest = Data(h.finalize())
            let pin = String(format: "%02X%02X%02X", expDigest[0], suffix[0], suffix[1])
            let gotDigest = try TVClientIdentityStore.computePairingSecret(
                clientModulus: cMod, clientExponent: cExp, serverModulus: sMod, serverExponent: sExp, pairingCodeHex: pin
            )
            assertTrue(gotDigest == expDigest, "Polo pairing secret matches SHA-256 vector")

            // Wake-on-LAN
            let wolPacket = try WakeOnLANSender.magicPacket(macAddress: "10:20:30:40:50:60")
            assertTrue(wolPacket.count == 102 && wolPacket.prefix(6) == Data(repeating: 0xFF, count: 6), "WoL magic packet 102 bytes")
            assertTrue(WakeOnLANSender.normalizeMACAddress("invalid") == nil, "WoL rejects invalid MAC")

            // Opt-in + grace period
            let tvSuite = "com.macpulse.runner.tv.\(UUID().uuidString)"
            let tvDefaults = UserDefaults(suiteName: tvSuite)!
            tvDefaults.removePersistentDomain(forName: tvSuite)
            defer { tvDefaults.removePersistentDomain(forName: tvSuite) }
            let optInOK = await MainActor.run { () -> Bool in
                let ctrl = TVRemoteController(defaults: tvDefaults, gracePeriodSeconds: 0.1)
                defer { ctrl.stop() }
                ctrl.setExpandedUIActive(true)
                return !ctrl.isEnabled && !ctrl.isSessionOpen
            }
            assertTrue(optInOK, "TVRemote opt-in defaults off with zero connections")
            print("✓ TVRemoteTests (Protobuf, mTLS real, Polo, WoL, opt-in) OK")
        }

        print("\n✅ Todas las pruebas pasaron correctamente.")
    }
}
EOF

swiftc -Onone -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
    -I "$TEST_DIR" \
    -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework Security \
    -parse-as-library \
    "$TEST_DIR/MacPulseCore.o" \
    "$TEST_DIR/TestMain.swift" \
    -o "$TEST_DIR/MacPulseTestRunner"

"$TEST_DIR/MacPulseTestRunner"
