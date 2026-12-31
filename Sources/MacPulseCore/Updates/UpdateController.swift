import Foundation
import Observation

/// Controlador observable que coordina la detección, preferencias de usuario
/// e instalación automática o bajo demanda de nuevas versiones de MacPulse.
@MainActor
@Observable
public final class UpdateController {
    // MARK: - Preferencias persistidas
    public var checkForUpdatesOnLaunch: Bool {
        didSet {
            guard checkForUpdatesOnLaunch != oldValue else { return }
            defaults.set(checkForUpdatesOnLaunch, forKey: DefaultsKey.checkOnLaunch)
        }
    }

    public var autoUpdateEnabled: Bool {
        didSet {
            guard autoUpdateEnabled != oldValue else { return }
            defaults.set(autoUpdateEnabled, forKey: DefaultsKey.autoUpdateEnabled)
            if autoUpdateEnabled, let release = availableRelease, !isBusy {
                installUpdate(release)
            }
        }
    }

    public private(set) var skippedVersion: String? {
        didSet {
            if let skippedVersion {
                defaults.set(skippedVersion, forKey: DefaultsKey.skippedVersion)
            } else {
                defaults.removeObject(forKey: DefaultsKey.skippedVersion)
            }
        }
    }

    // MARK: - Estado observable
    public private(set) var status: UpdateStatus = .idle
    public private(set) var availableRelease: UpdateRelease?
    public private(set) var lastCheckedAt: Date?

    public let currentVersionString: String
    public let currentVersion: SemVer

    // MARK: - Callbacks hacia la capa de aplicación
    public var onPromptUserForUpdate: ((UpdateRelease) -> Void)?
    public var onRequestAppTermination: (() -> Void)?

    public var isBusy: Bool {
        switch status {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .error:
            return false
        }
    }

    public var releasesWebURL: URL {
        service.releasesWebURL
    }

    private let service: any UpdateServicing
    private let defaults: UserDefaults
    private let bundleURL: URL
    private var launchCheckTask: Task<Void, Never>?
    private var periodicCheckTask: Task<Void, Never>?
    private var activeOperationTask: Task<Void, Never>?

    private enum DefaultsKey {
        static let checkOnLaunch = "macpulse.updates.checkOnLaunch"
        static let autoUpdateEnabled = "macpulse.updates.autoUpdateEnabled"
        static let skippedVersion = "macpulse.updates.skippedVersion"
        static let latestReleaseETag = "macpulse.updates.latestReleaseETag"
        static let latestReleasePayload = "macpulse.updates.latestReleasePayload"
    }

    public init(
        service: any UpdateServicing = UpdateService(),
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main
    ) {
        self.service = service
        self.defaults = defaults
        self.bundleURL = bundle.bundleURL

        let rawVersion = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
        self.currentVersionString = rawVersion
        self.currentVersion = SemVer(rawVersion) ?? SemVer(major: 0, minor: 0, patch: 0)

        if defaults.object(forKey: DefaultsKey.checkOnLaunch) == nil {
            self.checkForUpdatesOnLaunch = true
        } else {
            self.checkForUpdatesOnLaunch = defaults.bool(forKey: DefaultsKey.checkOnLaunch)
        }
        self.autoUpdateEnabled = defaults.bool(forKey: DefaultsKey.autoUpdateEnabled)
        self.skippedVersion = defaults.string(forKey: DefaultsKey.skippedVersion)
    }

    public init(
        service: any UpdateServicing = UpdateService(),
        defaults: UserDefaults = .standard,
        bundleURL: URL,
        currentVersionString: String
    ) {
        self.service = service
        self.defaults = defaults
        self.bundleURL = bundleURL
        self.currentVersionString = currentVersionString
        self.currentVersion = SemVer(currentVersionString) ?? SemVer(major: 0, minor: 0, patch: 0)

        if defaults.object(forKey: DefaultsKey.checkOnLaunch) == nil {
            self.checkForUpdatesOnLaunch = true
        } else {
            self.checkForUpdatesOnLaunch = defaults.bool(forKey: DefaultsKey.checkOnLaunch)
        }
        self.autoUpdateEnabled = defaults.bool(forKey: DefaultsKey.autoUpdateEnabled)
        self.skippedVersion = defaults.string(forKey: DefaultsKey.skippedVersion)
    }

    // MARK: - Ciclo de vida

    public func start() {
        launchCheckTask?.cancel()
        periodicCheckTask?.cancel()

        // Chequeo inicial unos segundos después de abrir para no competir con el arranque
        launchCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            if self.checkForUpdatesOnLaunch || self.autoUpdateEnabled {
                await self.performCheck(userInitiated: false)
            }
        }

        // Chequeo periódico en segundo plano cada 12 horas (útil en apps de barra de menú)
        periodicCheckTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12 * 3600))
                guard !Task.isCancelled, let self else { return }
                if self.checkForUpdatesOnLaunch || self.autoUpdateEnabled {
                    await self.performCheck(userInitiated: false)
                }
            }
        }
    }

    public func stop() {
        launchCheckTask?.cancel()
        launchCheckTask = nil
        periodicCheckTask?.cancel()
        periodicCheckTask = nil
        activeOperationTask?.cancel()
        activeOperationTask = nil
    }

    // MARK: - Acciones públicas

    public func checkForUpdates(userInitiated: Bool) {
        guard !isBusy else { return }
        activeOperationTask = Task { [weak self] in
            guard let self else { return }
            await self.performCheck(userInitiated: userInitiated)
        }
    }

    public func installUpdate(_ release: UpdateRelease) {
        guard !isBusy else { return }

        let targetResult = UpdateService.validateInstallTarget(bundleURL: bundleURL)
        let targetAppURL: URL
        switch targetResult {
        case .success(let url):
            targetAppURL = url
        case .failure(let error):
            status = .error(error.localizedDescription)
            return
        }

        activeOperationTask = Task { [weak self] in
            guard let self else { return }
            await self.performInstall(release: release, targetAppURL: targetAppURL)
        }
    }

    public func skipVersion(_ release: UpdateRelease) {
        skippedVersion = release.version.description
        if case .available(let current) = status, current.version == release.version {
            status = .idle
        }
    }

    public func dismissError() {
        if case .error = status {
            if let availableRelease {
                status = .available(availableRelease)
            } else {
                status = .idle
            }
        }
    }

    // MARK: - Flujos internos

    private func performCheck(userInitiated: Bool) async {
        guard !isBusy else { return }
        status = .checking

        do {
            let savedETag = defaults.string(forKey: DefaultsKey.latestReleaseETag)
            let savedPayload = defaults.data(forKey: DefaultsKey.latestReleasePayload)
            let result = try await service.fetchLatestReleaseConditional(
                currentVersion: currentVersionString,
                etag: savedETag,
                cachedPayload: savedPayload
            )
            if !result.wasNotModified {
                if let etag = result.etag, !etag.isEmpty {
                    defaults.set(etag, forKey: DefaultsKey.latestReleaseETag)
                } else {
                    defaults.removeObject(forKey: DefaultsKey.latestReleaseETag)
                }
                if let rawPayload = result.rawPayload {
                    defaults.set(rawPayload, forKey: DefaultsKey.latestReleasePayload)
                } else {
                    defaults.removeObject(forKey: DefaultsKey.latestReleasePayload)
                }
            }

            let latest = result.release
            let now = Date()
            lastCheckedAt = now

            if latest.version > currentVersion {
                availableRelease = latest
                let isSkipped = (skippedVersion == latest.version.description)

                if !userInitiated && isSkipped {
                    status = .idle
                    return
                }

                status = .available(latest)

                if autoUpdateEnabled && !userInitiated {
                    // Solo auto-instalar si estamos en una ubicación actualizable
                    if case .success(let targetAppURL) = UpdateService.validateInstallTarget(bundleURL: bundleURL) {
                        await performInstall(release: latest, targetAppURL: targetAppURL)
                        return
                    }
                }

                if userInitiated {
                    onPromptUserForUpdate?(latest)
                }
            } else {
                availableRelease = nil
                status = .upToDate(currentVersion: currentVersionString, checkedAt: now)
            }
        } catch {
            if userInitiated {
                status = .error(error.localizedDescription)
            } else {
                // En chequeos automáticos (ej. sin conexión al encender el Mac), fallar silenciosamente
                if let availableRelease, skippedVersion != availableRelease.version.description {
                    status = .available(availableRelease)
                } else {
                    status = .idle
                }
            }
        }
    }

    private func performInstall(release: UpdateRelease, targetAppURL: URL) async {
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpulse-update-\(UUID().uuidString)", isDirectory: true)

        do {
            guard let sha256URL = release.sha256URL else {
                throw UpdateError.missingChecksum
            }
            let signatureURL: URL?
            if service.requiresCryptographicSignature {
                guard let url = release.signatureURL else {
                    throw UpdateError.missingSignature
                }
                signatureURL = url
            } else {
                signatureURL = nil
            }

            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            status = .downloading(release: release, progress: 0)

            let (archiveURL, sha256Hex) = try await service.downloadAsset(
                for: release,
                into: stagingDir
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let current, _) = self.status, current.tagName == release.tagName {
                        self.status = .downloading(release: release, progress: progress)
                    }
                }
            }

            status = .verifying(release: release)
            try await service.verifyChecksum(computedHex: sha256Hex, sha256URL: sha256URL)

            if let signatureURL {
                try await service.verifyEd25519Signature(of: archiveURL, signatureURL: signatureURL)
            }

            status = .installing(release: release)
            let service = self.service
            let extractedAppURL = try await Task.detached(priority: .userInitiated) {
                try service.extractAppBundle(from: archiveURL, kind: release.assetKind, into: stagingDir)
            }.value

            try service.launchInstallerAndRelaunch(
                newAppURL: extractedAppURL,
                targetAppURL: targetAppURL,
                stagingDirectory: stagingDir,
                currentPID: ProcessInfo.processInfo.processIdentifier,
                openExecutablePath: "/usr/bin/open",
                relaunchDelaySeconds: 0.5,
                relaunchRetryDelaySeconds: 0.5,
                maxRelaunchAttempts: 5
            )

            // Cerrar la instancia actual para que el helper complete el reemplazo y abra la nueva versión
            onRequestAppTermination?()
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            status = .error(error.localizedDescription)
        }
    }
}
