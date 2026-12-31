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
                Toggle("Consumo energético (W)", isOn: $appState.menuBarConfig.showPower)
                Toggle("Batería (%)", isOn: $appState.menuBarConfig.showBattery)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)

            Divider()
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Unidad de red")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $appState.networkSpeedUnit) {
                        Text("MB/s").tag(NetworkSpeedUnit.bytes)
                        Text("Mbps").tag(NetworkSpeedUnit.bits)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 132)
                }

                Text("Elige entre bytes por segundo (MB/s) o bits por segundo (Mbps).")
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

            TVRemoteSettingsSection(tvRemote: appState.tvRemote)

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

            VStack(spacing: 6) {
                Toggle(
                    "Iniciar al arrancar macOS",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    )
                )
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.callout)
            .disabled(!launchAtLogin.isAvailable)

            if let errorMessage = launchAtLogin.errorMessage {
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

private struct TVRemoteSettingsSection: View {
    @Bindable var tvRemote: TVRemoteController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Televisor (Android TV / Google TV)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Toggle("Habilitar control remoto de TV", isOn: $tvRemote.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)

            if tvRemote.isEnabled {
                HStack(spacing: 8) {
                    Text("Tema del mando")
                        .font(.callout)
                    Spacer(minLength: 4)
                    Picker("", selection: $tvRemote.theme) {
                        ForEach(TVRemoteTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                }

                Text(tvRemote.theme.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(
                tvRemote.isEnabled
                    ? "Muestra la tarjeta de mando en el popover y la pestaña TV en Detalle. Se conecta solo al abrir la interfaz."
                    : "Desactivado: cero tráfico de red y sin consumo en reposo."
            )
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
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
