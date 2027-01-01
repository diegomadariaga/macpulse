import SwiftUI
import MacPulseCore

struct MemoryTabView: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Memoria RAM")
                        .font(.title2.weight(.semibold))
                    Text("Uso físico, compresión, presión de memoria, Swap y procesos principales")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                MemoryPressureHeaderBadge(appState: appState)
            }

            MemoryPhysicalCard(appState: appState, historyWindow: historyWindow)
            TopMemoryProcessesCard(appState: appState)
        }
    }
}

private struct MemoryPressureHeaderBadge: View {
    let appState: AppState

    var body: some View {
        PressureBadge(pressure: appState.memory.pressure)
    }
}

private struct MemoryPhysicalCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        MetricCard(
            title: "Uso de memoria física",
            systemImage: "memorychip",
            accent: .teal,
            trailingText:
                "\(Formatting.memoryBytes(appState.memory.usedBytes)) / \(Formatting.memoryBytes(appState.memory.totalBytes)) (\(Formatting.percent(appState.memory.usagePercent, decimals: 1)))"
        ) {
            MemorySegmentedBar(memory: appState.memory)
                .frame(height: 14)

            HStack(spacing: 18) {
                legendItem("Apps", Formatting.memoryBytes(appState.memory.appBytes), .teal)
                legendItem("Wired", Formatting.memoryBytes(appState.memory.wiredBytes), .orange)
                legendItem("Comprimida", Formatting.memoryBytes(appState.memory.compressedBytes), .purple)
                legendItem("Disponible", Formatting.memoryBytes(appState.memory.freeBytes), .secondary.opacity(0.4))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Swap usado")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(
                        appState.memory.swapTotalBytes > 0
                            ? "\(Formatting.memoryBytes(appState.memory.swapUsedBytes)) / \(Formatting.memoryBytes(appState.memory.swapTotalBytes))"
                            : Formatting.memoryBytes(appState.memory.swapUsedBytes)
                    )
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                }
            }
            .padding(.top, 2)

            SparklineView(
                series: [SparklineSeries(values: appState.memoryValues(for: historyWindow), color: .teal, label: "RAM")],
                maxValue: 100,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.percent($0, decimals: 1) },
                showPeakLabel: true
            )
            .frame(height: 115)
            .padding(.top, 4)
        }
    }

    private func legendItem(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
        }
    }
}

private struct TopMemoryProcessesCard: View {
    let appState: AppState

    var body: some View {
        MetricCard(
            title: "Top procesos por memoria RAM",
            systemImage: "list.bullet.rectangle",
            accent: .teal,
            trailingText: "Procesos del usuario"
        ) {
            if appState.topMemoryProcesses.isEmpty {
                Text("Recopilando procesos...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    HStack {
                        Text("Proceso").frame(maxWidth: .infinity, alignment: .leading)
                        Text("PID").frame(width: 60, alignment: .trailing)
                        Text("RAM").frame(width: 90, alignment: .trailing)
                        Text("CPU").frame(width: 72, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                    Divider()

                    ForEach(appState.topMemoryProcesses) { proc in
                        HStack {
                            Text(proc.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(proc.pid)")
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .trailing)
                            Text(Formatting.memoryBytes(proc.memoryBytes))
                                .fontWeight(.semibold)
                                .frame(width: 90, alignment: .trailing)
                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .padding(.vertical, 2)
                        .help(proc.path ?? proc.name)
                    }
                }
            }
        }
    }
}
