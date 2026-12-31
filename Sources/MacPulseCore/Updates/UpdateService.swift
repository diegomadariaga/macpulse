import Foundation
import CryptoKit

/// Protocolo para desacoplar `UpdateController` de la red y procesos en pruebas unitarias.
public protocol UpdateServicing: Sendable {
    var releasesWebURL: URL { get }
    var requiresCryptographicSignature: Bool { get }
    func fetchLatestReleaseConditional(
        currentVersion: String,
        etag: String?,
        cachedPayload: Data?
    ) async throws -> ReleaseFetchResult
    func downloadAsset(
        for release: UpdateRelease,
        into directory: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (fileURL: URL, sha256Hex: String)
    func verifyChecksum(computedHex: String, sha256URL: URL) async throws
    func verifyEd25519Signature(of fileURL: URL, signatureURL: URL) async throws
    func extractAppBundle(from archiveURL: URL, kind: UpdateAssetKind, into stagingDirectory: URL) throws -> URL
    func launchInstallerAndRelaunch(
        newAppURL: URL,
        targetAppURL: URL,
        stagingDirectory: URL,
        currentPID: Int32,
        openExecutablePath: String,
        relaunchDelaySeconds: Double,
        relaunchRetryDelaySeconds: Double,
        maxRelaunchAttempts: Int
    ) throws
}

/// Servicio encargado de consultar GitHub Releases, descargar, verificar SHA-256 y Ed25519,
/// extraer MacPulse.app, validar su firma de código y lanzar el proceso auxiliar de reemplazo y reinicio.
public struct UpdateService: UpdateServicing {
    public static let defaultRepository = "diegomadariaga/macpulse"
    public static let expectedBundleIdentifier = "com.diegomadariaga.macpulse"
    public static let signingPublicKeyInfoPlistKey = "MacPulseUpdatePublicKey"

    public let repository: String
    public let signingPublicKeyBase64: String?
    private let session: URLSession

    public init(
        repository: String = UpdateService.defaultRepository,
        session: URLSession = .shared,
        signingPublicKeyBase64: String? = UpdateService.configuredSigningPublicKeyBase64()
    ) {
        self.repository = repository
        self.session = session
        let trimmed = signingPublicKeyBase64?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.signingPublicKeyBase64 = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    public static func configuredSigningPublicKeyBase64(from bundle: Bundle = .main) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: signingPublicKeyInfoPlistKey) as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var requiresCryptographicSignature: Bool {
        signingPublicKeyBase64 != nil
    }

    public var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    public var releasesWebURL: URL {
        URL(string: "https://github.com/\(repository)/releases/latest")!
    }

    // MARK: - Consulta de último release

    public func fetchLatestRelease(currentVersion: String) async throws -> UpdateRelease {
        try await fetchLatestReleaseConditional(
            currentVersion: currentVersion,
            etag: nil,
            cachedPayload: nil
        ).release
    }

    public func fetchLatestReleaseConditional(
        currentVersion: String,
        etag: String?,
        cachedPayload: Data?
    ) async throws -> ReleaseFetchResult {
        var request = URLRequest(url: latestReleaseAPIURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("MacPulse/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty, cachedPayload != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        request.timeoutInterval = 15

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }

        if http.statusCode == 304 {
            if let cachedPayload, let cachedRelease = try? Self.parseGitHubReleaseJSON(cachedPayload) {
                return ReleaseFetchResult(
                    release: cachedRelease,
                    etag: http.value(forHTTPHeaderField: "ETag") ?? etag,
                    rawPayload: cachedPayload,
                    wasNotModified: true
                )
            }
            // Caché ausente o corrupta: reintentar una sola vez sin If-None-Match
            if etag != nil || cachedPayload != nil {
                return try await fetchLatestReleaseConditional(
                    currentVersion: currentVersion,
                    etag: nil,
                    cachedPayload: nil
                )
            }
            throw UpdateError.invalidResponse
        }

        guard (200...299).contains(http.statusCode) else {
            throw UpdateError.networkFailure("HTTP \(http.statusCode)")
        }

        let release = try Self.parseGitHubReleaseJSON(data)
        return ReleaseFetchResult(
            release: release,
            etag: http.value(forHTTPHeaderField: "ETag"),
            rawPayload: data,
            wasNotModified: false
        )
    }

    public static func parseGitHubReleaseJSON(_ data: Data) throws -> UpdateRelease {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let payload: GitHubReleasePayload
        do {
            payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw UpdateError.invalidResponse
        }

        guard !payload.draft,
            let version = SemVer(payload.tagName),
            let htmlURL = URL(string: payload.htmlURL)
        else {
            throw UpdateError.invalidResponse
        }

        // Preferir MacPulse.zip (más rápido y limpio), fallback a MacPulse.dmg
        let zipAsset =
            payload.assets.first { $0.name.lowercased() == "macpulse.zip" }
            ?? payload.assets.first { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macpulse") }
        let dmgAsset =
            payload.assets.first { $0.name.lowercased() == "macpulse.dmg" }
            ?? payload.assets.first { $0.name.lowercased().hasSuffix(".dmg") && $0.name.lowercased().contains("macpulse") }

        let selectedAsset: GitHubAssetPayload
        let kind: UpdateAssetKind
        if let zipAsset {
            selectedAsset = zipAsset
            kind = .zip
        } else if let dmgAsset {
            selectedAsset = dmgAsset
            kind = .dmg
        } else {
            throw UpdateError.noCompatibleAsset
        }

        guard let assetURL = URL(string: selectedAsset.browserDownloadURL) else {
            throw UpdateError.noCompatibleAsset
        }

        let expectedShaName = "\(selectedAsset.name).sha256".lowercased()
        let shaAsset = payload.assets.first { $0.name.lowercased() == expectedShaName }
        let shaURL = shaAsset.flatMap { URL(string: $0.browserDownloadURL) }

        let expectedSigName = "\(selectedAsset.name).sig".lowercased()
        let sigAsset = payload.assets.first { $0.name.lowercased() == expectedSigName }
        let sigURL = sigAsset.flatMap { URL(string: $0.browserDownloadURL) }

        return UpdateRelease(
            version: version,
            tagName: payload.tagName,
            title: payload.name?.isEmpty == false ? payload.name! : "MacPulse \(payload.tagName)",
            notes: payload.body ?? "",
            htmlURL: htmlURL,
            assetURL: assetURL,
            assetName: selectedAsset.name,
            assetKind: kind,
            sha256URL: shaURL,
            signatureURL: sigURL,
            publishedAt: payload.publishedAt
        )
    }

    // MARK: - Descarga nativa con progreso y SHA-256 por bloques de 256 KB

    public func downloadAsset(
        for release: UpdateRelease,
        into directory: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> (fileURL: URL, sha256Hex: String) {
        var request = URLRequest(url: release.assetURL)
        request.setValue("MacPulse-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120

        let delegate = DownloadProgressDelegate(onProgress: onProgress)
        defer { delegate.invalidateObservation() }
        let tempURL: URL
        let response: URLResponse
        do {
            (tempURL, response) = try await session.download(for: request, delegate: delegate)
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        let fm = FileManager.default
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            try? fm.removeItem(at: tempURL)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw UpdateError.networkFailure("HTTP \(code) al descargar \(release.assetName)")
        }

        let destinationURL = directory.appendingPathComponent(release.assetName)
        do {
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: tempURL, to: destinationURL)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        let hex: String
        do {
            hex = try Self.computeSHA256Hex(of: destinationURL)
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        onProgress(1.0)
        return (destinationURL, hex)
    }

    /// Calcula el SHA-256 de un archivo en disco leyendo en bloques de 256 KB.
    public static func computeSHA256Hex(of fileURL: URL, chunkSize: Int = 256 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let boundedChunkSize = max(1, chunkSize)

        while true {
            let hasMore: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: boundedChunkSize), !chunk.isEmpty else {
                    return false
                }
                hasher.update(data: chunk)
                return true
            }
            if !hasMore { break }
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Verificación de checksum SHA-256

    public func verifyChecksum(computedHex: String, sha256URL: URL) async throws {
        var request = URLRequest(url: sha256URL)
        request.setValue("MacPulse-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
            let content = String(data: data, encoding: .utf8),
            let expectedHex = Self.parseSHA256Text(content)
        else {
            throw UpdateError.invalidResponse
        }

        if expectedHex.lowercased() != computedHex.lowercased() {
            throw UpdateError.checksumMismatch(expected: expectedHex.lowercased(), actual: computedHex.lowercased())
        }
    }

    public static func parseSHA256Text(_ text: String) -> String? {
        let token =
            text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init)

        guard let hex = token, hex.count == 64,
            hex.allSatisfy({ $0.isHexDigit })
        else {
            return nil
        }
        return hex.lowercased()
    }

    // MARK: - Verificación de firma Ed25519

    public func verifyEd25519Signature(of fileURL: URL, signatureURL: URL) async throws {
        guard let keyBase64 = signingPublicKeyBase64 else {
            return
        }

        var request = URLRequest(url: signatureURL)
        request.setValue("MacPulse-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw UpdateError.invalidResponse
        }

        try Self.verifyEd25519SignatureData(data, forFileAt: fileURL, publicKeyBase64: keyBase64)
    }

    public static func verifyEd25519SignatureData(
        _ signatureData: Data,
        forFileAt fileURL: URL,
        publicKeyBase64: String
    ) throws {
        let payload: Data
        do {
            payload = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        } catch {
            throw UpdateError.invalidSignature
        }
        try verifyEd25519SignatureData(signatureData, for: payload, publicKeyBase64: publicKeyBase64)
    }

    public static func verifyEd25519SignatureData(
        _ signatureData: Data,
        for payload: Data,
        publicKeyBase64: String
    ) throws {
        let rawSignature: Data
        if signatureData.count == 64 {
            rawSignature = signatureData
        } else if let text = String(data: signatureData, encoding: .utf8),
            let token =
                text
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
                .first
                .map(String.init),
            let decoded = Data(base64Encoded: token),
            decoded.count == 64
        {
            rawSignature = decoded
        } else {
            throw UpdateError.invalidSignature
        }

        guard let keyData = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
            let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else {
            throw UpdateError.invalidSignature
        }

        guard publicKey.isValidSignature(rawSignature, for: payload) else {
            throw UpdateError.invalidSignature
        }
    }

    // MARK: - Extracción y validación del nuevo bundle

    public func extractAppBundle(
        from archiveURL: URL,
        kind: UpdateAssetKind,
        into stagingDirectory: URL
    ) throws -> URL {
        let extractDir = stagingDirectory.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let extractedAppURL: URL
        switch kind {
        case .zip:
            try Self.runProcess("/usr/bin/ditto", arguments: ["-xk", archiveURL.path, extractDir.path])
            guard let found = Self.findAppBundle(in: extractDir) else {
                throw UpdateError.invalidAppBundle("No se encontró MacPulse.app dentro del archivo ZIP.")
            }
            extractedAppURL = found

        case .dmg:
            let mountDir = stagingDirectory.appendingPathComponent("mount", isDirectory: true)
            try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)

            try Self.runProcess(
                "/usr/bin/hdiutil",
                arguments: ["attach", "-nobrowse", "-readonly", "-mountpoint", mountDir.path, archiveURL.path]
            )
            defer {
                _ = try? Self.runProcess("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force"])
            }

            guard let mountedApp = Self.findAppBundle(in: mountDir) else {
                throw UpdateError.invalidAppBundle("No se encontró MacPulse.app dentro de la imagen DMG.")
            }
            let copiedApp = extractDir.appendingPathComponent("MacPulse.app", isDirectory: true)
            try Self.runProcess("/usr/bin/ditto", arguments: [mountedApp.path, copiedApp.path])
            extractedAppURL = copiedApp
        }

        try Self.validateExtractedAppBundle(at: extractedAppURL)

        // Limpiar atributo quarantine si llegara a existir
        _ = try? Self.runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", extractedAppURL.path])

        return extractedAppURL
    }

    public static func validateExtractedAppBundle(at appURL: URL) throws {
        let fm = FileManager.default
        let executableURL = appURL.appendingPathComponent("Contents/MacOS/MacPulse")
        guard fm.isExecutableFile(atPath: executableURL.path) else {
            throw UpdateError.invalidAppBundle("Falta el ejecutable principal.")
        }

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
            let bundleID = plist["CFBundleIdentifier"] as? String
        else {
            throw UpdateError.invalidAppBundle("Info.plist ausente o ilegible.")
        }

        guard bundleID == expectedBundleIdentifier else {
            throw UpdateError.invalidAppBundle("Identificador inesperado: \(bundleID).")
        }

        do {
            try Self.runProcess(
                "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", appURL.path],
                timeout: 30
            )
        } catch let error as UpdateError {
            switch error {
            case .extractionFailed(let detail):
                throw UpdateError.invalidCodeSignature(detail)
            default:
                throw error
            }
        }
    }

    // MARK: - Validación de ubicación actual e instalación desacoplada

    public static func validateInstallTarget(bundleURL: URL) -> Result<URL, UpdateError> {
        let standardized = bundleURL.standardizedFileURL
        let path = standardized.path

        guard standardized.pathExtension == "app" else {
            return .failure(
                .nonUpdatableLocation(
                    "MacPulse no se está ejecutando desde un paquete .app instalado (modo desarrollo)."
                ))
        }

        if path.contains("/AppTranslocation/") {
            return .failure(
                .nonUpdatableLocation(
                    "Mueve MacPulse.app a la carpeta Aplicaciones antes de usar la actualización automática."
                ))
        }

        if path.contains("/.Trash/") {
            return .failure(
                .nonUpdatableLocation(
                    "MacPulse se está ejecutando desde la Papelera. Muévelo a Aplicaciones primero."
                ))
        }

        if let values = try? standardized.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
            values.volumeIsReadOnly == true
        {
            return .failure(
                .nonUpdatableLocation(
                    "MacPulse se está ejecutando desde un volumen de solo lectura (como el DMG). Cópialo a Aplicaciones primero."
                ))
        }

        let parentDir = standardized.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: parentDir.path) else {
            return .failure(
                .nonUpdatableLocation(
                    "No tienes permisos de escritura en \(parentDir.path). Descarga la nueva versión manualmente desde GitHub."
                ))
        }

        return .success(standardized)
    }

    /// Genera el script `/bin/sh` que espera el cierre del PID actual,
    /// reemplaza atómicamente el `.app` (con rollback si falla) y relanza MacPulse.
    public static func makeInstallerScript() -> String {
        """
        #!/bin/sh
        set -eu

        OLD_PID="$1"
        NEW_APP="$2"
        TARGET_APP="$3"
        BACKUP_APP="$4"
        STAGING_DIR="$5"
        OPEN_BIN="${6:-/usr/bin/open}"
        RELAUNCH_DELAY="${7:-0.5}"
        RETRY_DELAY="${8:-0.5}"
        MAX_ATTEMPTS="${9:-5}"

        cleanup() {
            rm -rf "$STAGING_DIR"
        }
        trap cleanup EXIT

        # Esperar hasta 15 segundos a que MacPulse cierre limpiamente
        COUNT=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
            if [ "$COUNT" -ge 150 ]; then
                kill -TERM "$OLD_PID" 2>/dev/null || true
                sleep 0.5
                break
            fi
            sleep 0.1
            COUNT=$((COUNT + 1))
        done

        rm -rf "$BACKUP_APP"

        if [ -d "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if mv "$NEW_APP" "$TARGET_APP"; then
            /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
            rm -rf "$BACKUP_APP"

            # Dar margen a LaunchServices/CAS para procesar la salida del proceso anterior
            # y la re-indexación del bundle recién reemplazado antes de relanzar.
            sleep "$RELAUNCH_DELAY"

            ATTEMPT=1
            while [ "$ATTEMPT" -le "$MAX_ATTEMPTS" ]; do
                if "$OPEN_BIN" -n "$TARGET_APP"; then
                    exit 0
                fi
                if [ "$ATTEMPT" -lt "$MAX_ATTEMPTS" ]; then
                    sleep "$RETRY_DELAY"
                fi
                ATTEMPT=$((ATTEMPT + 1))
            done
            exit 1
        else
            if [ -d "$BACKUP_APP" ] && [ ! -d "$TARGET_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP" || true
            fi
            exit 1
        fi
        """
    }

    /// Lanza un script `/bin/sh` desacoplado que espera el cierre del PID actual,
    /// reemplaza atómicamente el `.app` (con rollback si falla) y vuelve a abrir MacPulse.
    public func launchInstallerAndRelaunch(
        newAppURL: URL,
        targetAppURL: URL,
        stagingDirectory: URL,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        openExecutablePath: String = "/usr/bin/open",
        relaunchDelaySeconds: Double = 0.5,
        relaunchRetryDelaySeconds: Double = 0.5,
        maxRelaunchAttempts: Int = 5
    ) throws {
        let scriptURL = stagingDirectory.appendingPathComponent("apply-update.sh")
        let parentDir = targetAppURL.deletingLastPathComponent().path
        let backupPath = "\(parentDir)/.MacPulse.app.backup.\(currentPID)"
        let script = Self.makeInstallerScript()
        let posixLocale = Locale(identifier: "en_US_POSIX")
        let formattedRelaunchDelay = String(format: "%.3f", locale: posixLocale, max(0, relaunchDelaySeconds))
        let formattedRetryDelay = String(format: "%.3f", locale: posixLocale, max(0, relaunchRetryDelaySeconds))
        let boundedAttempts = max(1, maxRelaunchAttempts)

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            process.arguments = [
                "/bin/sh",
                scriptURL.path,
                String(currentPID),
                newAppURL.path,
                targetAppURL.path,
                backupPath,
                stagingDirectory.path,
                openExecutablePath,
                formattedRelaunchDelay,
                formattedRetryDelay,
                String(boundedAttempts)
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } catch {
            throw UpdateError.installationFailed(error.localizedDescription)
        }
    }

    // MARK: - Utilidades privadas

    private static func findAppBundle(in directory: URL) -> URL? {
        let direct = directory.appendingPathComponent("MacPulse.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        guard
            let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return nil
        }
        return items.first { $0.pathExtension == "app" }
    }

    static func runProcess(
        _ executablePath: String,
        arguments: [String],
        timeout: TimeInterval = 120
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        let terminationSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            terminationSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            try? stderrPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            throw UpdateError.extractionFailed(error.localizedDescription)
        }

        // Cerrar el extremo de escritura en el padre para garantizar EOF cuando el hijo termine.
        try? stderrPipe.fileHandleForWriting.close()

        let collector = StderrCollector(maxCapturedBytes: 64 * 1024)
        let readHandle = stderrPipe.fileHandleForReading
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer {
                try? readHandle.close()
                readGroup.leave()
            }
            while true {
                do {
                    guard let chunk = try readHandle.read(upToCount: 8192), !chunk.isEmpty else {
                        break
                    }
                    collector.append(chunk)
                } catch {
                    break
                }
            }
        }

        let waitResult = terminationSemaphore.wait(timeout: .now() + max(0.05, timeout))
        if waitResult == .timedOut {
            process.terminate()
            if terminationSemaphore.wait(timeout: .now() + 1.0) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = terminationSemaphore.wait(timeout: .now() + 0.5)
            }
            _ = readGroup.wait(timeout: .now() + 0.5)
            let toolName = URL(fileURLWithPath: executablePath).lastPathComponent
            throw UpdateError.extractionFailed("Tiempo de espera agotado ejecutando \(toolName).")
        }

        readGroup.wait()

        if process.terminationStatus != 0 {
            let errText =
                collector.utf8String()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.extractionFailed(errText.isEmpty ? "código \(process.terminationStatus)" : errText)
        }
    }
}

private final class StderrCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let maxCapturedBytes: Int
    private var buffer = Data()

    init(maxCapturedBytes: Int) {
        self.maxCapturedBytes = max(0, maxCapturedBytes)
    }

    func append(_ chunk: Data) {
        lock.lock()
        let remaining = maxCapturedBytes - buffer.count
        if remaining > 0 {
            buffer.append(chunk.prefix(remaining))
        }
        lock.unlock()
    }

    func utf8String() -> String {
        lock.lock()
        let data = buffer
        lock.unlock()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - DTOs GitHub Releases API

private struct GitHubReleasePayload: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool
    let publishedAt: Date?
    let assets: [GitHubAssetPayload]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case publishedAt = "published_at"
        case assets
    }
}

private struct GitHubAssetPayload: Decodable {
    let name: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var observation: NSKeyValueObservation?
    private var lastReportedProgress: Double = -1

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    deinit {
        invalidateObservation()
    }

    func invalidateObservation() {
        lock.lock()
        let current = observation
        observation = nil
        lock.unlock()
        current?.invalidate()
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let obs = task.progress.observe(\.fractionCompleted, options: [.new]) { [weak self, weak task] progress, _ in
            guard let self, let task else { return }

            let fraction: Double
            let expected = task.countOfBytesExpectedToReceive
            if expected > 0 {
                fraction = min(1.0, max(0.0, Double(task.countOfBytesReceived) / Double(expected)))
            } else if progress.totalUnitCount > 0 {
                fraction = min(1.0, max(0.0, progress.fractionCompleted))
            } else {
                return
            }

            let shouldReport: Bool
            self.lock.lock()
            if fraction - self.lastReportedProgress >= 0.02 || (fraction >= 1.0 && self.lastReportedProgress < 1.0) {
                self.lastReportedProgress = fraction
                shouldReport = true
            } else {
                shouldReport = false
            }
            self.lock.unlock()

            if shouldReport {
                self.onProgress(fraction)
            }
        }

        lock.lock()
        let previous = observation
        observation = obs
        lock.unlock()
        previous?.invalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        invalidateObservation()
    }
}
