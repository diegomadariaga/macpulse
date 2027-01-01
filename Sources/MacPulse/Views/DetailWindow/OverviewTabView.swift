import SwiftUI
import MacPulseCore

struct OverviewTabView: View {
    let appState: AppState
    let historyWindow: HistoryWindow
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
                OverviewNetworkCard(appState: appState, historyWindow: historyWindow, onTap: { onSelectTab(.network) })
                OverviewComputeCard(appState: appState, historyWindow: historyWindow, onTap: { onSelectTab(.compute) })
                OverviewMemoryCard(appState: appState, historyWindow: historyWindow, onTap: { onSelectTab(.memory) })
                OverviewStorageCard(appState: appState, historyWindow: historyWindow, onTap: { onSelectTab(.storage) })
                OverviewPowerCard(appState: appState, historyWindow: historyWindow, onTap: { onSelectTab(.power) })
                if appState.tvRemote.isEnabled {
                    OverviewTVCard(tvRemote: appState.tvRemote, onTap: { onSelectTab(.tv) })
                }
            }
        }
    }
}

private struct OverviewNetworkCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Red",
            systemImage: "network",
            accent: .blue,
            trailingText: appState.network.primaryInterfaceDisplayName,
            onTap: onTap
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
                    SparklineSeries(values: appState.networkDownloadValues(for: historyWindow), color: .blue, label: "Bajada"),
                    SparklineSeries(
                        values: appState.networkUploadValues(for: historyWindow),
                        color: .green,
                        fillOpacity: 0.12,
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
    }
}

private struct OverviewComputeCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "CPU y GPU",
            systemImage: "cpu",
            accent: .indigo,
            trailingText: appState.gpu.modelName,
            onTap: onTap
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
                    SparklineSeries(values: appState.cpuValues(for: historyWindow), color: .indigo, label: "CPU"),
                    SparklineSeries(values: appState.gpuValues(for: historyWindow), color: .purple, fillOpacity: 0.12, label: "GPU")
                ],
                maxValue: 100,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.percent($0, decimals: 1) },
                showPeakLabel: true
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
    }
}

private struct OverviewMemoryCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Memoria RAM",
            systemImage: "memorychip",
            accent: .teal,
            trailingText: Formatting.percent(appState.memory.usagePercent, decimals: 1),
            onTap: onTap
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
                series: [SparklineSeries(values: appState.memoryValues(for: historyWindow), color: .teal, label: "RAM")],
                maxValue: 100,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.percent($0, decimals: 1) },
                showPeakLabel: true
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
    }
}

private struct OverviewStorageCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Almacenamiento",
            systemImage: "internaldrive",
            accent: .orange,
            trailingText: "\(appState.storage.volumes.count) volumen(es)",
            onTap: onTap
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

private struct OverviewPowerCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow
    let onTap: () -> Void

    var body: some View {
        let power = appState.powerThermal
        let watts = appState.effectiveSystemPowerWatts

        MetricCard(
            title: "Energía y Térmico",
            systemImage: "bolt.fill",
            accent: .yellow,
            trailingText: power.hasBattery
                ? "\(Formatting.percent(power.chargePercent, decimals: 0)) · \(power.chargingState.rawValue)"
                : power.chargingState.rawValue,
            onTap: onTap
        ) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Consumo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(watts.map { Formatting.watts($0) } ?? "—")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.orange)
                        .monospacedDigit()
                }
                if let socTemp = power.socTemperatureC {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SoC")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(Formatting.temperature(socTemp))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 4)
                ThermalBadge(state: power.thermalState)
            }

            SparklineView(
                series: [SparklineSeries(values: appState.powerWattsValues(for: historyWindow), color: .orange, label: "Consumo")],
                minCeiling: 15,
                showGrid: true,
                interactive: true,
                sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                valueFormatter: { Formatting.watts($0) },
                showPeakLabel: true
            )
            .frame(height: 64)

            HStack(spacing: 8) {
                if let health = power.healthPercent {
                    Text("Salud \(Formatting.percent(health, decimals: 0))")
                        .lineLimit(1)
                } else {
                    Text("Fuente AC")
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if appState.siliconEnergy.isAvailable {
                    Text("ANE \(Formatting.watts(appState.siliconEnergy.anePowerWatts, decimals: 2))")
                        .foregroundStyle(appState.siliconEnergy.isANEActive ? .pink : .secondary)
                        .lineLimit(1)
                }
                if let maxFan = power.fans.map(\.currentRPM).max() {
                    Text(maxFan < 1 ? "Vent. 0 RPM" : "Vent. \(Formatting.rpm(maxFan))")
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}
