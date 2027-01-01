import SwiftUI
import MacPulseCore

struct SettingsPopoverView: View {
    @Bindable var appState: AppState
    @State private var draggedMetric: MenuBarMetric?
    @State private var dropTargetMetric: MenuBarMetric?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Barra de menú (arrastra para reordenar)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                VStack(spacing: 4) {
                    ForEach(appState.menuBarConfig.normalizedOrder) { metric in
                        MenuBarMetricSettingRow(
                            metric: metric,
                            isEnabled: Binding(
                                get: { appState.menuBarConfig.isEnabled(metric) },
                                set: { appState.menuBarConfig.setEnabled(metric, $0) }
                            ),
                            style: Binding(
                                get: { appState.menuBarConfig.style(for: metric) },
                                set: { appState.menuBarConfig.setStyle($0, for: metric) }
                            ),
                            isDropTarget: dropTargetMetric == metric && draggedMetric != metric
                        )
                        .draggable(metric.rawValue) {
                            HStack(spacing: 6) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.caption2)
                                Text(metric.displayName)
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .onAppear { draggedMetric = metric }
                        }
                        .dropDestination(for: String.self) { items, _ in
                            defer {
                                draggedMetric = nil
                                dropTargetMetric = nil
                            }
                            guard let raw = items.first,
                                let source = MenuBarMetric(rawValue: raw),
                                source != metric
                            else { return false }
                            withAnimation(.easeInOut(duration: 0.15)) {
                                appState.menuBarConfig.moveMetric(source, before: metric)
                            }
                            return true
                        } isTargeted: { targeted in
                            dropTargetMetric = targeted ? metric : (dropTargetMetric == metric ? nil : dropTargetMetric)
                        }
                    }
                }

                Toggle("Color de alerta en barra de menú", isOn: $appState.menuBarConfig.enableAlertColors)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.callout)
                    .padding(.top, 2)

                Text("Monocromo nativo en reposo; cambia a ámbar/rojo solo ante carga o presión crítica.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Red en barra de menú")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack {
                        Text("Unidad")
                            .font(.callout)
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

                    HStack {
                        Text("Formato")
                            .font(.callout)
                        Spacer()
                        Picker("", selection: $appState.menuBarConfig.networkDisplayMode) {
                            ForEach(NetworkDisplayMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 132)
                    }

                    Toggle(
                        "Unidad fija (siempre \(appState.networkSpeedUnit.label))",
                        isOn: $appState.menuBarConfig.fixedNetworkUnit
                    )
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.callout)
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

                VStack(alignment: .leading, spacing: 6) {
                    Text("Procesos")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Toggle("Permitir finalizar procesos", isOn: $appState.allowProcessTermination)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.callout)

                    Text("Habilita Terminar (SIGTERM) y Forzar salida (SIGKILL) con confirmación en las tablas de CPU y RAM.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()
                    .padding(.vertical, 2)

                TVRemoteSettingsSection(tvRemote: appState.tvRemote)

                Divider()
                    .padding(.vertical, 2)

                UpdatesSettingsSection(updater: appState.updater)
            }
            .padding(11)
        }
        .frame(maxHeight: 470)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct MenuBarMetricSettingRow: View {
    let metric: MenuBarMetric
    @Binding var isEnabled: Bool
    @Binding var style: MenuBarMetricStyle
    let isDropTarget: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 12)
                .help("Arrastra para cambiar el orden")

            Toggle(metric.displayName, isOn: $isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)

            Spacer(minLength: 4)

            if isEnabled && metric.availableStyles.count > 1 {
                Picker("", selection: $style) {
                    ForEach(metric.availableStyles) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 78)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isDropTarget ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isDropTarget ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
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
