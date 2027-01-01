import AppIntents
import Foundation
import MacPulseCore

extension Notification.Name {
    static let macPulseOpenDiskScannerIntent = Notification.Name("com.diegomadariaga.macpulse.intent.openDiskScanner")
}

struct GetMacStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Obtener estado del Mac"
    static let description = IntentDescription(
        "Devuelve un resumen rápido de CPU, memoria, almacenamiento, batería y estado térmico desde MacPulse."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let store = SystemSnapshotStore()
        let snapshot: SystemWidgetSnapshot
        if let cached = store.load(), abs(cached.updatedAt.timeIntervalSinceNow) < 15 {
            snapshot = cached
        } else {
            snapshot = SystemWidgetSnapshot.collectLiveSnapshot()
            store.save(snapshot)
        }
        let summary = snapshot.formattedStatusSummary()
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct OpenDiskScannerIntent: AppIntent {
    static let title: LocalizedStringResource = "Abrir escáner de disco"
    static let description = IntentDescription(
        "Abre MacPulse directamente en la pestaña de Almacenamiento y Escáner de Disco."
    )
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(name: .macPulseOpenDiskScannerIntent, object: nil)
        return .result(dialog: IntentDialog(stringLiteral: L10n.tr("intent.scanner.title")))
    }
}

struct GetNetworkStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Consultar IP y velocidad de red"
    static let description = IntentDescription(
        "Obtiene la interfaz activa, dirección IP local y velocidades actuales de descarga y subida."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let store = SystemSnapshotStore()
        let snapshot: SystemWidgetSnapshot
        if let cached = store.load(), abs(cached.updatedAt.timeIntervalSinceNow) < 10 {
            snapshot = cached
        } else {
            snapshot = SystemWidgetSnapshot.collectLiveSnapshot()
            store.save(snapshot)
        }
        let summary = snapshot.formattedNetworkSummary()
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct MacPulseShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetMacStatusIntent(),
            phrases: [
                "Obtener estado del Mac en \(.applicationName)",
                "Estado del sistema en \(.applicationName)",
                "Get Mac status in \(.applicationName)"
            ],
            shortTitle: "Estado del Mac",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: OpenDiskScannerIntent(),
            phrases: [
                "Abrir escáner de disco en \(.applicationName)",
                "Open disk scanner in \(.applicationName)"
            ],
            shortTitle: "Escáner de disco",
            systemImageName: "internaldrive"
        )
        AppShortcut(
            intent: GetNetworkStatusIntent(),
            phrases: [
                "Consultar IP y velocidad de red en \(.applicationName)",
                "Check IP and network speed in \(.applicationName)"
            ],
            shortTitle: "IP y red",
            systemImageName: "network"
        )
    }
}
