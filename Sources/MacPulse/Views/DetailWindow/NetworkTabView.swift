import SwiftUI
import MacPulseCore

struct NetworkTabView: View {
    @Bindable var appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Red")
                        .font(.title2.weight(.semibold))
                    Text("Ancho de banda en tiempo real e interfaces activas")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reiniciar sesión") {
                    appState.resetNetworkSession()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            MetricCard(
                title: "Tráfico global (\(historyWindow.displayTitle))",
                systemImage: "waveform.path.ecg",
                accent: .blue,
                trailingText: appState.network.primaryInterfaceDisplayName
            ) {
                HStack(spacing: 24) {
                    statBlock(
                        label: "Bajada", value: Formatting.speed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit),
                        color: .blue)
                    statBlock(
                        label: "Subida", value: Formatting.speed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit),
                        color: .green)
                    Divider().frame(height: 32)
                    statBlock(label: "Bajado (sesión)", value: Formatting.bytes(appState.network.sessionDownloadBytes), color: .primary)
                    statBlock(label: "Subido (sesión)", value: Formatting.bytes(appState.network.sessionUploadBytes), color: .primary)
                    Spacer()
                }

                SparklineView(
                    series: [
                        SparklineSeries(values: appState.networkDownloadValues(for: historyWindow), color: .blue, label: "Bajada"),
                        SparklineSeries(
                            values: appState.networkUploadValues(for: historyWindow),
                            color: .green,
                            fillOpacity: 0.14,
                            label: "Subida"
                        )
                    ],
                    minCeiling: 64 * 1024,
                    showGrid: true,
                    interactive: true,
                    sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                    valueFormatter: { Formatting.speed($0, unit: appState.networkSpeedUnit) },
                    showPeakLabel: true
                )
                .frame(height: 140)
                .padding(.top, 4)
            }

            MetricCard(
                title: "Interfaces activas",
                systemImage: "cable.connector.horizontal",
                accent: .blue,
                trailingText: "\(appState.network.interfaces.count) detectada(s)"
            ) {
                if appState.network.interfaces.isEmpty {
                    Text("No se detectaron interfaces de red activas.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(appState.network.interfaces) { iface in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(iface.isActive ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 8, height: 8)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(iface.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(iface.ipAddress ?? "Sin IP asignada")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 2) {
                                    HStack(spacing: 10) {
                                        Text("↓ \(Formatting.speed(iface.downloadBytesPerSec, unit: appState.networkSpeedUnit))")
                                            .foregroundStyle(.blue)
                                        Text("↑ \(Formatting.speed(iface.uploadBytesPerSec, unit: appState.networkSpeedUnit))")
                                            .foregroundStyle(.green)
                                    }
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()

                                    Text(
                                        "Sesión: ↓\(Formatting.bytes(iface.sessionDownloadBytes)) · ↑\(Formatting.bytes(iface.sessionUploadBytes))"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                }
                            }
                            .padding(.vertical, 4)

                            if iface.id != appState.network.interfaces.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func statBlock(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }
}
