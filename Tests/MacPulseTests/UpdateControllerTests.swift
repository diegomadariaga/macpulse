import Foundation
import XCTest
@testable import MacPulseCore

private final class MockUpdateService: UpdateServicing, @unchecked Sendable {
    private let lock = NSLock()
    var releasesWebURL: URL = URL(string: "https://github.com/diegomadariaga/macpulse/releases/latest")!
    var requiresCryptographicSignature: Bool = false

    private var _fetchHandler: (@Sendable (String, String?, Data?) async throws -> ReleaseFetchResult)?
    private var _downloadError: Error?
    private var _checksumError: Error?
    private var _signatureError: Error?
    private var _fetchCalls: Int = 0
    private var _receivedETags: [String?] = []
    private var _installCalls: Int = 0
    private var _verifySignatureCalls: Int = 0

    func setFetchHandler(_ handler: @escaping @Sendable (String, String?, Data?) async throws -> ReleaseFetchResult) {
        lock.withLock { _fetchHandler = handler }
    }

    func setDownloadError(_ error: Error?) {
        lock.withLock { _downloadError = error }
    }

    func setChecksumError(_ error: Error?) {
        lock.withLock { _checksumError = error }
    }

    func setSignatureError(_ error: Error?) {
        lock.withLock { _signatureError = error }
    }

    var fetchCalls: Int { lock.withLock { _fetchCalls } }
    var receivedETags: [String?] { lock.withLock { _receivedETags } }
    var installCalls: Int { lock.withLock { _installCalls } }
    var verifySignatureCalls: Int { lock.withLock { _verifySignatureCalls } }

    func fetchLatestReleaseConditional(
        currentVersion: String,
        etag: String?,
        cachedPayload: Data?
    ) async throws -> ReleaseFetchResult {
        let handler = lock.withLock { () -> (@Sendable (String, String?, Data?) async throws -> ReleaseFetchResult)? in
            _fetchCalls += 1
            _receivedETags.append(etag)
            return _fetchHandler
        }
        guard let handler else {
            throw UpdateError.invalidResponse
        }
        return try await handler(currentVersion, etag, cachedPayload)
    }

    func downloadAsset(
        for release: UpdateRelease,
        into directory: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (fileURL: URL, sha256Hex: String) {
        if let err = lock.withLock({ _downloadError }) {
            throw err
        }
        let archiveURL = directory.appendingPathComponent(release.assetName)
        try Data("fake-archive".utf8).write(to: archiveURL)
        onProgress(1.0)
        return (archiveURL, String(repeating: "a", count: 64))
    }

    func verifyChecksum(computedHex: String, sha256URL: URL) async throws {
        if let err = lock.withLock({ _checksumError }) {
            throw err
        }
    }

    func verifyEd25519Signature(of fileURL: URL, signatureURL: URL) async throws {
        let err = lock.withLock { () -> Error? in
            _verifySignatureCalls += 1
            return _signatureError
        }
        if let err {
            throw err
        }
    }

    func extractAppBundle(from archiveURL: URL, kind: UpdateAssetKind, into stagingDirectory: URL) throws -> URL {
        let appURL = stagingDirectory.appendingPathComponent("extracted/MacPulse.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        return appURL
    }

    func launchInstallerAndRelaunch(
        newAppURL: URL,
        targetAppURL: URL,
        stagingDirectory: URL,
        currentPID: Int32,
        openExecutablePath: String,
        relaunchDelaySeconds: Double,
        relaunchRetryDelaySeconds: Double,
        maxRelaunchAttempts: Int
    ) throws {
        lock.withLock { _installCalls += 1 }
    }
}

final class UpdateControllerTests: XCTestCase {
    private func makeRelease(
        version: String,
        sha256URL: URL? = URL(string: "https://example.test/MacPulse.zip.sha256"),
        signatureURL: URL? = nil
    ) -> UpdateRelease {
        UpdateRelease(
            version: SemVer(version)!,
            tagName: "v\(version)",
            title: "MacPulse v\(version)",
            notes: "",
            htmlURL: URL(string: "https://example.test/releases/v\(version)")!,
            assetURL: URL(string: "https://example.test/MacPulse.zip")!,
            assetName: "MacPulse.zip",
            assetKind: .zip,
            sha256URL: sha256URL,
            signatureURL: signatureURL,
            publishedAt: nil
        )
    }

    private func makeIsolatedContext() -> (defaults: UserDefaults, suite: String, appDir: URL, appURL: URL) {
        let suite = "com.macpulse.tests.updatectrl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let appDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-ctrl-app-\(UUID().uuidString)", isDirectory: true)
        let appURL = appDir.appendingPathComponent("MacPulse.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        return (defaults, suite, appDir, appURL)
    }

    @MainActor
    private func waitUntilNotBusy(_ controller: UpdateController) async {
        // Dar al menos un turno al Task hijo para arrancar y cambiar status a .checking/.downloading
        await Task.yield()
        for _ in 0..<80 {
            if !controller.isBusy && controller.status != .idle { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    @MainActor
    private func waitForFetchCount(_ mock: MockUpdateService, atLeast expected: Int) async {
        for _ in 0..<80 {
            if mock.fetchCalls >= expected { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    @MainActor
    private func waitUntilSettled(_ controller: UpdateController) async {
        for _ in 0..<80 {
            if !controller.isBusy { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    @MainActor
    func testSkippedVersionIsIgnoredInBackgroundAndAutoUpdateUntilNewerOrManual() async throws {
        let (defaults, suite, appDir, appURL) = makeIsolatedContext()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: appDir)
        }

        let mock = MockUpdateService()
        let v2 = makeRelease(version: "2.0.0")
        let v21 = makeRelease(version: "2.1.0")
        mock.setFetchHandler { _, _, _ in
            ReleaseFetchResult(release: v2, etag: "\"e1\"", rawPayload: Data("{}".utf8), wasNotModified: false)
        }

        let controller = UpdateController(
            service: mock,
            defaults: defaults,
            bundleURL: appURL,
            currentVersionString: "1.5.0"
        )
        controller.skipVersion(v2)
        controller.autoUpdateEnabled = true

        controller.checkForUpdates(userInitiated: false)
        await waitForFetchCount(mock, atLeast: 1)
        await waitUntilSettled(controller)
        XCTAssertEqual(controller.status, .idle, "Versión omitida no debe mostrarse ni auto-instalarse en fondo")
        XCTAssertEqual(mock.installCalls, 0)

        var prompts = 0
        controller.onPromptUserForUpdate = { _ in prompts += 1 }
        controller.checkForUpdates(userInitiated: true)
        await waitForFetchCount(mock, atLeast: 2)
        await waitUntilSettled(controller)
        XCTAssertEqual(controller.status, .available(v2), "Chequeo manual sí debe mostrar la versión omitida")
        XCTAssertEqual(prompts, 1)

        // Cuando aparece una versión más nueva, el chequeo de fondo sí la detecta
        mock.setFetchHandler { _, _, _ in
            ReleaseFetchResult(release: v21, etag: "\"e2\"", rawPayload: Data("{}".utf8), wasNotModified: false)
        }
        controller.autoUpdateEnabled = false
        controller.checkForUpdates(userInitiated: false)
        await waitForFetchCount(mock, atLeast: 3)
        await waitUntilSettled(controller)
        XCTAssertEqual(controller.status, .available(v21))
    }

    @MainActor
    func testNetworkErrorIsSilentInBackgroundAndVisibleWhenUserInitiated() async throws {
        let (defaults, suite, appDir, appURL) = makeIsolatedContext()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: appDir)
        }

        let mock = MockUpdateService()
        mock.setFetchHandler { _, _, _ in
            throw UpdateError.networkFailure("offline")
        }

        let controller = UpdateController(
            service: mock,
            defaults: defaults,
            bundleURL: appURL,
            currentVersionString: "1.5.0"
        )

        controller.checkForUpdates(userInitiated: false)
        await waitForFetchCount(mock, atLeast: 1)
        await waitUntilSettled(controller)
        XCTAssertEqual(controller.status, .idle)

        controller.checkForUpdates(userInitiated: true)
        await waitForFetchCount(mock, atLeast: 2)
        await waitUntilSettled(controller)
        if case .error(let msg) = controller.status {
            XCTAssertTrue(msg.contains("offline"))
        } else {
            XCTFail("Se esperaba .error en chequeo manual fallido, obtenido: \(controller.status)")
        }

        controller.dismissError()
        XCTAssertEqual(controller.status, .idle)
    }

    @MainActor
    func testInstallRejectsMissingChecksumAndSignatureAndChecksumMismatch() async throws {
        let (defaults, suite, appDir, appURL) = makeIsolatedContext()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: appDir)
        }

        let mock = MockUpdateService()
        let controller = UpdateController(
            service: mock,
            defaults: defaults,
            bundleURL: appURL,
            currentVersionString: "1.5.0"
        )

        // 1. Falta .sha256 -> rechazar
        let noSha = makeRelease(version: "2.0.0", sha256URL: nil)
        controller.installUpdate(noSha)
        await waitUntilNotBusy(controller)
        XCTAssertEqual(controller.status, .error(UpdateError.missingChecksum.localizedDescription))
        XCTAssertEqual(mock.installCalls, 0)

        // 2. Clave Ed25519 configurada pero falta .sig -> rechazar
        controller.dismissError()
        mock.requiresCryptographicSignature = true
        let noSig = makeRelease(version: "2.0.0", signatureURL: nil)
        controller.installUpdate(noSig)
        await waitUntilNotBusy(controller)
        XCTAssertEqual(controller.status, .error(UpdateError.missingSignature.localizedDescription))
        XCTAssertEqual(mock.installCalls, 0)

        // 3. Firma Ed25519 inválida -> rechazar
        controller.dismissError()
        let withSig = makeRelease(
            version: "2.0.0",
            signatureURL: URL(string: "https://example.test/MacPulse.zip.sig")
        )
        mock.setSignatureError(UpdateError.invalidSignature)
        controller.installUpdate(withSig)
        await waitUntilNotBusy(controller)
        XCTAssertEqual(controller.status, .error(UpdateError.invalidSignature.localizedDescription))
        XCTAssertEqual(mock.verifySignatureCalls, 1)
        XCTAssertEqual(mock.installCalls, 0)

        // 4. SHA-256 mismatch -> rechazar
        controller.dismissError()
        mock.requiresCryptographicSignature = false
        mock.setSignatureError(nil)
        mock.setChecksumError(UpdateError.checksumMismatch(expected: "abc", actual: "def"))
        controller.installUpdate(withSig)
        await waitUntilNotBusy(controller)
        XCTAssertEqual(
            controller.status,
            .error(UpdateError.checksumMismatch(expected: "abc", actual: "def").localizedDescription)
        )
        XCTAssertEqual(mock.installCalls, 0)
    }

    @MainActor
    func testETagPersistedAndReusedAndConcurrencyGuardIgnoresOverlappingChecks() async throws {
        let (defaults, suite, appDir, appURL) = makeIsolatedContext()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: appDir)
        }

        let mock = MockUpdateService()
        let v2 = makeRelease(version: "2.0.0")
        let cachedJSON = Data("{\"tag_name\":\"v2.0.0\"}".utf8)
        mock.setFetchHandler { _, incomingETag, _ in
            try await Task.sleep(for: .milliseconds(80))
            if incomingETag == "\"etag-v2\"" {
                return ReleaseFetchResult(release: v2, etag: incomingETag, rawPayload: cachedJSON, wasNotModified: true)
            }
            return ReleaseFetchResult(release: v2, etag: "\"etag-v2\"", rawPayload: cachedJSON, wasNotModified: false)
        }

        let controller = UpdateController(
            service: mock,
            defaults: defaults,
            bundleURL: appURL,
            currentVersionString: "1.5.0"
        )

        // Lanzar dos chequeos simultáneos: el segundo debe ignorarse por isBusy
        controller.checkForUpdates(userInitiated: false)
        await waitForFetchCount(mock, atLeast: 1)
        controller.checkForUpdates(userInitiated: false)
        await waitUntilSettled(controller)
        XCTAssertEqual(mock.fetchCalls, 1)
        XCTAssertEqual(mock.receivedETags, [nil])

        // Segundo chequeo tras finalizar: debe enviar If-None-Match con el ETag cacheado
        controller.checkForUpdates(userInitiated: false)
        await waitForFetchCount(mock, atLeast: 2)
        await waitUntilSettled(controller)
        XCTAssertEqual(mock.fetchCalls, 2)
        XCTAssertEqual(mock.receivedETags, [nil, "\"etag-v2\""])
        XCTAssertEqual(controller.availableRelease, v2)
    }
}
