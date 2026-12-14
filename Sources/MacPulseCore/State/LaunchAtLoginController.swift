import Foundation
import Observation
import ServiceManagement

/// Estado del registro de inicio automático en macOS (`SMAppService.mainApp`).
public enum LaunchAtLoginStatus: Sendable, Equatable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound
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

/// Abstracción sobre `SMAppService.mainApp` para facilitar pruebas unitarias.
public protocol LaunchAtLoginService: Sendable {
    var currentStatus: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// Implementación real respaldada por `ServiceManagement.SMAppService.mainApp`.
public struct SystemLaunchAtLoginService: LaunchAtLoginService {
    private let bundleURL: URL

    public init(bundle: Bundle = .main) {
        self.bundleURL = bundle.bundleURL
    }

    public init(bundleURL: URL) {
        self.bundleURL = bundleURL
    }

    private var isAppBundle: Bool {
        bundleURL.pathExtension.lowercased() == "app"
    }

    public var currentStatus: LaunchAtLoginStatus {
        guard isAppBundle else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .notRegistered
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .notFound
        @unknown default:
            return .notRegistered
        }
    }

    public func register() throws {
        guard isAppBundle else { throw LaunchAtLoginError.notRunningFromAppBundle }
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        guard isAppBundle else { throw LaunchAtLoginError.notRunningFromAppBundle }
        try SMAppService.mainApp.unregister()
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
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
        status == .enabled || status == .requiresApproval
    }

    public var isAvailable: Bool {
        status != .unavailable && status != .notFound
    }

    public var requiresApproval: Bool {
        status == .requiresApproval
    }

    public init(service: any LaunchAtLoginService = SystemLaunchAtLoginService()) {
        self.service = service
        self.status = service.currentStatus
    }

    /// Sincroniza el estado con Ajustes del Sistema.
    public func refresh() {
        let updated = service.currentStatus
        status = updated
        if updated == .enabled || updated == .notRegistered || updated == .requiresApproval {
            errorMessage = nil
        }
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
            // Si macOS deja el ítem pendiente de aprobación, mostrar el aviso dedicado en vez de un error.
            if enabled && status == .requiresApproval {
                errorMessage = nil
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func openSystemSettings() {
        service.openSystemSettings()
    }
}
