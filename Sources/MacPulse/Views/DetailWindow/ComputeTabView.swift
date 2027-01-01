import SwiftUI
import MacPulseCore

struct ComputeTabView: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CPU y GPU")
                    .font(.title2.weight(.semibold))
                Text("Desglose por núcleos Apple Silicon, aceleración gráfica y procesos principales")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            CPUCoreGridCard(appState: appState, historyWindow: historyWindow)
            GPUCard(appState: appState, historyWindow: historyWindow)
            SiliconEnginesCard(
                siliconEnergy: appState.siliconEnergy,
                aneValues: appState.anePowerValues(for: historyWindow),
                historyWindow: historyWindow
            )
            TopProcessesCard(appState: appState)
        }
    }
}

private struct CPUCoreGridCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    private let coreColumns = [
        GridItem(.adaptive(minimum: 95, maximum: 140), spacing: 8)
    ]

    var body: some View {
        MetricCard(
            title: "CPU",
            systemImage: "cpu",
            accent: .indigo,
            trailingText: Formatting.percent(appState.cpu.totalUsage, decimals: 1)
        ) {
            HStack(spacing: 24) {
                ComputeMiniStat(label: "Usuario", value: Formatting.percent(appState.cpu.userUsage, decimals: 1), color: .indigo)
                ComputeMiniStat(label: "Sistema", value: Formatting.percent(appState.cpu.systemUsage, decimals: 1), color: .orange)
                ComputeMiniStat(label: "Inactivo", value: Formatting.percent(appState.cpu.idleUsage, decimals: 1), color: .secondary)
                Spacer()
                if appState.cpu.performanceCoreCount > 0 {
                    Text("\(appState.cpu.performanceCoreCount) P-cores · \(appState.cpu.efficiencyCoreCount) E-cores")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            SparklineView(
                series: [SparklineSeries(values: appState.cpuValues(for: historyWindow), color: .indigo, label: "CPU")],
                maxValue: 100,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.percent($0, decimals: 1) },
                showPeakLabel: true
            )
            .frame(height: 105)

            if !appState.cpu.cores.isEmpty {
                Divider().padding(.vertical, 2)
                let performanceCores = appState.cpu.cores.filter { $0.kind == .performance }
                let efficiencyCores = appState.cpu.cores.filter { $0.kind == .efficiency }

                if !performanceCores.isEmpty && !efficiencyCores.isEmpty {
                    clusterSection(title: "Clúster de Rendimiento (P)", cores: performanceCores, prefix: "P")
                    clusterSection(title: "Clúster de Eficiencia (E)", cores: efficiencyCores, prefix: "E")
                } else {
                    Text("Uso por núcleo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: coreColumns, spacing: 8) {
                        ForEach(Array(appState.cpu.cores.enumerated()), id: \.element.id) { index, core in
                            CPUCoreTile(label: "\(core.kind.rawValue) \(index + 1)", core: core)
                        }
                    }
                }
            }
        }
    }

    private func clusterSection(title: String, cores: [CPUCoreUsage], prefix: String) -> some View {
        let average = cores.isEmpty ? 0 : cores.reduce(0.0) { $0 + $1.usage } / Double(cores.count)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Media \(Formatting.percent(average, decimals: 1))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            LazyVGrid(columns: coreColumns, spacing: 8) {
                ForEach(Array(cores.enumerated()), id: \.element.id) { index, core in
                    CPUCoreTile(label: "\(prefix)\(index + 1)", core: core)
                }
            }
        }
    }
}

private struct GPUCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        MetricCard(
            title: "GPU — \(appState.gpu.modelName)",
            systemImage: "gpu",
            accent: .purple,
            trailingText: Formatting.percent(appState.gpu.deviceUtilization, decimals: 1)
        ) {
            HStack(spacing: 24) {
                ComputeMiniStat(
                    label: "Dispositivo",
                    value: Formatting.percent(appState.gpu.deviceUtilization, decimals: 1),
                    color: .purple
                )
                ComputeMiniStat(
                    label: "Renderer",
                    value: Formatting.percent(appState.gpu.rendererUtilization, decimals: 1),
                    color: .pink
                )
                ComputeMiniStat(
                    label: "Tiler",
                    value: Formatting.percent(appState.gpu.tilerUtilization, decimals: 1),
                    color: .blue
                )
                Spacer()
                if appState.gpu.inUseMemoryBytes > 0 {
                    ComputeMiniStat(label: "VRAM en uso", value: Formatting.memoryBytes(appState.gpu.inUseMemoryBytes), color: .primary)
                }
                if appState.gpu.allocatedMemoryBytes > 0 {
                    ComputeMiniStat(label: "Asignada", value: Formatting.memoryBytes(appState.gpu.allocatedMemoryBytes), color: .secondary)
                }
            }

            SparklineView(
                series: [SparklineSeries(values: appState.gpuValues(for: historyWindow), color: .purple, label: "GPU")],
                maxValue: 100,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.percent($0, decimals: 1) },
                showPeakLabel: true
            )
            .frame(height: 95)
        }
    }
}

private struct TopProcessesCard: View {
    let appState: AppState

    var body: some View {
        MetricCard(
            title: "Top procesos por CPU",
            systemImage: "list.number",
            accent: .indigo,
            trailingText: "Procesos del usuario"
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
                        .help(proc.path ?? proc.name)
                    }
                }
            }
        }
    }
}

private struct CPUCoreTile: View, Equatable {
    let label: String
    let core: CPUCoreUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Formatting.percent(core.usage))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            MiniBarView(
                fraction: core.usage / 100.0,
                color: core.kind == .performance ? .indigo : .cyan
            )
            .frame(height: 5)
        }
        .padding(7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct ComputeMiniStat: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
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
