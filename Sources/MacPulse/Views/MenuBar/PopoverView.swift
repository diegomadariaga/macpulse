import SwiftUI
import MacPulseCore

enum DetailTab: String, CaseIterable, Identifiable {
    case overview = "Resumen"
    case network = "Red"
    case compute = "CPU y GPU"
    case memory = "Memoria"
    case storage = "Almacenamiento"
    case power = "Energía y Térmico"
    case tv = "TV"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .overview: return L10n.tr("tab.overview")
        case .network: return L10n.tr("tab.network")
        case .compute: return L10n.tr("tab.compute")
        case .memory: return L10n.tr("tab.memory")
        case .storage: return L10n.tr("tab.storage")
        case .power: return L10n.tr("tab.power")
        case .tv: return L10n.tr("tab.tv")
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .network: return "network"
        case .compute: return "cpu"
        case .memory: return "memorychip"
        case .storage: return "internaldrive"
        case .power: return "bolt.fill"
        case .tv: return "tv"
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
    let onToggleHUD: () -> Void
    let onQuit: () -> Void
    @Bindable var uiState = PopoverUIState()

    var body: some View {
        let _ = appState.localizationRevision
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
                    onToggleHUD()
                } label: {
                    Image(systemName: appState.isFloatingHUDVisible ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(appState.isFloatingHUDVisible ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(appState.isFloatingHUDVisible ? L10n.tr("popover.unpin_hud") : L10n.tr("popover.pin_hud"))
                .accessibilityLabel(appState.isFloatingHUDVisible ? L10n.tr("popover.unpin_hud") : L10n.tr("popover.pin_hud"))

                Button {
                    if reduceMotion {
                        uiState.showSettings.toggle()
                    } else {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            uiState.showSettings.toggle()
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(uiState.showSettings ? Color.accentColor : Color.secondary)
                        if appState.updater.availableRelease != nil {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 5, height: 5)
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("popover.configure"))
                .accessibilityLabel(L10n.tr("popover.configure"))

                Button {
                    onOpenDetail(.overview)
                } label: {
                    Label(L10n.tr("popover.detail"), systemImage: "macwindow")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 2)

            if uiState.showSettings {
                SettingsPopoverView(appState: appState, onToggleHUD: onToggleHUD)
                    .transition(.opacity)
            } else {
                PopoverUpdateBanner(updater: appState.updater)

                // Tarjetas aisladas para invalidación granular por métrica cuando el popover está abierto
                PopoverNetworkCard(appState: appState, onTap: { onOpenDetail(.network) })
                PopoverComputeCard(appState: appState, onTap: { onOpenDetail(.compute) })
                PopoverMemoryCard(appState: appState, onTap: { onOpenDetail(.memory) })
                PopoverStorageCard(appState: appState, onTap: { onOpenDetail(.storage) })
                PopoverPowerCard(appState: appState, onTap: { onOpenDetail(.power) })
                if appState.tvRemote.isEnabled {
                    PopoverTVCard(tvRemote: appState.tvRemote, onOpenTVDetail: { onOpenDetail(.tv) })
                }
            }

            // Pie
            HStack(spacing: 8) {
                if uiState.showSettings {
                    Button {
                        if reduceMotion {
                            uiState.showSettings = false
                        } else {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                uiState.showSettings = false
                            }
                        }
                    } label: {
                        Label(L10n.tr("popover.back_to_metrics"), systemImage: "chevron.left")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                } else {
                    Text(L10n.tr("popover.click_hint"))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                Button(L10n.tr("popover.quit")) {
                    onQuit()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PopoverUpdateBanner: View {
    let updater: UpdateController

    var body: some View {
        switch updater.status {
        case .available(let release):
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Nueva versión \(release.tagName)")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Instalada: v\(updater.currentVersionString)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if updater.onPromptUserForUpdate != nil {
                    Button("Ver") {
                        updater.onPromptUserForUpdate?(release)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button("Actualizar") {
                    updater.installUpdate(release)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
            )

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Descargando \(release.tagName)…")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress, total: 1.0)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

        case .verifying(let release):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Verificando integridad de \(release.tagName)…")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

        case .installing(let release):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Instalando \(release.tagName) y reiniciando…")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

        case .error(let message):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        updater.dismissError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
                HStack {
                    Spacer()
                    Button("Abrir en GitHub") {
                        let url = updater.availableRelease?.htmlURL ?? updater.releasesWebURL
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
            )

        case .idle, .checking, .upToDate:
            EmptyView()
        }
    }
}

private struct PopoverNetworkCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: L10n.tr("tab.network"),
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
                    Text(Formatting.speed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(minWidth: 110, alignment: .leading)

                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.green)
                    Text(Formatting.speed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit))
                        .font(.system(size: 15, weight: .semibold))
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
                minCeiling: 64 * 1024
            )
            .frame(height: 36)

            HStack(spacing: 8) {
                Group {
                    if let ip = appState.network.localIPAddress {
                        Text("IP: \(ip)")
                    } else {
                        Text("Sin IP local")
                    }
                }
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
            title: L10n.tr("tab.compute"),
            systemImage: "cpu.fill",
            accent: .indigo,
            trailingText: appState.cpu.performanceCoreCount > 0
                ? "\(appState.cpu.performanceCoreCount)P · \(appState.cpu.efficiencyCoreCount)E"
                : L10n.tr("popover.cores_count", appState.cpu.cores.count),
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
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    SparklineView(
                        series: [SparklineSeries(values: appState.cpuHistory, color: .indigo)],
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
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    SparklineView(
                        series: [SparklineSeries(values: appState.gpuHistory, color: .purple)],
                        maxValue: 100
                    )
                    .frame(height: 30)
                }
            }

            HStack(spacing: 8) {
                Text(
                    appState.gpu.inUseMemoryBytes > 0
                        ? "VRAM: \(Formatting.memoryBytes(appState.gpu.inUseMemoryBytes))"
                        : "VRAM: —"
                )
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text("Usuario \(Formatting.percent(appState.cpu.userUsage)) · Sis. \(Formatting.percent(appState.cpu.systemUsage))")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}

private struct PopoverMemoryCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: L10n.tr("popover.memory_ram"),
            systemImage: "memorychip.fill",
            accent: .teal,
            trailingText: "\(Formatting.memoryBytes(appState.memory.usedBytes)) / \(Formatting.memoryBytes(appState.memory.totalBytes))",
            onTap: onTap
        ) {
            MemorySegmentedBar(memory: appState.memory)
                .frame(height: 8)

            HStack(spacing: 8) {
                PressureBadge(pressure: appState.memory.pressure)
                Spacer(minLength: 4)
                Text(
                    appState.memory.swapUsedBytes > 0
                        ? "Swap: \(Formatting.memoryBytes(appState.memory.swapUsedBytes))"
                        : "Swap: 0 B"
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }
}

private struct PopoverStorageCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: L10n.tr("tab.storage"),
            systemImage: "internaldrive.fill",
            accent: .orange,
            trailingText: appState.storage.rootVolume.map {
                "\(Formatting.diskBytes($0.availableBytes)) \(L10n.tr("popover.available_short"))"
            },
            onTap: onTap
        ) {
            VStack(alignment: .leading, spacing: 5) {
                let usagePercent = appState.storage.rootVolume?.usagePercent ?? 0
                ProgressView(value: usagePercent, total: 100)
                    .tint(usagePercent > 88 ? .red : .orange)
                    .controlSize(.small)

                HStack(spacing: 8) {
                    if let root = appState.storage.rootVolume {
                        Text("\(root.name): \(Formatting.diskBytes(root.usedBytes)) / \(Formatting.diskBytes(root.totalBytes))")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("Cargando volúmenes...")
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(
                        "L \(Formatting.compactSpeed(appState.storage.readBytesPerSec)) · E \(Formatting.compactSpeed(appState.storage.writeBytesPerSec))"
                    )
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
    }
}

struct PopoverPowerCard: View {
    let appState: AppState
    let onTap: () -> Void

    var body: some View {
        let power = appState.powerThermal
        let watts = appState.effectiveSystemPowerWatts

        let trailing: String = {
            if power.hasBattery {
                return "\(Formatting.percent(power.chargePercent, decimals: 0)) · \(power.chargingState.localizedName)"
            }
            return power.chargingState.localizedName
        }()

        MetricCard(
            title: L10n.tr("tab.power"),
            systemImage: power.isCharging ? "bolt.fill" : "battery.75",
            accent: power.hasBattery && power.chargePercent <= 15 && !power.isCharging ? .red : .yellow,
            trailingText: trailing,
            onTap: onTap
        ) {
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.orange)
                    Text(watts.map { Formatting.watts($0) } ?? "—")
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if let socTemp = power.socTemperatureC {
                    HStack(spacing: 3) {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(Formatting.temperature(socTemp))
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                ThermalBadge(state: power.thermalState)
            }

            HStack(spacing: 8) {
                if power.hasBattery {
                    if let mins = power.timeRemainingMinutes {
                        Text(
                            power.isCharging
                                ? "Carga: \(Formatting.duration(minutes: mins))" : "Restante: \(Formatting.duration(minutes: mins))"
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    } else if let health = power.healthPercent {
                        Text("Salud \(Formatting.percent(health, decimals: 0))")
                            .lineLimit(1)
                    }
                } else {
                    Text("Alimentación AC")
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if appState.siliconEnergy.isAvailable && appState.siliconEnergy.isANEActive {
                    Text("ANE \(Formatting.watts(appState.siliconEnergy.anePowerWatts, decimals: 1))")
                        .foregroundStyle(.pink)
                        .lineLimit(1)
                } else if let maxFan = power.fans.map(\.currentRPM).max(), maxFan >= 1 {
                    Text("Vent. \(Formatting.rpm(maxFan))")
                        .lineLimit(1)
                } else if let cycles = power.cycleCount {
                    Text("\(cycles) ciclos")
                        .lineLimit(1)
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .monospacedDigit()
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

            let activeSegments = segments.filter { $0.0 > 0 }
            guard !activeSegments.isEmpty else { return }

            let gap: CGFloat = 1.0
            let totalGaps = CGFloat(max(0, activeSegments.count - 1)) * gap
            let usableWidth = max(0, size.width - totalGaps)
            guard usableWidth > 0 else { return }

            let fractionSum = activeSegments.reduce(0.0) { $0 + $1.0 }
            let normScale = fractionSum > 1.0 ? (1.0 / fractionSum) : 1.0
            var widths = activeSegments.map { max(2.0, usableWidth * CGFloat($0.0 * normScale)) }
            let totalWidth = widths.reduce(0, +)
            if totalWidth > usableWidth && totalWidth > 0 {
                let fitScale = usableWidth / totalWidth
                widths = widths.map { $0 * fitScale }
            }

            var x: CGFloat = 0
            for (idx, segment) in activeSegments.enumerated() {
                let w = widths[idx]
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                context.fill(Path(rect), with: .color(segment.1))
                x += w + gap
            }
        }
    }
}
