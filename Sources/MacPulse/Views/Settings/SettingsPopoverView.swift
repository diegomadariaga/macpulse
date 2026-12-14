import SwiftUI
import MacPulseCore

struct SettingsPopoverView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Visible en la barra de menú")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Toggle("Velocidad de red (↓ / ↑)", isOn: $appState.menuBarConfig.showNetwork)
                Toggle("Uso de CPU (%)", isOn: $appState.menuBarConfig.showCPU)
                Toggle("Uso de GPU (%)", isOn: $appState.menuBarConfig.showGPU)
                Toggle("Memoria RAM (%)", isOn: $appState.menuBarConfig.showMemory)
                Toggle("Almacenamiento principal (%)", isOn: $appState.menuBarConfig.showDisk)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)

            Divider()
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Refresco de red")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $appState.networkRefreshInterval) {
                        Text("1 s").tag(1)
                        Text("2 s").tag(2)
                        Text("3 s").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 132)
                }

                Text("Promedio móvil de 3 s y filtro de ruido (< 1 KB/s) en los números; el gráfico sigue en tiempo real.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Con el popover y la ventana cerrados, MacPulse solo muestrea las métricas activas arriba para ahorrar batería.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .padding(.vertical, 2)

            LaunchAtLoginSettingsSection(launchAtLogin: appState.launchAtLogin)

            Divider()
                .padding(.vertical, 2)

            UpdatesSettingsSection(updater: appState.updater)
        }
        .padding(11)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct LaunchAtLoginSettingsSection: View {
    @Bindable var launchAtLogin: LaunchAtLoginController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sistema")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Toggle(
                "Iniciar al arrancar macOS",
                isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)
            .disabled(!launchAtLogin.isAvailable)

            if launchAtLogin.requiresApproval {
                HStack(spacing: 8) {
                    Text("Requiere aprobación en Ajustes del Sistema → Ítems de inicio.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Abrir Ajustes") {
                        launchAtLogin.openSystemSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else if let errorMessage = launchAtLogin.errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !launchAtLogin.isAvailable {
                Text("Disponible al ejecutar MacPulse desde MacPulse.app (por ejemplo en /Applications).")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Abre MacPulse automáticamente en la barra de menú al iniciar sesión.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            launchAtLogin.refresh()
        }
    }
}

private struct UpdatesSettingsSection: View {
    @Bindable var updater: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Actualizaciones")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Toggle("Buscar actualizaciones al abrir", isOn: $updater.checkForUpdatesOnLaunch)
                Toggle("Actualizar automáticamente", isOn: $updater.autoUpdateEnabled)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)

            Text(
                updater.autoUpdateEnabled
                    ? "Si hay una nueva versión, MacPulse la descargará, verificará su integridad y se reiniciará sola."
                    : "Al abrir MacPulse te avisará si hay una versión nueva para que decidas si actualizar."
            )
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Versión actual: v\(updater.currentVersionString)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(statusSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)

                if let release = updater.availableRelease, !updater.isBusy {
                    Button("Actualizar a \(release.tagName)") {
                        updater.installUpdate(release)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                } else {
                    Button(updater.isBusy ? "Buscando…" : "Buscar ahora") {
                        updater.checkForUpdates(userInitiated: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(updater.isBusy)
                }
            }
            .padding(.top, 2)
        }
    }

    private var statusSubtitle: String {
        switch updater.status {
        case .idle:
            return "Aún no comprobado en esta sesión"
        case .checking:
            return "Comprobando en GitHub Releases…"
        case .upToDate:
            return "Tienes la última versión disponible"
        case .available(let release):
            return "Disponible \(release.tagName)"
        case .downloading(let release, let progress):
            return "Descargando \(release.tagName) (\(Int((progress * 100).rounded()))%)"
        case .verifying:
            return "Verificando SHA-256…"
        case .installing:
            return "Instalando y reiniciando…"
        case .error:
            return "Error al comprobar o instalar"
        }
    }
}
