import SwiftUI
import MacPulseCore

@MainActor
@Observable
final class StorageTabUIState {
    var ejectFeedback: String?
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
                    Text("Volúmenes montados, actividad de lectura/escritura y escáner de carpetas grandes")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    appState.refreshVolumesNow()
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

            // Actividad I/O en vivo (aislada para no re-evaluar el escáner cada segundo)
            DiskIOCardView(appState: appState, historyWindow: historyWindow)

            // Volúmenes montados
            MountedVolumesCardView(appState: appState, uiState: uiState)

            // Escáner rápido de carpetas grandes
            DiskScannerView(appState: appState, uiState: scannerUIState)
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
