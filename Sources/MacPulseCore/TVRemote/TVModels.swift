import Foundation

public enum TVRemoteTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case siriTactile
    case controlCenter
    case bentoMedia
    case minimalPro

    public static let `default`: TVRemoteTheme = .siriTactile

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .siriTactile: return "Siri Remote Táctil"
        case .controlCenter: return "Control Center"
        case .bentoMedia: return "Bento Media Deck"
        case .minimalPro: return "Minimal Pro"
        }
    }

    public var subtitle: String {
        switch self {
        case .siriTactile: return "Mando físico vertical con clickpad cóncavo y rockers"
        case .controlCenter: return "Módulos cápsula nativos macOS y barra de volumen"
        case .bentoMedia: return "Hero Ahora en TV, cruz direccional y apps en 1 clic"
        case .minimalPro: return "Toolbar unificada, divisores finos y atajos ⌘1–⌘4"
        }
    }

    public var symbolName: String {
        switch self {
        case .siriTactile: return "appletvremote.gen4.fill"
        case .controlCenter: return "switch.2"
        case .bentoMedia: return "rectangle.grid.2x2.fill"
        case .minimalPro: return "rectangle.split.3x1.fill"
        }
    }
}

public struct TVAppShortcut: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var uri: String
    public var symbolName: String
    public var accentHex: String
    public var isEnabled: Bool
    public var isCustom: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        uri: String,
        symbolName: String = "app.fill",
        accentHex: String = "#0A84FF",
        isEnabled: Bool = true,
        isCustom: Bool = false
    ) {
        self.id = id
        self.name = name
        self.uri = uri
        self.symbolName = symbolName
        self.accentHex = accentHex
        self.isEnabled = isEnabled
        self.isCustom = isCustom
    }

    public static let defaultPresets: [TVAppShortcut] = [
        TVAppShortcut(
            id: "preset.youtube",
            name: "YouTube",
            uri: "https://www.youtube.com",
            symbolName: "play.rectangle.fill",
            accentHex: "#FF0033",
            isEnabled: true
        ),
        TVAppShortcut(
            id: "preset.disney",
            name: "Disney+",
            uri: "https://www.disneyplus.com",
            symbolName: "sparkles.tv.fill",
            accentHex: "#113CCF",
            isEnabled: true
        ),
        TVAppShortcut(
            id: "preset.max",
            name: "Max",
            uri: "https://play.max.com",
            symbolName: "film.fill",
            accentHex: "#6C2BFF",
            isEnabled: true
        ),
        TVAppShortcut(
            id: "preset.ytmusic",
            name: "YT Music",
            uri: "https://music.youtube.com",
            symbolName: "music.note",
            accentHex: "#FF2D55",
            isEnabled: true
        ),
        TVAppShortcut(
            id: "preset.netflix",
            name: "Netflix",
            uri: "https://www.netflix.com",
            symbolName: "tv.fill",
            accentHex: "#E50914",
            isEnabled: false
        ),
        TVAppShortcut(
            id: "preset.prime",
            name: "Prime Video",
            uri: "https://app.primevideo.com",
            symbolName: "play.tv.fill",
            accentHex: "#00A8E1",
            isEnabled: false
        ),
        TVAppShortcut(
            id: "preset.spotify",
            name: "Spotify",
            uri: "https://open.spotify.com",
            symbolName: "waveform",
            accentHex: "#1DB954",
            isEnabled: false
        )
    ]

    public static let knownAppNamesByPackage: [String: String] = [
        "com.google.android.youtube.tv": "YouTube",
        "com.google.android.youtube.tvmusic": "YouTube Music",
        "com.disney.disneyplus": "Disney+",
        "com.wbd.stream": "Max",
        "cl.movistarplay": "Movistar TV",
        "com.netflix.ninja": "Netflix",
        "com.amazon.amazonvideo.livingroom": "Prime Video",
        "com.spotify.tv.android": "Spotify",
        "com.android.vending": "Play Store",
        "com.gathin.tvhome": "Inicio",
        "com.google.android.apps.tv.launcherx": "Inicio Google TV",
        "com.android.tv.settings": "Ajustes",
        "com.tcl.tv": "TV en vivo",
        "com.tcl.ui_mediaCenter": "Multimedia",
        "com.tcl.gallery": "Galería"
    ]

    public static func friendlyName(for package: String?) -> String? {
        guard let package, !package.isEmpty else { return nil }
        if let mapped = knownAppNamesByPackage[package] {
            return mapped
        }
        let last = package.split(separator: ".").last.map(String.init) ?? package
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

public struct TVDeviceConfig: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var bonjourServiceName: String?
    public var macAddress: String?
    public var serverCertFingerprint: String?
    public var manufacturer: String?
    public var model: String?
    public var apps: [TVAppShortcut]

    public init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: Int = 6466,
        bonjourServiceName: String? = nil,
        macAddress: String? = nil,
        serverCertFingerprint: String? = nil,
        manufacturer: String? = nil,
        model: String? = nil,
        apps: [TVAppShortcut] = TVAppShortcut.defaultPresets
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.bonjourServiceName = bonjourServiceName
        self.macAddress = macAddress
        self.serverCertFingerprint = serverCertFingerprint
        self.manufacturer = manufacturer
        self.model = model
        self.apps = apps
    }
}

public struct TVDiscoveredDevice: Identifiable, Equatable, Sendable {
    public var id: String { serviceName }
    public var serviceName: String
    public var displayName: String
    public var host: String?
    public var port: Int

    public init(serviceName: String, displayName: String, host: String? = nil, port: Int = 6466) {
        self.serviceName = serviceName
        self.displayName = displayName
        self.host = host
        self.port = port
    }
}

public enum TVConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case waking
    case needsRepairing(String)
    case localNetworkDenied
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .connecting, .waking: return true
        default: return false
        }
    }

    public var statusLabel: String {
        switch self {
        case .disconnected: return "En espera"
        case .connecting: return "Conectando…"
        case .connected: return "Conectado"
        case .waking: return "Despertando…"
        case .needsRepairing: return "Requiere vincular"
        case .localNetworkDenied: return "Sin permiso de red local"
        case .error: return "Sin conexión"
        }
    }
}

public struct TVLiveStatus: Equatable, Sendable {
    public var isPoweredOn: Bool?
    public var currentAppPackage: String?
    public var volumeLevel: Int?
    public var volumeMax: Int?
    public var isMuted: Bool?
    public var imeActive: Bool
    public var imeText: String
    public var imeLabel: String?
    public var deviceManufacturer: String?
    public var deviceModel: String?
    public var deviceSoftwareVersion: String?

    public static let empty = TVLiveStatus(
        isPoweredOn: nil,
        currentAppPackage: nil,
        volumeLevel: nil,
        volumeMax: nil,
        isMuted: nil,
        imeActive: false,
        imeText: "",
        imeLabel: nil,
        deviceManufacturer: nil,
        deviceModel: nil,
        deviceSoftwareVersion: nil
    )

    public var currentAppDisplayName: String? {
        TVAppShortcut.friendlyName(for: currentAppPackage)
    }
}

public enum TVKeyDirection: Int32, Sendable {
    case unknown = 0
    case startLong = 1
    case endLong = 2
    case short = 3
}

public enum TVKeyCode: Int32, Sendable, CaseIterable {
    case home = 3
    case back = 4
    case dpadUp = 19
    case dpadDown = 20
    case dpadLeft = 21
    case dpadRight = 22
    case dpadCenter = 23
    case volumeUp = 24
    case volumeDown = 25
    case power = 26
    case enter = 66
    case delete = 67
    case menu = 82
    case search = 84
    case mediaPlayPause = 85
    case mediaStop = 86
    case mediaNext = 87
    case mediaPrevious = 88
    case mediaRewind = 89
    case mediaFastForward = 90
    case mediaPlay = 126
    case mediaPause = 127
    case volumeMute = 164
    case channelUp = 166
    case channelDown = 167
    case tv = 170
    case settings = 176
    case tvInput = 178
    case hdmi1 = 243
    case hdmi2 = 244
    case hdmi3 = 245
    case hdmi4 = 246
}

public struct TVRemoteFeature: OptionSet, Sendable, Equatable {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let ping = TVRemoteFeature(rawValue: 1 << 0)
    public static let key = TVRemoteFeature(rawValue: 1 << 1)
    public static let ime = TVRemoteFeature(rawValue: 1 << 2)
    public static let voice = TVRemoteFeature(rawValue: 1 << 3)
    public static let unknown1 = TVRemoteFeature(rawValue: 1 << 4)
    public static let power = TVRemoteFeature(rawValue: 1 << 5)
    public static let volume = TVRemoteFeature(rawValue: 1 << 6)
    public static let appLink = TVRemoteFeature(rawValue: 1 << 9)

    public static let defaultClientFeatures: TVRemoteFeature = [
        .ping, .key, .ime, .power, .volume, .appLink
    ]
}

public enum TVRemoteError: LocalizedError, Sendable, Equatable {
    case invalidAddress(String)
    case invalidPairingCode
    case pairingHashMismatch
    case pairingRejected(Int)
    case connectionClosed(String)
    case timeout(String)
    case localNetworkDenied
    case certificateFingerprintMismatch
    case identityCreationFailed(String)
    case protocolError(String)
    case invalidMACAddress(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress(let addr):
            return "Dirección inválida: \(addr)"
        case .invalidPairingCode:
            return "El código debe tener exactamente 6 caracteres hexadecimales (0–9, A–F)."
        case .pairingHashMismatch:
            return "El código de vinculación no coincide con el televisor. Verifica los 6 caracteres en pantalla."
        case .pairingRejected(let status):
            return "El televisor rechazó la vinculación (código \(status))."
        case .connectionClosed(let reason):
            return reason.isEmpty ? "Se perdió la conexión con el televisor." : reason
        case .timeout(let detail):
            return detail.isEmpty ? "El televisor no respondió a tiempo." : detail
        case .localNetworkDenied:
            return "Permiso de Red local denegado. Actívalo en Ajustes del Sistema → Privacidad y seguridad → Red local → MacPulse."
        case .certificateFingerprintMismatch:
            return "El certificado del televisor cambió. Vuelve a vincularlo para confiar en él."
        case .identityCreationFailed(let detail):
            return "No se pudo crear la identidad TLS local: \(detail)"
        case .protocolError(let detail):
            return "Error de protocolo del televisor: \(detail)"
        case .invalidMACAddress(let mac):
            return "Dirección MAC inválida: \(mac)"
        }
    }
}
