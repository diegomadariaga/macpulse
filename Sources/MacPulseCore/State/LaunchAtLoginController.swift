import Foundation
import Observation

/// Estado del inicio automático de MacPulse en macOS (vía LaunchAgent del usuario).
public enum LaunchAtLoginStatus: Sendable, Equatable {
    case enabled
    case notRegistered
    case unavailable
}

public enum LaunchAtLoginError: LocalizedError, Sendable {
    case notRunningFromAppBundle

    public var errorDescription: String? {
        switch self {
        case .notRunningFromAppBundle:
            return "El inicio automático solo está disponible ejecutando MacPulse.app."
        }
    }
}

/// Abstracción del servicio de inicio automático para facilitar pruebas unitarias.
public protocol LaunchAtLoginService: Sendable {
    var currentStatus: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func syncRegistrationIfNeeded()
}

extension LaunchAtLoginService {
    public func syncRegistrationIfNeeded() {}
}

/// Implementación basada en `~/Library/LaunchAgents/<bundle-id>.plist`.
/// Funciona de forma fiable incluso con builds firmados ad-hoc (sin Developer ID).
public struct LaunchAgentLoginService: LaunchAtLoginService {
    public let bundleURL: URL
    public let bundleIdentifier: String
    public let launchAgentsDirectory: URL

    public init(
        bundle: Bundle = .main,
        launchAgentsDirectory: URL? = nil
    ) {
        self.bundleURL = bundle.bundleURL
        self.bundleIdentifier = bundle.bundleIdentifier ?? "com.diegomadariaga.macpulse"
        self.launchAgentsDirectory =
            launchAgentsDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    public init(
        bundleURL: URL,
        bundleIdentifier: String = "com.diegomadariaga.macpulse",
        launchAgentsDirectory: URL
    ) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.launchAgentsDirectory = launchAgentsDirectory
    }

    public var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(bundleIdentifier).plist", isDirectory: false)
    }

    private var standardizedBundleURL: URL {
        bundleURL.standardizedFileURL
    }

    private var isAppBundle: Bool {
        standardizedBundleURL.pathExtension.lowercased() == "app"
    }

    private var isRelocatableAppBundle: Bool {
        guard isAppBundle else { return false }
        let path = standardizedBundleURL.path
        if path.contains("/AppTranslocation/") || path.contains("/.Trash/") {
            return false
        }
        if let values = try? standardizedBundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
            values.volumeIsReadOnly == true
        {
            return false
        }
        return true
    }

    public var registeredBundlePath: String? {
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
            let args = plist["ProgramArguments"] as? [String],
            args.count >= 3,
            args[0] == "/usr/bin/open",
            args[1] == "-a"
        else {
            return nil
        }
        return args[2]
    }

    public var currentStatus: LaunchAtLoginStatus {
        guard isAppBundle else { return .unavailable }
        return FileManager.default.fileExists(atPath: plistURL.path) ? .enabled : .notRegistered
    }

    public func register() throws {
        guard isAppBundle else { throw LaunchAtLoginError.notRunningFromAppBundle }

        let fm = FileManager.default
        if !fm.fileExists(atPath: launchAgentsDirectory.path) {
            try fm.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
        }

        let plist: [String: Any] = [
            "Label": bundleIdentifier,
            "ProgramArguments": ["/usr/bin/open", "-a", standardizedBundleURL.path],
            "AssociatedBundleIdentifiers": [bundleIdentifier],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]

        let data = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
        try data.write(to: plistURL, options: .atomic)
    }

    public func syncRegistrationIfNeeded() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: plistURL.path), isRelocatableAppBundle else { return }

        let expectedArgs = ["/usr/bin/open", "-a", standardizedBundleURL.path]
        let expectedAssociated = [bundleIdentifier]

        if let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
            let args = plist["ProgramArguments"] as? [String],
            args == expectedArgs,
            let associated = plist["AssociatedBundleIdentifiers"] as? [String],
            associated == expectedAssociated
        {
            return
        }

        try? register()
    }

    public func unregister() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: plistURL.path) {
            try fm.removeItem(at: plistURL)
        }
    }
}

/// Controlador observable para gestionar "Iniciar al arrancar macOS".
@MainActor
@Observable
public final class LaunchAtLoginController {
    public private(set) var status: LaunchAtLoginStatus
    public private(set) var errorMessage: String?

    private let service: any LaunchAtLoginService

    public var isEnabled: Bool {
        status == .enabled
    }

    public var isAvailable: Bool {
        status != .unavailable
    }

    public init(service: any LaunchAtLoginService = LaunchAgentLoginService()) {
        self.service = service
        service.syncRegistrationIfNeeded()
        self.status = service.currentStatus
    }

    /// Sincroniza el estado con el archivo LaunchAgent en disco.
    public func refresh() {
        service.syncRegistrationIfNeeded()
        status = service.currentStatus
        errorMessage = nil
    }

    /// Activa o desactiva el inicio automático al arrancar macOS.
    public func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            status = service.currentStatus
        } catch {
            status = service.currentStatus
            errorMessage = error.localizedDescription
        }
    }
}
