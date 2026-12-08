import SwiftUI
import MacPulseCore

struct OverviewTabView: View {
    @Bindable var appState: AppState
    let onSelectTab: (DetailTab) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Resumen del sistema")
                .font(.title2.weight(.semibold))

            LazyVGrid(columns: columns, spacing: 14) {
                // Red
                MetricCard(
                    title: "Red",
                    systemImage: "network",
                    accent: .blue,
                    trailingText: appState.network.primaryInterfaceDisplayName,
                    onTap: { onSelectTab(.network) }
                ) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bajada")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Formatting.speed(appState.network.downloadBytesPerSec))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.blue)
                                .monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Subida")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Formatting.speed(appState.network.uploadBytesPerSec))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.green)
                                .monospacedDigit()
                        }
                        Spacer()
                    }

                    SparklineView(
                        series: [
                            SparklineSeries(values: appState.networkDownloadHistory.elements, color: .blue),
                            SparklineSeries(values: appState.networkUploadHistory.elements, color: .green, fillOpacity: 0.12)
                        ],
                        minCeiling: 64 * 1024,
                        showGrid: true
                    )
                    .frame(height: 82)

                    HStack {
                        Text(appState.network.localIPAddress.map { "IP: \($0)" } ?? "Sin IP")
                        Spacer()
                        Text("Sesión ↓\(Formatting.bytes(appState.network.sessionDownloadBytes)) · ↑\(Formatting.bytes(appState.network.sessionUploadBytes))")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }

                // CPU y GPU
                MetricCard(
                    title: "CPU y GPU",
                    systemImage: "cpu",
                    accent: .indigo,
                    trailingText: appState.gpu.modelName,
                    onTap: { onSelectTab(.compute) }
                ) {
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CPU")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Formatting.percent(appState.cpu.totalUsage, decimals: 1))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.indigo)
                                .monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GPU")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Formatting.percent(appState.gpu.deviceUtilization, decimals: 1))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.purple)
                                .monospacedDigit()
                        }
                        Spacer()
                    }

                    SparklineView(
                        series: [
                            SparklineSeries(values: appState.cpuHistory.elements, color: .indigo),
                            SparklineSeries(values: appState.gpuHistory.elements, color: .purple, fillOpacity: 0.12)
                        ],
                        maxValue: 100,
                        showGrid: true
                    )
                    .frame(height: 82)

                    HStack {
                        Text("Usuario \(Formatting.percent(appState.cpu.userUsage)) · Sistema \(Formatting.percent(appState.cpu.systemUsage))")
                        Spacer()
                        if appState.gpu.inUseMemoryBytes > 0 {
                            Text("VRAM \(Formatting.memoryBytes(appState.gpu.inUseMemoryBytes))")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }

                // Memoria RAM
                MetricCard(
                    title: "Memoria RAM",
                    systemImage: "memorychip",
                    accent: .teal,
                    trailingText: Formatting.percent(appState.memory.usagePercent, decimals: 1),
                    onTap: { onSelectTab(.memory) }
                ) {
                    HStack {
                        Text("\(Formatting.memoryBytes(appState.memory.usedBytes)) / \(Formatting.memoryBytes(appState.memory.totalBytes))")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Spacer()
                        PressureBadge(pressure: appState.memory.pressure)
                    }

                    MemorySegmentedBar(memory: appState.memory)
                        .frame(height: 10)

                    SparklineView(
                        series: [SparklineSeries(values: appState.memoryHistory.elements, color: .teal)],
                        maxValue: 100,
                        showGrid: true
                    )
                    .frame(height: 64)

                    HStack {
                        Text("Apps \(Formatting.memoryBytes(appState.memory.appBytes))")
                        Spacer()
                        Text("Wired \(Formatting.memoryBytes(appState.memory.wiredBytes))")
                        Spacer()
                        Text("Swap \(Formatting.memoryBytes(appState.memory.swapUsedBytes))")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }

                // Almacenamiento
                MetricCard(
                    title: "Almacenamiento",
                    systemImage: "internaldrive",
                    accent: .orange,
                    trailingText: "\(appState.storage.volumes.count) volumen(es)",
                    onTap: { onSelectTab(.storage) }
                ) {
                    if let root = appState.storage.rootVolume {
                        HStack {
                            Text("\(Formatting.diskBytes(root.availableBytes)) disponibles")
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                            Spacer()
                            Text(Formatting.percent(root.usagePercent, decimals: 0))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        ProgressView(value: root.usagePercent, total: 100)
                            .tint(root.usagePercent > 88 ? .red : .orange)
                    }

                    SparklineView(
                        series: [
                            SparklineSeries(values: appState.diskReadHistory.elements, color: .blue),
                            SparklineSeries(values: appState.diskWriteHistory.elements, color: .orange, fillOpacity: 0.14)
                        ],
                        minCeiling: 1024 * 1024,
                        showGrid: true
                    )
                    .frame(height: 64)

                    HStack {
                        Text("Lectura \(Formatting.speed(appState.storage.readBytesPerSec))")
                            .foregroundStyle(.blue)
                        Spacer()
                        Text("Escritura \(Formatting.speed(appState.storage.writeBytesPerSec))")
                            .foregroundStyle(.orange)
                    }
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                }
            }
        }
    }
}
