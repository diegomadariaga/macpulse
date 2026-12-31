import XCTest
import CryptoKit
@testable import MacPulseCore

final class UpdateTests: XCTestCase {
    func testSemVerParsingAndComparison() {
        XCTAssertEqual(SemVer("v1.2.3"), SemVer(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(SemVer("1.2.3+build.9"), SemVer(major: 1, minor: 2, patch: 3))
        XCTAssertNil(SemVer("invalid"))
        XCTAssertNil(SemVer("1.2"))

        XCTAssertLessThan(SemVer("1.0.0")!, SemVer("1.0.1")!)
        XCTAssertLessThan(SemVer("1.0.9")!, SemVer("1.1.0")!)
        XCTAssertLessThan(SemVer("1.9.9")!, SemVer("2.0.0")!)
        XCTAssertLessThan(SemVer("1.2.0-beta.1")!, SemVer("1.2.0")!)
        XCTAssertLessThan(SemVer("1.2.0-beta.1")!, SemVer("1.2.0-beta.2")!)
        XCTAssertLessThan(SemVer("1.2.0-alpha.9")!, SemVer("1.2.0-beta.1")!)
    }

    func testParseGitHubReleasePrefersZipAndMatchesSha() throws {
        let json = """
            {
              "tag_name": "v1.3.0",
              "name": "MacPulse v1.3.0",
              "body": "Mejoras de rendimiento",
              "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.3.0",
              "draft": false,
              "published_at": "2026-12-09T14:00:00Z",
              "assets": [
                {
                  "name": "MacPulse.dmg",
                  "browser_download_url": "https://example.com/MacPulse.dmg"
                },
                {
                  "name": "MacPulse.dmg.sha256",
                  "browser_download_url": "https://example.com/MacPulse.dmg.sha256"
                },
                {
                  "name": "MacPulse.zip",
                  "browser_download_url": "https://example.com/MacPulse.zip"
                },
                {
                  "name": "MacPulse.zip.sha256",
                  "browser_download_url": "https://example.com/MacPulse.zip.sha256"
                }
              ]
            }
            """

        let release = try UpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.version, SemVer("1.3.0"))
        XCTAssertEqual(release.assetKind, .zip)
        XCTAssertEqual(release.assetName, "MacPulse.zip")
        XCTAssertEqual(release.sha256URL?.absoluteString, "https://example.com/MacPulse.zip.sha256")
    }

    func testParseGitHubReleaseFallsBackToDmg() throws {
        let json = """
            {
              "tag_name": "v1.1.0",
              "name": "MacPulse v1.1.0",
              "body": "",
              "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.1.0",
              "draft": false,
              "assets": [
                {
                  "name": "MacPulse.dmg",
                  "browser_download_url": "https://example.com/MacPulse.dmg"
                },
                {
                  "name": "MacPulse.dmg.sha256",
                  "browser_download_url": "https://example.com/MacPulse.dmg.sha256"
                }
              ]
            }
            """

        let release = try UpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.assetKind, .dmg)
        XCTAssertEqual(release.assetName, "MacPulse.dmg")
        XCTAssertEqual(release.sha256URL?.absoluteString, "https://example.com/MacPulse.dmg.sha256")
    }

    func testSHA256TextParsing() {
        let validHash = String(repeating: "a", count: 64)
        XCTAssertEqual(UpdateService.parseSHA256Text("\(validHash)  MacPulse.zip\n"), validHash)
        XCTAssertEqual(UpdateService.parseSHA256Text(validHash.uppercased()), validHash)
        XCTAssertNil(UpdateService.parseSHA256Text("not-a-hash"))
    }

    func testInstallTargetValidationRejectsNonAppAndTranslocation() {
        let cliBinary = URL(fileURLWithPath: "/Users/test/.build/debug/MacPulse")
        if case .success = UpdateService.validateInstallTarget(bundleURL: cliBinary) {
            XCTFail("Expected non-.app path to be rejected")
        }

        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/1234/d/MacPulse.app")
        if case .success = UpdateService.validateInstallTarget(bundleURL: translocated) {
            XCTFail("Expected translocated path to be rejected")
        }
    }

    func testComputeSHA256HexInChunks() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-sha256-test-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let payload = Data((0..<700_000).map { UInt8($0 & 0xFF) })
        try payload.write(to: tempURL)

        let expected = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let computed = try UpdateService.computeSHA256Hex(of: tempURL, chunkSize: 256 * 1024)
        XCTAssertEqual(computed, expected)
    }

    func testDownloadAssetReportsProgressAndComputesSHA256() async throws {
        let payload = Data((0..<600_000).map { UInt8(($0 * 7) & 0xFF) })
        ChunkedDownloadStubProtocol.setPayload(payload)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChunkedDownloadStubProtocol.self]
        let session = URLSession(configuration: config)
        let service = UpdateService(session: session)

        let release = UpdateRelease(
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

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-dl-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let recorder = ProgressRecorder()
        let (fileURL, sha256Hex) = try await service.downloadAsset(for: release, into: stagingDir) { value in
            recorder.record(value)
        }

        let expected = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(sha256Hex, expected)
        XCTAssertEqual(try Data(contentsOf: fileURL), payload)

        let values = recorder.snapshot()
        XCTAssertTrue(values.contains(where: { $0 > 0 && $0 < 1.0 }), "Expected intermediate progress updates, got \(values)")
        XCTAssertEqual(values.last, 1.0)
    }

    func testInstallerScriptReplacesBundleAndRetriesRelaunchWithNewInstance() async throws {
        let script = UpdateService.makeInstallerScript()
        XCTAssertTrue(script.contains("\"$OPEN_BIN\" -n \"$TARGET_APP\""), "Installer script must launch with -n")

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
        try "1.0.0".write(
            to: targetAppURL.appendingPathComponent("version.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "2.0.0".write(
            to: newAppURL.appendingPathComponent("version.txt"),
            atomically: true,
            encoding: .utf8
        )

        let callsLogURL = rootDir.appendingPathComponent("open-calls.log")
        let countFileURL = rootDir.appendingPathComponent("open-count.txt")
        let doneFlagURL = rootDir.appendingPathComponent("relaunch-succeeded.flag")
        let mockOpenURL = rootDir.appendingPathComponent("mock-open.sh")

        // Simula el error -600 (procNotFound) de LaunchServices en el primer intento y éxito en el segundo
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

        let service = UpdateService()
        try service.launchInstallerAndRelaunch(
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

        XCTAssertTrue(fm.fileExists(atPath: doneFlagURL.path), "Expected mock open to succeed after retry")
        XCTAssertFalse(fm.fileExists(atPath: stagingDir.path), "Expected staging directory to be cleaned up")

        let backupURL = appsDir.appendingPathComponent(".MacPulse.app.backup.\(oldPID)")
        XCTAssertFalse(fm.fileExists(atPath: backupURL.path), "Expected backup bundle to be removed")

        let installedVersion = try String(
            contentsOf: targetAppURL.appendingPathComponent("version.txt"),
            encoding: .utf8
        )
        XCTAssertEqual(installedVersion, "2.0.0")

        let logLines = try String(contentsOf: callsLogURL, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        XCTAssertEqual(logLines, ["-n \(targetAppURL.path)", "-n \(targetAppURL.path)"])
    }

    func testReleaseNotesParserFormatsReleasePleaseMarkdown() {
        let raw = """
            ## [1.4.1](https://github.com/diegomadariaga/macpulse/compare/v1.4.0...v1.4.1) (2026-12-18)


            ### Bug Fixes

            * **tests:** isolate withPreservedUserDefaults on MainActor for Swift 6 ([3eb7677](https://github.com/diegomadariaga/macpulse/commit/3eb767707a3f7f3109cfe68a898e655177d9eea6))
            * **updates:** relaunch with open -n and retry after install ([19be934](https://github.com/diegomadariaga/macpulse/commit/19be934fe118696697138549a60f39f19cbb3471))


            ### Performance Improvements

            * cache IOKit handles, reuse buffers, and optimize downloads ([729c778](https://github.com/diegomadariaga/macpulse/commit/729c778bdaf841024592e89e3a58a643fb43f2c4))
            """

        let blocks = ReleaseNotesParser.parse(raw, releaseTag: "v1.4.1")
        XCTAssertEqual(
            blocks,
            [
                .heading(level: 3, text: "Bug Fixes"),
                .bulletItem(
                    text:
                        "**tests:** isolate withPreservedUserDefaults on MainActor for Swift 6 ([3eb7677](https://github.com/diegomadariaga/macpulse/commit/3eb767707a3f7f3109cfe68a898e655177d9eea6))",
                    indentLevel: 0
                ),
                .bulletItem(
                    text:
                        "**updates:** relaunch with open -n and retry after install ([19be934](https://github.com/diegomadariaga/macpulse/commit/19be934fe118696697138549a60f39f19cbb3471))",
                    indentLevel: 0
                ),
                .heading(level: 3, text: "Performance Improvements"),
                .bulletItem(
                    text:
                        "cache IOKit handles, reuse buffers, and optimize downloads ([729c778](https://github.com/diegomadariaga/macpulse/commit/729c778bdaf841024592e89e3a58a643fb43f2c4))",
                    indentLevel: 0
                )
            ])
    }

    func testReleaseNotesParserHandlesParagraphsNestedListsAndCompareLinks() {
        let raw = """
            <!-- generated -->
            # v1.5.0

            Primera línea del resumen
            segunda línea del resumen.

            ---

            - Cambio principal
              - Subcambio indentado
            1. Primer paso
            2. Segundo paso

            **Full Changelog**: https://github.com/diegomadariaga/macpulse/compare/v1.4.1...v1.5.0
            """

        let blocks = ReleaseNotesParser.parse(raw, releaseTag: "v1.5.0")
        XCTAssertEqual(
            blocks,
            [
                .paragraph(text: "Primera línea del resumen segunda línea del resumen."),
                .bulletItem(text: "Cambio principal", indentLevel: 0),
                .bulletItem(text: "Subcambio indentado", indentLevel: 1),
                .orderedItem(number: 1, text: "Primer paso", indentLevel: 0),
                .orderedItem(number: 2, text: "Segundo paso", indentLevel: 0),
                .paragraph(
                    text: "**Full Changelog**: [v1.4.1...v1.5.0](https://github.com/diegomadariaga/macpulse/compare/v1.4.1...v1.5.0)"
                )
            ])
    }

    func testReleaseNotesParserEmptyInput() {
        XCTAssertTrue(ReleaseNotesParser.parse("   \n\n  ", releaseTag: "v1.4.1").isEmpty)
        XCTAssertTrue(ReleaseNotesParser.parse("## [1.4.1](https://example.com) (2026-12-18)", releaseTag: "v1.4.1").isEmpty)
    }

    @MainActor
    func testBackgroundCheckDoesNotPromptWhileUserInitiatedCheckDoes() async throws {
        let releaseJSON = """
            {
              "tag_name": "v9.9.9",
              "name": "MacPulse v9.9.9",
              "body": "Prueba",
              "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v9.9.9",
              "draft": false,
              "assets": [
                {
                  "name": "MacPulse.zip",
                  "browser_download_url": "https://example.test/MacPulse.zip"
                }
              ]
            }
            """
        ChunkedDownloadStubProtocol.setPayload(Data(releaseJSON.utf8), contentType: "application/json")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ChunkedDownloadStubProtocol.self]
        let session = URLSession(configuration: config)
        let service = UpdateService(session: session)

        let suiteName = "macpulse.update.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = UpdateController(service: service, defaults: defaults)
        var promptCount = 0
        controller.onPromptUserForUpdate = { _ in
            promptCount += 1
        }

        controller.checkForUpdates(userInitiated: false)
        for _ in 0..<40 {
            if controller.availableRelease != nil && !controller.isBusy { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(controller.availableRelease?.tagName, "v9.9.9")
        XCTAssertEqual(promptCount, 0, "Un chequeo automático en segundo plano no debe abrir el diálogo modal/ventana")

        controller.checkForUpdates(userInitiated: true)
        for _ in 0..<40 {
            if promptCount > 0 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(promptCount, 1, "Un chequeo iniciado por el usuario sí debe invocar onPromptUserForUpdate")
    }

    func testParseGitHubReleaseExtractsOptionalSignatureURL() throws {
        let json = """
            {
              "tag_name": "v1.6.0",
              "name": "MacPulse v1.6.0",
              "body": "Firmado",
              "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v1.6.0",
              "draft": false,
              "assets": [
                {
                  "name": "MacPulse.zip",
                  "browser_download_url": "https://example.com/MacPulse.zip"
                },
                {
                  "name": "MacPulse.zip.sha256",
                  "browser_download_url": "https://example.com/MacPulse.zip.sha256"
                },
                {
                  "name": "MacPulse.zip.sig",
                  "browser_download_url": "https://example.com/MacPulse.zip.sig"
                }
              ]
            }
            """
        let release = try UpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.sha256URL?.absoluteString, "https://example.com/MacPulse.zip.sha256")
        XCTAssertEqual(release.signatureURL?.absoluteString, "https://example.com/MacPulse.zip.sig")
    }

    func testEd25519SignatureVerificationAcceptsValidAndRejectsTampered() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let payload = Data("macpulse-update-payload".utf8)
        let signature = try privateKey.signature(for: payload)

        // Firma en Base64 UTF-8 y en binario crudo deben ser válidas
        XCTAssertNoThrow(
            try UpdateService.verifyEd25519SignatureData(
                Data((signature.base64EncodedString() + "\n").utf8),
                for: payload,
                publicKeyBase64: publicKeyBase64
            )
        )
        XCTAssertNoThrow(
            try UpdateService.verifyEd25519SignatureData(
                signature,
                for: payload,
                publicKeyBase64: publicKeyBase64
            )
        )

        // Payload alterado debe fallar con invalidSignature
        XCTAssertThrowsError(
            try UpdateService.verifyEd25519SignatureData(
                Data(signature.base64EncodedString().utf8),
                for: Data("tampered-payload".utf8),
                publicKeyBase64: publicKeyBase64
            )
        ) { error in
            XCTAssertEqual(error as? UpdateError, .invalidSignature)
        }
    }

    func testValidateExtractedAppBundleVerifiesCodeSignature() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("macpulse-codesign-test-\(UUID().uuidString)", isDirectory: true)
        let appURL = tempDir.appendingPathComponent("MacPulse.app", isDirectory: true)
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let execURL = macOSDir.appendingPathComponent("MacPulse")
        try "#!/bin/sh\nexit 0\n".write(to: execURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let plist: [String: Any] = [
            "CFBundleIdentifier": UpdateService.expectedBundleIdentifier,
            "CFBundleExecutable": "MacPulse",
            "CFBundleName": "MacPulse",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0.0"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))

        // Sin firmar -> debe lanzar invalidCodeSignature
        XCTAssertThrowsError(try UpdateService.validateExtractedAppBundle(at: appURL)) { error in
            guard case .invalidCodeSignature? = error as? UpdateError else {
                XCTFail("Se esperaba invalidCodeSignature, obtenido: \(error)")
                return
            }
        }

        // Firmado ad-hoc -> debe pasar
        try UpdateService.runProcess("/usr/bin/codesign", arguments: ["--force", "--deep", "--sign", "-", appURL.path])
        XCTAssertNoThrow(try UpdateService.validateExtractedAppBundle(at: appURL))

        // Modificar binario después de firmar -> debe fallar
        try "#!/bin/sh\necho tampered\n".write(to: execURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try UpdateService.validateExtractedAppBundle(at: appURL)) { error in
            guard case .invalidCodeSignature? = error as? UpdateError else {
                XCTFail("Se esperaba invalidCodeSignature tras alteración, obtenido: \(error)")
                return
            }
        }
    }

    func testRunProcessDrainsLargeStderrWithoutDeadlockAndEnforcesTimeout() throws {
        // Escribir >128 KB en stderr (doble del buffer de pipe POSIX en macOS) y salir con código 1
        XCTAssertThrowsError(
            try UpdateService.runProcess(
                "/bin/sh",
                arguments: ["-c", "dd if=/dev/zero bs=1024 count=160 2>/dev/null | tr '\\0' 'E' >&2; exit 1"],
                timeout: 5.0
            )
        ) { error in
            guard case .extractionFailed(let detail)? = error as? UpdateError else {
                XCTFail("Se esperaba extractionFailed, obtenido: \(error)")
                return
            }
            XCTAssertTrue(detail.hasPrefix("EEEE"))
        }

        // Timeout defensivo sobre proceso colgado
        let start = Date()
        XCTAssertThrowsError(
            try UpdateService.runProcess("/bin/sleep", arguments: ["5"], timeout: 0.2)
        ) { error in
            guard case .extractionFailed(let detail)? = error as? UpdateError else {
                XCTFail("Se esperaba extractionFailed por timeout, obtenido: \(error)")
                return
            }
            XCTAssertTrue(detail.contains("Tiempo de espera agotado"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3.0)
    }

    func testFetchLatestReleaseConditionalUsesETagAndHandles304AndCorruptCache() async throws {
        let releaseJSON = """
            {
              "tag_name": "v2.5.0",
              "name": "MacPulse v2.5.0",
              "body": "ETag test",
              "html_url": "https://github.com/diegomadariaga/macpulse/releases/tag/v2.5.0",
              "draft": false,
              "assets": [
                {
                  "name": "MacPulse.zip",
                  "browser_download_url": "https://example.test/MacPulse.zip"
                },
                {
                  "name": "MacPulse.zip.sha256",
                  "browser_download_url": "https://example.test/MacPulse.zip.sha256"
                }
              ]
            }
            """
        let payloadData = Data(releaseJSON.utf8)

        ConditionalETagStubProtocol.configure(payload: payloadData, etag: "\"abc-123\"")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConditionalETagStubProtocol.self]
        let service = UpdateService(session: URLSession(configuration: config), signingPublicKeyBase64: nil)

        // 1. Primera consulta sin ETag -> 200 OK
        let first = try await service.fetchLatestReleaseConditional(
            currentVersion: "1.5.0",
            etag: nil,
            cachedPayload: nil
        )
        XCTAssertFalse(first.wasNotModified)
        XCTAssertEqual(first.etag, "\"abc-123\"")
        XCTAssertEqual(first.release.tagName, "v2.5.0")

        // 2. Segunda consulta con ETag -> 304 Not Modified usando caché local
        let second = try await service.fetchLatestReleaseConditional(
            currentVersion: "1.5.0",
            etag: first.etag,
            cachedPayload: first.rawPayload
        )
        XCTAssertTrue(second.wasNotModified)
        XCTAssertEqual(second.release.tagName, "v2.5.0")
        XCTAssertEqual(ConditionalETagStubProtocol.seenIfNoneMatchHeaders.last ?? nil, "\"abc-123\"")

        // 3. Si la caché está corrupta y el servidor responde 304 -> reintenta sin If-None-Match y recupera 200 OK
        let third = try await service.fetchLatestReleaseConditional(
            currentVersion: "1.5.0",
            etag: "\"abc-123\"",
            cachedPayload: Data("corrupt-json".utf8)
        )
        XCTAssertFalse(third.wasNotModified)
        XCTAssertEqual(third.release.tagName, "v2.5.0")
        XCTAssertEqual(ConditionalETagStubProtocol.seenIfNoneMatchHeaders.last ?? "present", nil)
    }
}

private final class ConditionalETagStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var stubPayload = Data()
    private nonisolated(unsafe) static var stubETag = ""
    private nonisolated(unsafe) static var headers: [String?] = []

    static func configure(payload: Data, etag: String) {
        lock.withLock {
            stubPayload = payload
            stubETag = etag
            headers = []
        }
    }

    static var seenIfNoneMatchHeaders: [String?] {
        lock.withLock { headers }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let ifNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
        let (payload, etag) = Self.lock.withLock { () -> (Data, String) in
            Self.headers.append(ifNoneMatch)
            return (Self.stubPayload, Self.stubETag)
        }

        if ifNoneMatch == etag {
            let response = HTTPURLResponse(
                url: url,
                statusCode: 304,
                httpVersion: "HTTP/1.1",
                headerFields: ["ETag": etag]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": "application/json",
                "ETag": etag
            ]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class ProgressRecorder: @unchecked Sendable {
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

private final class ChunkedDownloadStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var stubPayload = Data()
    private nonisolated(unsafe) static var stubContentType: String?

    static func setPayload(_ data: Data, contentType: String? = nil) {
        lock.lock()
        stubPayload = data
        stubContentType = contentType
        lock.unlock()
    }

    private static func currentPayload() -> (Data, String?) {
        lock.lock()
        defer { lock.unlock() }
        return (stubPayload, stubContentType)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (payload, contentType) = Self.currentPayload()
        guard let url = request.url else { return }
        var headers: [String: String] = ["Content-Length": "\(payload.count)"]
        if let contentType {
            headers["Content-Type"] = contentType
        }
        guard
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )
        else {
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
