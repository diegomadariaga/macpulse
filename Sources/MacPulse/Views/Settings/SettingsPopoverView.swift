import SwiftUI
import MacPulseCore

struct SettingsPopoverView: View {
    @Bindable var appState: AppState
    var onToggleHUD: (() -> Void)?
    @State private var draggedMetric: MenuBarMetric?
    @State private var dropTargetMetric: MenuBarMetric?

    var body: some View {
        let _ = appState.localizationRevision
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.tr("settings.menubar_header"))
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

                Toggle(L10n.tr("settings.alert_colors"), isOn: $appState.menuBarConfig.enableAlertColors)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.callout)
                    .padding(.top, 2)

                Text(L10n.tr("settings.alert_colors_hint"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("settings.network_menubar"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack {
                        Text(L10n.tr("settings.unit"))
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
                        Text(L10n.tr("settings.format"))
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
                        L10n.tr("settings.fixed_unit", appState.networkSpeedUnit.label),
                        isOn: $appState.menuBarConfig.fixedNetworkUnit
                    )
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.callout)
                }

                Text(L10n.tr("settings.idle_savings_hint"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                    .padding(.vertical, 2)

                SmartAlertsSettingsSection(alerts: appState.alerts)

                Divider()
                    .padding(.vertical, 2)

                GlobalHotkeyAndHUDSettingsSection(appState: appState, onToggleHUD: onToggleHUD)

                Divider()
                    .padding(.vertical, 2)

                LaunchAtLoginSettingsSection(launchAtLogin: appState.launchAtLogin, appState: appState)

                Divider()
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("settings.processes"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Toggle(L10n.tr("settings.allow_termination"), isOn: $appState.allowProcessTermination)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.callout)

                    Text(L10n.tr("settings.allow_termination_hint"))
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
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("settings.system"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack {
                Text(L10n.tr("settings.language"))
                    .font(.callout)
                Spacer()
                Picker("", selection: $appState.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 146)
            }

            Text(L10n.tr("settings.language_hint"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 6) {
                Toggle(
                    L10n.tr("settings.launch_at_login"),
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
                Text(L10n.tr("settings.launch_unavailable"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L10n.tr("settings.launch_hint"))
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

private struct SmartAlertsSettingsSection: View {
    @Bindable var alerts: AlertController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.tr("settings.alerts_header"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if alerts.config.isEnabled && alerts.isAvailableInCurrentBundle {
                    Button(L10n.tr("settings.alerts_test")) {
                        alerts.sendTestAlert()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            Toggle(L10n.tr("settings.alerts_enable"), isOn: $alerts.config.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)

            if alerts.config.isEnabled {
                if !alerts.isAvailableInCurrentBundle {
                    Text(L10n.tr("settings.alerts_unavailable"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if alerts.authorizationStatus == .denied {
                    HStack(spacing: 6) {
                        Text(L10n.tr("settings.alerts_auth_denied"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button(L10n.tr("settings.alerts_open_settings")) {
                            alerts.openSystemNotificationSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Toggle(
                        L10n.tr("settings.alerts_memory", Int(alerts.config.swapThresholdGB.rounded())),
                        isOn: $alerts.config.memoryEnabled
                    )
                    Toggle(
                        L10n.tr(
                            "settings.alerts_disk",
                            Int(alerts.config.diskFreeThresholdGB.rounded()),
                            Int(alerts.config.diskFreeThresholdPercent.rounded())
                        ),
                        isOn: $alerts.config.diskEnabled
                    )
                    Toggle(
                        L10n.tr(
                            "settings.alerts_cpu",
                            Int(alerts.config.cpuThresholdPercent.rounded()),
                            max(1, Int((alerts.config.cpuSustainedSeconds / 60.0).rounded()))
                        ),
                        isOn: $alerts.config.cpuEnabled
                    )
                    Toggle(L10n.tr("settings.alerts_thermal"), isOn: $alerts.config.thermalEnabled)
                    Toggle(
                        L10n.tr("settings.alerts_battery", Int(alerts.config.batteryThresholdPercent.rounded())),
                        isOn: $alerts.config.batteryEnabled
                    )
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .padding(.leading, 4)

                HStack {
                    Text(L10n.tr("settings.alerts_cooldown"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $alerts.config.cooldownSeconds) {
                        Text("5 min").tag(TimeInterval(300))
                        Text("10 min").tag(TimeInterval(600))
                        Text("30 min").tag(TimeInterval(1800))
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 158)
                }
            }

            Text(L10n.tr("settings.alerts_hint"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            alerts.refreshAuthorizationStatus()
        }
    }
}

private struct GlobalHotkeyAndHUDSettingsSection: View {
    @Bindable var appState: AppState
    var onToggleHUD: (() -> Void)?
    @State private var isRecording = false
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("settings.hotkey_header"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Toggle(L10n.tr("settings.hotkey_enable"), isOn: $appState.globalHotkeyConfig.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)

            if appState.globalHotkeyConfig.isEnabled {
                HStack(spacing: 6) {
                    Text(L10n.tr("settings.hotkey_shortcut"))
                        .font(.callout)
                    Spacer()
                    Text(isRecording ? L10n.tr("settings.hotkey_recording") : appState.globalHotkeyConfig.displayString)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isRecording ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08))
                        )
                    Button(isRecording ? "Esc" : L10n.tr("settings.hotkey_record")) {
                        if isRecording {
                            stopRecording()
                        } else {
                            startRecording()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if appState.globalHotkeyConfig.keyCode != GlobalHotkeyConfig.defaultKeyCode
                        || appState.globalHotkeyConfig.carbonModifiers != GlobalHotkeyConfig.defaultModifiers
                    {
                        Button(L10n.tr("settings.hotkey_reset")) {
                            appState.globalHotkeyConfig = .defaultShortcut
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Text(L10n.tr("settings.hotkey_hint"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let onToggleHUD {
                Toggle(
                    L10n.tr("settings.hud_toggle"),
                    isOn: Binding(
                        get: { appState.isFloatingHUDVisible },
                        set: { newValue in
                            if newValue != appState.isFloatingHUDVisible {
                                onToggleHUD()
                            }
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.callout)
                .padding(.top, 2)

                Text(L10n.tr("settings.hud_hint"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels recording
                stopRecording()
                return nil
            }
            let mods = GlobalHotkeyConfig.carbonModifiers(from: event.modifierFlags)
            let candidate = GlobalHotkeyConfig(
                isEnabled: true,
                keyCode: UInt32(event.keyCode),
                carbonModifiers: mods
            )
            if candidate.isValid {
                appState.globalHotkeyConfig = candidate
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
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
