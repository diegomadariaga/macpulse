import SwiftUI
import MacPulseCore

@MainActor
@Observable
final class StorageTabUIState {
    var ejectFeedback: String?
    var confirmEmptyTrash: Bool = false
    var trashFeedback: String?
}

struct StorageTabView: View {
    @Bindable var appState: AppState
    let historyWindow: HistoryWindow
    @Bindable var uiState: StorageTabUIState
    @Bindable var scannerUIState: DiskScannerUIState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Almacenamiento")
                        .font(.title2.weight(.semibold))
                    Text("Volúmenes montados, actividad I/O, salud SMART NVMe y escáner visual de espacio")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    appState.refreshVolumesNow()
                    appState.refreshNVMeSMART(force: true)
                } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let ejectFeedback = uiState.ejectFeedback {
                Text(ejectFeedback)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let trashFeedback = uiState.trashFeedback {
                Text(trashFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Actividad I/O en vivo (aislada para no re-evaluar el escáner cada segundo)
            DiskIOCardView(appState: appState, historyWindow: historyWindow)

            // Volúmenes montados
            MountedVolumesCardView(appState: appState, uiState: uiState)

            // Salud SMART NVMe del SSD interno
            if !appState.nvmeSMARTDevices.isEmpty {
                NVMeSMARTCardView(devices: appState.nvmeSMARTDevices)
            }

            // Accesos rápidos de limpieza ("Developer & macOS Caches")
            DeveloperCachesCardView(
                appState: appState,
                uiState: uiState,
                scannerUIState: scannerUIState
            )

            // Escáner rápido de carpetas grandes + Treemap interactivo
            DiskScannerView(appState: appState, uiState: scannerUIState)
        }
        .alert("¿Vaciar la Papelera de macOS?", isPresented: $uiState.confirmEmptyTrash) {
            Button("Cancelar", role: .cancel) {}
            Button("Vaciar Papelera", role: .destructive) {
                do {
                    let count = try appState.emptyUserTrash()
                    uiState.trashFeedback =
                        count > 0
                        ? "Se eliminaron \(count) elemento(s) de la Papelera."
                        : "La Papelera ya estaba vacía."
                } catch {
                    uiState.trashFeedback = "No se pudo vaciar la Papelera: \(error.localizedDescription)"
                }
            }
        } message: {
            Text("Esta acción eliminará permanentemente los archivos dentro de ~/.Trash y no se puede deshacer.")
        }
    }
}

private struct DiskIOCardView: View {
    @Bindable var appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        MetricCard(
            title: "Actividad de disco (\(historyWindow.displayTitle))",
            systemImage: "waveform.path.ecg",
            accent: .orange
        ) {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lectura")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Formatting.speed(appState.storage.readBytesPerSec))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.blue)
                        .monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Escritura")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Formatting.speed(appState.storage.writeBytesPerSec))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.orange)
                        .monospacedDigit()
                }
                Spacer()
            }

            SparklineView(
                series: [
                    SparklineSeries(values: appState.diskReadValues(for: historyWindow), color: .blue, label: "Lectura"),
                    SparklineSeries(
                        values: appState.diskWriteValues(for: historyWindow),
                        color: .orange,
                        fillOpacity: 0.14,
                        label: "Escritura"
                    )
                ],
                minCeiling: 1024 * 1024,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.speed($0) },
                showPeakLabel: true
            )
            .frame(height: 95)
        }
    }
}

private struct MountedVolumesCardView: View {
    @Bindable var appState: AppState
    @Bindable var uiState: StorageTabUIState

    var body: some View {
        MetricCard(
            title: "Volúmenes montados",
            systemImage: "externaldrive.connected.to.line.below",
            accent: .orange,
            trailingText: "\(appState.storage.volumes.count) volumen(es)"
        ) {
            VStack(spacing: 12) {
                ForEach(appState.storage.volumes) { vol in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: vol.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                                .foregroundStyle(vol.isInternal ? .orange : .blue)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(vol.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(vol.mountPath)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()

                            Button {
                                appState.openVolumeInFinder(vol)
                            } label: {
                                Label("Finder", systemImage: "folder")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if vol.isRemovable && !vol.isRoot {
                                Button {
                                    let ok = appState.ejectVolume(vol)
                                    uiState.ejectFeedback = ok ? nil : "No se pudo expulsar \(vol.name). Asegúrate de que no esté en uso."
                                } label: {
                                    Label("Expulsar", systemImage: "eject.fill")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }

                        ProgressView(value: vol.usagePercent, total: 100)
                            .tint(vol.usagePercent > 88 ? .red : .orange)

                        HStack(spacing: 14) {
                            Text("Usado: \(Formatting.diskBytes(vol.usedBytes)) / \(Formatting.diskBytes(vol.totalBytes))")
                            Text("Disponible: \(Formatting.diskBytes(vol.availableBytes))")
                            if vol.purgeableBytes > 100 * 1024 * 1024 {
                                Text("(incl. \(Formatting.diskBytes(vol.purgeableBytes)) purgable)")
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(Formatting.percent(vol.usagePercent, decimals: 1))
                                .fontWeight(.medium)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }

                    if vol.id != appState.storage.volumes.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

private struct NVMeSMARTCardView: View {
    let devices: [NVMeSMARTHealth]

    var body: some View {
        MetricCard(
            title: "Salud SMART del SSD (NVMe)",
            systemImage: "heart.text.square.fill",
            accent: devices.allSatisfy(\.isHealthy) ? .green : .orange,
            trailingText: devices.first?.statusLabel
        ) {
            VStack(spacing: 12) {
                ForEach(devices) { ssd in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "internaldrive.fill")
                                .foregroundStyle(ssd.isHealthy ? .green : .orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ssd.modelName)
                                    .font(.system(size: 13, weight: .semibold))
                                if let fw = ssd.firmwareRevision {
                                    Text("Firmware \(fw)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            Text(ssd.statusLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ssd.isHealthy ? .green : .orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((ssd.isHealthy ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                        }

                        if let health = ssd.healthRemainingPercent {
                            VStack(alignment: .leading, spacing: 4) {
                                ProgressView(value: Double(health), total: 100)
                                    .tint(health > 50 ? .green : (health > 20 ? .orange : .red))
                                HStack {
                                    Text("Vida útil restante: \(health)%")
                                    if let used = ssd.percentageUsed {
                                        Text("(Desgaste: \(used)%)")
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    if let spare = ssd.availableSparePercent {
                                        Text("Reserva disponible: \(spare)%")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            }
                        }

                        HStack(spacing: 20) {
                            if let temp = ssd.temperatureCelsius {
                                smartStat(label: "Temperatura", value: Formatting.temperature(temp, decimals: 0))
                            }
                            if let tbw = ssd.terabytesWritten {
                                smartStat(label: "Escrito (TBW)", value: String(format: "%.2f TB", tbw))
                            }
                            if let tbr = ssd.terabytesRead {
                                smartStat(label: "Leído", value: String(format: "%.2f TB", tbr))
                            }
                            if let hours = ssd.powerOnHours {
                                smartStat(label: "Encendido", value: "\(hours) h")
                            }
                            if let errors = ssd.mediaErrors {
                                smartStat(label: "Errores de medio", value: "\(errors)")
                            }
                            Spacer()
                        }
                    }

                    if ssd.id != devices.last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    private func smartStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
    }
}

private struct DeveloperCachesCardView: View {
    @Bindable var appState: AppState
    @Bindable var uiState: StorageTabUIState
    @Bindable var scannerUIState: DiskScannerUIState

    var body: some View {
        let totalAnalyzed: UInt64? = {
            let known = appState.cleanupPresets.compactMap(\.sizeBytes)
            guard !known.isEmpty else { return nil }
            return known.reduce(0, &+)
        }()

        return MetricCard(
            title: "Accesos rápidos — Developer & macOS Caches",
            systemImage: "sparkles.rectangle.stack",
            accent: .purple,
            trailingText: totalAnalyzed.map { "Total: \(Formatting.diskBytes($0))" }
        ) {
            HStack(spacing: 10) {
                Button {
                    appState.analyzeCleanupPresets()
                } label: {
                    Label(
                        appState.isAnalyzingPresets ? "Analizando cachés…" : "Analizar cachés",
                        systemImage: "wand.and.stars"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(appState.isAnalyzingPresets)

                if appState.isAnalyzingPresets {
                    ProgressView()
                        .controlSize(.small)
                    Button("Cancelar", role: .destructive) {
                        appState.cancelCleanupPresetsAnalysis()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()
            }

            if let presetsError = appState.presetsError {
                Text(presetsError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            VStack(spacing: 6) {
                ForEach(appState.cleanupPresets) { preset in
                    HStack(spacing: 10) {
                        Image(systemName: preset.systemImage)
                            .foregroundStyle(preset.isTrash ? .red : (preset.exists ? .purple : .secondary))
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.title)
                                .font(.system(size: 12.5, weight: .medium))
                            Text(preset.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if let size = preset.sizeBytes {
                            Text(Formatting.diskBytes(size))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(size > 0 ? .primary : .secondary)
                                .monospacedDigit()
                        } else if !preset.exists {
                            Text("No instalado")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else {
                            Text("—")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }

                        if let primaryURL = preset.primaryURL, preset.exists {
                            Button {
                                scannerUIState.pathStack.removeAll()
                                scannerUIState.visibleLimit = 35
                                appState.startDiskScan(at: primaryURL)
                            } label: {
                                Text("Escanear")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(appState.isScanning)

                            Button {
                                appState.openInFinder(primaryURL)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Abrir en Finder")
                        }

                        if preset.isTrash {
                            Button(role: .destructive) {
                                uiState.confirmEmptyTrash = true
                            } label: {
                                Text("Vaciar")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.vertical, 3)

                    if preset.id != appState.cleanupPresets.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}
