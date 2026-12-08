import SwiftUI
import MacPulseCore

enum DetailTab: String, CaseIterable, Identifiable {
    case overview = "Resumen"
    case network = "Red"
    case compute = "CPU y GPU"
    case memory = "Memoria"
    case storage = "Almacenamiento"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .network: return "network"
        case .compute: return "cpu"
        case .memory: return "memorychip"
        case .storage: return "internaldrive"
        }
    }
}

@MainActor
@Observable
final class PopoverUIState {
    var showSettings = false
}

struct PopoverView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var appState: AppState
    let onOpenDetail: (DetailTab) -> Void
    let onQuit: () -> Void
    @Bindable var uiState = PopoverUIState()

    var body: some View {
        VStack(spacing: 10) {
            // Cabecera
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("MacPulse")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()

                Button {
                    if reduceMotion {
                        uiState.showSettings.toggle()
                    } else {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            uiState.showSettings.toggle()
                        }
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(uiState.showSettings ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help("Configurar barra de menú")
                .accessibilityLabel("Configurar barra de menú")

                Button {
                    onOpenDetail(.overview)
                } label: {
                    Label("Detalle", systemImage: "macwindow")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 2)

            if uiState.showSettings {
                SettingsPopoverView(appState: appState)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Tarjetas aisladas para invalidación granular por métrica cuando el popover está abierto
            PopoverNetworkCard(appState: appState, onTap: { onOpenDetail(.network) })
            PopoverComputeCard(appState: appState, onTap: { onOpenDetail(.compute) })
            PopoverMemoryCard(appState: appState, onTap: { onOpenDetail(.memory) })
            PopoverStorageCard(appState: appState, onTap: { onOpenDetail(.storage) })

            // Pie
            HStack {
                Text("Haz clic en cualquier tarjeta para ver el detalle")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Salir") {
                    onQuit()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PopoverNetworkCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Red",
            systemImage: "arrow.up.arrow.down.circle.fill",
            accent: .blue,
            trailingText: appState.network.primaryInterfaceDisplayName,
            onTap: onTap
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.blue)
                    Text(Formatting.speed(appState.network.downloadBytesPerSec))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                }
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.green)
                    Text(Formatting.speed(appState.network.uploadBytesPerSec))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                }
                Spacer()
            }

            SparklineView(
                series: [
                    SparklineSeries(values: appState.networkDownloadHistory.elements, color: .blue),
                    SparklineSeries(values: appState.networkUploadHistory.elements, color: .green, fillOpacity: 0.12)
                ],
                minCeiling: 64 * 1024
            )
            .frame(height: 36)

            HStack {
                if let ip = appState.network.localIPAddress {
                    Text("IP: \(ip)")
                } else {
                    Text("Sin IP local")
                }
                Spacer()
                Text("Sesión ↓\(Formatting.bytes(appState.network.sessionDownloadBytes)) · ↑\(Formatting.bytes(appState.network.sessionUploadBytes))")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}

private struct PopoverComputeCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "CPU y GPU",
            systemImage: "cpu.fill",
            accent: .indigo,
            trailingText: appState.cpu.performanceCoreCount > 0
                ? "\(appState.cpu.performanceCoreCount)P · \(appState.cpu.efficiencyCoreCount)E"
                : "\(appState.cpu.cores.count) núcleos",
            onTap: onTap
        ) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("CPU")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Formatting.percent(appState.cpu.totalUsage, decimals: 1))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                    }
                    SparklineView(
                        series: [SparklineSeries(values: appState.cpuHistory.elements, color: .indigo)],
                        maxValue: 100
                    )
                    .frame(height: 30)
                }

                Divider().frame(height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("GPU")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Formatting.percent(appState.gpu.deviceUtilization, decimals: 1))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                    }
                    SparklineView(
                        series: [SparklineSeries(values: appState.gpuHistory.elements, color: .purple)],
                        maxValue: 100
                    )
                    .frame(height: 30)
                }
            }

            if appState.gpu.inUseMemoryBytes > 0 {
                HStack {
                    Text("VRAM en uso: \(Formatting.memoryBytes(appState.gpu.inUseMemoryBytes))")
                    Spacer()
                    Text("Usuario \(Formatting.percent(appState.cpu.userUsage)) · Sis. \(Formatting.percent(appState.cpu.systemUsage))")
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
    }
}

private struct PopoverMemoryCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Memoria RAM",
            systemImage: "memorychip.fill",
            accent: .teal,
            trailingText: "\(Formatting.memoryBytes(appState.memory.usedBytes)) / \(Formatting.memoryBytes(appState.memory.totalBytes))",
            onTap: onTap
        ) {
            MemorySegmentedBar(memory: appState.memory)
                .frame(height: 8)

            HStack {
                PressureBadge(pressure: appState.memory.pressure)
                Spacer()
                if appState.memory.swapUsedBytes > 0 {
                    Text("Swap: \(Formatting.memoryBytes(appState.memory.swapUsedBytes))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("Swap: 0 B")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct PopoverStorageCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: "Almacenamiento",
            systemImage: "internaldrive.fill",
            accent: .orange,
            trailingText: appState.storage.rootVolume.map {
                "\(Formatting.diskBytes($0.availableBytes)) disp."
            },
            onTap: onTap
        ) {
            if let root = appState.storage.rootVolume {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: root.usagePercent, total: 100)
                        .tint(root.usagePercent > 88 ? .red : .orange)
                        .controlSize(.small)

                    HStack {
                        Text("\(root.name): \(Formatting.diskBytes(root.usedBytes)) / \(Formatting.diskBytes(root.totalBytes))")
                        Spacer()
                        Text("L \(Formatting.compactSpeed(appState.storage.readBytesPerSec)) · E \(Formatting.compactSpeed(appState.storage.writeBytesPerSec))")
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
            } else {
                Text("Cargando volúmenes...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct MemorySegmentedBar: View {
    let memory: MemoryMetrics

    var body: some View {
        Canvas { context, size in
            let radius = size.height / 2
            let capsule = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius)
            context.fill(capsule, with: .color(Color.primary.opacity(0.08)))
            context.clip(to: capsule)

            let total = max(1.0, Double(memory.totalBytes))
            let segments: [(Double, Color)] = [
                (Double(memory.appBytes) / total, .teal),
                (Double(memory.wiredBytes) / total, .orange),
                (Double(memory.compressedBytes) / total, .purple)
            ]

            var x: CGFloat = 0
            for (frac, color) in segments where frac > 0 {
                let w = max(2, size.width * CGFloat(frac))
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                context.fill(Path(rect), with: .color(color))
                x += w + 1
            }
        }
    }
}
