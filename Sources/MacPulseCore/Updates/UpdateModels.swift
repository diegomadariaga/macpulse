import Foundation

public enum UpdateAssetKind: String, Sendable, Equatable {
    case zip
    case dmg
}

public struct UpdateRelease: Sendable, Equatable {
    public let version: SemVer
    public let tagName: String
    public let title: String
    public let notes: String
    public let htmlURL: URL
    public let assetURL: URL
    public let assetName: String
    public let assetKind: UpdateAssetKind
    public let sha256URL: URL?
    public let signatureURL: URL?
    public let publishedAt: Date?

    public init(
        version: SemVer,
        tagName: String,
        title: String,
        notes: String,
        htmlURL: URL,
        assetURL: URL,
        assetName: String,
        assetKind: UpdateAssetKind,
        sha256URL: URL?,
        signatureURL: URL? = nil,
        publishedAt: Date?
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.notes = notes
        self.htmlURL = htmlURL
        self.assetURL = assetURL
        self.assetName = assetName
        self.assetKind = assetKind
        self.sha256URL = sha256URL
        self.signatureURL = signatureURL
        self.publishedAt = publishedAt
    }
}

public struct ReleaseFetchResult: Sendable, Equatable {
    public let release: UpdateRelease
    public let etag: String?
    public let rawPayload: Data?
    public let wasNotModified: Bool

    public init(
        release: UpdateRelease,
        etag: String?,
        rawPayload: Data?,
        wasNotModified: Bool
    ) {
        self.release = release
        self.etag = etag
        self.rawPayload = rawPayload
        self.wasNotModified = wasNotModified
    }
}

public enum UpdateStatus: Sendable, Equatable {
    case idle
    case checking
    case upToDate(currentVersion: String, checkedAt: Date)
    case available(UpdateRelease)
    case downloading(release: UpdateRelease, progress: Double)
    case verifying(release: UpdateRelease)
    case installing(release: UpdateRelease)
    case error(String)
}

public enum UpdateError: LocalizedError, Sendable, Equatable {
    case networkFailure(String)
    case invalidResponse
    case noCompatibleAsset
    case missingChecksum
    case missingSignature
    case invalidSignature
    case invalidCodeSignature(String)
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidAppBundle(String)
    case nonUpdatableLocation(String)
    case installationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .networkFailure(let detail):
            return "No se pudo conectar con GitHub: \(detail)"
        case .invalidResponse:
            return "La respuesta del servidor de actualizaciones no es válida."
        case .noCompatibleAsset:
            return "El release no contiene un paquete compatible (MacPulse.zip o MacPulse.dmg)."
        case .missingChecksum:
            return "El release no incluye archivo de verificación SHA-256. Instalación cancelada por seguridad."
        case .missingSignature:
            return "El release no incluye firma criptográfica Ed25519. Instalación cancelada por seguridad."
        case .invalidSignature:
            return "La firma criptográfica Ed25519 no es válida. Descarga cancelada por seguridad."
        case .invalidCodeSignature(let detail):
            return "La firma de código de MacPulse.app no es válida: \(detail)"
        case .checksumMismatch:
            return "La verificación de integridad (SHA-256) falló. Descarga cancelada por seguridad."
        case .extractionFailed(let detail):
            return "No se pudo descomprimir la actualización: \(detail)"
        case .invalidAppBundle(let detail):
            return "El paquete descargado no contiene un MacPulse.app válido: \(detail)"
        case .nonUpdatableLocation(let detail):
            return detail
        case .installationFailed(let detail):
            return "No se pudo iniciar la instalación: \(detail)"
        }
    }
}
