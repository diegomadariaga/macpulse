import SwiftUI
import MacPulseCore

struct ComputeTabView: View {
    @Bindable var appState: AppState

    private let coreColumns = [
        GridItem(.adaptive(minimum: 95, maximum: 140), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CPU y GPU")
                    .font(.title2.weight(.semibold))
                Text("Desglose por núcleos Apple Silicon, aceleración gráfica y procesos principales")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // CPU
            MetricCard(
                title: "CPU",
                systemImage: "cpu",
                accent: .indigo,
                trailingText: Formatting.percent(appState.cpu.totalUsage, decimals: 1)
            ) {
                HStack(spacing: 24) {
                    miniStat("Usuario", Formatting.percent(appState.cpu.userUsage, decimals: 1), .indigo)
                    miniStat("Sistema", Formatting.percent(appState.cpu.systemUsage, decimals: 1), .orange)
                    miniStat("Inactivo", Formatting.percent(appState.cpu.idleUsage, decimals: 1), .secondary)
                    Spacer()
                    if appState.cpu.performanceCoreCount > 0 {
                        Text("\(appState.cpu.performanceCoreCount) P-cores · \(appState.cpu.efficiencyCoreCount) E-cores")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                SparklineView(
                    series: [SparklineSeries(values: appState.cpuHistory.elements, color: .indigo)],
                    maxValue: 100,
                    showGrid: true
                )
                .frame(height: 105)

                if !appState.cpu.cores.isEmpty {
                    Divider().padding(.vertical, 2)
                    Text("Uso por núcleo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: coreColumns, spacing: 8) {
                        ForEach(appState.cpu.cores) { core in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(core.kind.rawValue) \(core.id + 1)")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(Formatting.percent(core.usage))
                                        .font(.system(size: 11, weight: .semibold))
                                        .monospacedDigit()
                                }
                                ProgressView(value: core.usage, total: 100)
                                    .tint(core.kind == .performance ? .indigo : .cyan)
                                    .controlSize(.small)
                            }
                            .padding(7)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            // GPU
            MetricCard(
                title: "GPU — \(appState.gpu.modelName)",
                systemImage: "gpu",
                accent: .purple,
                trailingText: Formatting.percent(appState.gpu.deviceUtilization, decimals: 1)
            ) {
                HStack(spacing: 24) {
                    miniStat("Dispositivo", Formatting.percent(appState.gpu.deviceUtilization, decimals: 1), .purple)
                    miniStat("Renderer", Formatting.percent(appState.gpu.rendererUtilization, decimals: 1), .pink)
                    miniStat("Tiler", Formatting.percent(appState.gpu.tilerUtilization, decimals: 1), .blue)
                    Spacer()
                    if appState.gpu.inUseMemoryBytes > 0 {
                        miniStat("VRAM en uso", Formatting.memoryBytes(appState.gpu.inUseMemoryBytes), .primary)
                    }
                    if appState.gpu.allocatedMemoryBytes > 0 {
                        miniStat("Asignada", Formatting.memoryBytes(appState.gpu.allocatedMemoryBytes), .secondary)
                    }
                }

                SparklineView(
                    series: [SparklineSeries(values: appState.gpuHistory.elements, color: .purple)],
                    maxValue: 100,
                    showGrid: true
                )
                .frame(height: 95)
            }

            // Top procesos CPU
            MetricCard(
                title: "Top procesos por CPU",
                systemImage: "list.number",
                accent: .indigo,
                trailingText: "Solo lectura"
            ) {
                if appState.topCPUProcesses.isEmpty {
                    Text("Recopilando procesos...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        HStack {
                            Text("Proceso").frame(maxWidth: .infinity, alignment: .leading)
                            Text("PID").frame(width: 60, alignment: .trailing)
                            Text("CPU").frame(width: 72, alignment: .trailing)
                            Text("RAM").frame(width: 82, alignment: .trailing)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                        Divider()

                        ForEach(appState.topCPUProcesses) { proc in
                            HStack {
                                Text(proc.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("\(proc.pid)")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 60, alignment: .trailing)
                                Text(String(format: "%.1f%%", proc.cpuPercent))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(proc.cpuPercent > 50 ? .orange : .primary)
                                    .frame(width: 72, alignment: .trailing)
                                Text(Formatting.memoryBytes(proc.memoryBytes))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 82, alignment: .trailing)
                            }
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    private func miniStat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.weight(.semibold))
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }
}
