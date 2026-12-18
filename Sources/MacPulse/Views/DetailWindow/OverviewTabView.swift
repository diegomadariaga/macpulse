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
                            Text(Formatting.speed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.blue)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(minWidth: 115, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Subida")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(Formatting.speed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.green)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 0)
                    }

                    SparklineView(
                        series: [
                            SparklineSeries(values: appState.networkDownloadHistory, color: .blue),
                            SparklineSeries(values: appState.networkUploadHistory, color: .green, fillOpacity: 0.12)
                        ],
                        minCeiling: 64 * 1024,
                        showGrid: true
                    )
                    .frame(height: 82)

                    HStack(spacing: 8) {
                        Text(appState.network.localIPAddress.map { "IP: \($0)" } ?? "Sin IP")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text(
                            "Sesión ↓\(Formatting.bytes(appState.network.sessionDownloadBytes)) · ↑\(Formatting.bytes(appState.network.sessionUploadBytes))"
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .layoutPriority(1)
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
                            SparklineSeries(values: appState.cpuHistory, color: .indigo),
                            SparklineSeries(values: appState.gpuHistory, color: .purple, fillOpacity: 0.12)
                        ],
                        maxValue: 100,
                        showGrid: true
                    )
                    .frame(height: 82)

                    HStack(spacing: 8) {
                        Text(
                            "Usuario \(Formatting.percent(appState.cpu.userUsage)) · Sistema \(Formatting.percent(appState.cpu.systemUsage))"
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text(
                            appState.gpu.inUseMemoryBytes > 0
                                ? "VRAM \(Formatting.memoryBytes(appState.gpu.inUseMemoryBytes))"
                                : "VRAM —"
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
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
                    HStack(spacing: 8) {
                        Text("\(Formatting.memoryBytes(appState.memory.usedBytes)) / \(Formatting.memoryBytes(appState.memory.totalBytes))")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        PressureBadge(pressure: appState.memory.pressure)
                    }

                    MemorySegmentedBar(memory: appState.memory)
                        .frame(height: 10)

                    SparklineView(
                        series: [SparklineSeries(values: appState.memoryHistory, color: .teal)],
                        maxValue: 100,
                        showGrid: true
                    )
                    .frame(height: 64)

                    HStack(spacing: 8) {
                        Text("Apps \(Formatting.memoryBytes(appState.memory.appBytes))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text("Wired \(Formatting.memoryBytes(appState.memory.wiredBytes))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text("Swap \(Formatting.memoryBytes(appState.memory.swapUsedBytes))")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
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
                    HStack(spacing: 8) {
                        Text(appState.storage.rootVolume.map { "\(Formatting.diskBytes($0.availableBytes)) disponibles" } ?? "Cargando...")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text(appState.storage.rootVolume.map { Formatting.percent($0.usagePercent, decimals: 0) } ?? "—")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }

                    let rootUsage = appState.storage.rootVolume?.usagePercent ?? 0
                    ProgressView(value: rootUsage, total: 100)
                        .tint(rootUsage > 88 ? .red : .orange)

                    SparklineView(
                        series: [
                            SparklineSeries(values: appState.diskReadHistory, color: .blue),
                            SparklineSeries(values: appState.diskWriteHistory, color: .orange, fillOpacity: 0.14)
                        ],
                        minCeiling: 1024 * 1024,
                        showGrid: true
                    )
                    .frame(height: 64)

                    HStack(spacing: 8) {
                        Text("Lectura \(Formatting.speed(appState.storage.readBytesPerSec))")
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text("Escritura \(Formatting.speed(appState.storage.writeBytesPerSec))")
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                }
            }
        }
    }
}
