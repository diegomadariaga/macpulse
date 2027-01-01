import SwiftUI
import MacPulseCore

struct PowerThermalTabView: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Energía y Térmico")
                    .font(.title2.weight(.semibold))
                Text("Consumo en Watts, salud de batería, sensores térmicos, ventiladores y Apple Silicon")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            PowerConsumptionCard(appState: appState, historyWindow: historyWindow)

            if appState.powerThermal.hasBattery {
                BatteryHealthCard(power: appState.powerThermal)
            }

            ThermalAndFansCard(appState: appState, historyWindow: historyWindow)

            SiliconEnginesCard(
                siliconEnergy: appState.siliconEnergy,
                aneValues: appState.anePowerValues(for: historyWindow),
                historyWindow: historyWindow
            )
        }
    }
}

private struct PowerConsumptionCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        let power = appState.powerThermal
        let energy = appState.siliconEnergy
        let liveWatts = appState.effectiveSystemPowerWatts

        MetricCard(
            title: "Consumo energético",
            systemImage: "bolt.fill",
            accent: .yellow,
            trailingText: liveWatts.map { Formatting.watts($0) } ?? "—"
        ) {
            HStack(spacing: 24) {
                PowerStatColumn(
                    label: "Sistema",
                    value: liveWatts.map { Formatting.watts($0) } ?? "—",
                    color: .orange
                )

                if power.hasBattery, let batWatts = power.batteryPowerWatts {
                    PowerStatColumn(
                        label: batWatts >= 0 ? "Carga batería" : "Descarga batería",
                        value: Formatting.signedWatts(batWatts),
                        color: batWatts >= 0 ? .green : .primary
                    )
                }

                if power.externalConnected {
                    let adapterLabel: String = {
                        if let rated = power.adapterWatts {
                            return "\(rated) W"
                        }
                        if let inW = power.adapterPowerInWatts, inW > 0 {
                            return Formatting.watts(inW)
                        }
                        return "Conectado"
                    }()
                    PowerStatColumn(
                        label: power.adapterName ?? "Adaptador",
                        value: adapterLabel,
                        color: .green
                    )
                }

                Spacer(minLength: 0)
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
            .frame(height: 95)

            if energy.isAvailable {
                Divider().padding(.vertical, 2)
                HStack(spacing: 14) {
                    SubsystemPowerPill(label: "CPU", watts: energy.cpuPowerWatts, color: .indigo)
                    SubsystemPowerPill(label: "GPU", watts: energy.gpuPowerWatts, color: .purple)
                    SubsystemPowerPill(label: "ANE", watts: energy.anePowerWatts, color: .pink)
                    SubsystemPowerPill(label: "Media", watts: energy.mediaEnginePowerWatts, color: .cyan)
                    SubsystemPowerPill(label: "DRAM", watts: energy.dramPowerWatts, color: .teal)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct BatteryHealthCard: View {
    let power: PowerThermalMetrics

    private var batteryTint: Color {
        if power.isCharging { return .green }
        if power.chargePercent <= 15 { return .red }
        if power.chargePercent <= 30 { return .orange }
        return .green
    }

    private var timeRemainingText: String? {
        guard let mins = power.timeRemainingMinutes else { return nil }
        let formatted = Formatting.duration(minutes: mins)
        return power.isCharging ? "Hasta carga completa: \(formatted)" : "Restante: \(formatted)"
    }

    var body: some View {
        MetricCard(
            title: "Batería",
            systemImage: power.isCharging ? "battery.100.bolt" : "battery.75",
            accent: batteryTint,
            trailingText: power.chargingState.rawValue
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Formatting.percent(power.chargePercent, decimals: 0))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                if let timeText = timeRemainingText {
                    Text(timeText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            ProgressView(value: power.chargePercent, total: 100)
                .tint(batteryTint)

            Divider().padding(.vertical, 2)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                alignment: .leading,
                spacing: 10
            ) {
                PowerStatColumn(
                    label: "Salud",
                    value: power.healthPercent.map { Formatting.percent($0, decimals: 1) } ?? "—",
                    color: (power.healthPercent ?? 100) < 80 ? .orange : .primary
                )

                let capText: String = {
                    if let nom = power.nominalCapacitymAh, let des = power.designCapacitymAh {
                        return "\(nom) / \(des) mAh"
                    }
                    return "—"
                }()
                PowerStatColumn(label: "Capacidad", value: capText, color: .primary)

                let cyclesText: String = {
                    if let cycles = power.cycleCount {
                        if let maxCycles = power.designCycleCount, maxCycles > 0 {
                            return "\(cycles) / \(maxCycles)"
                        }
                        return "\(cycles)"
                    }
                    return "—"
                }()
                PowerStatColumn(label: "Ciclos de carga", value: cyclesText, color: .primary)

                let electricalText: String = {
                    if let v = power.voltageVolts, let a = power.amperageAmps {
                        return String(format: "%.2f V · %.2f A", v, a)
                    }
                    if let v = power.voltageVolts {
                        return String(format: "%.2f V", v)
                    }
                    return "—"
                }()
                PowerStatColumn(label: "Voltaje / Corriente", value: electricalText, color: .secondary)

                PowerStatColumn(
                    label: "Temp. batería",
                    value: power.batteryTemperatureC.map { Formatting.temperature($0) } ?? "—",
                    color: .secondary
                )

                PowerStatColumn(
                    label: "Fuente",
                    value: power.externalConnected ? (power.adapterName ?? "Adaptador AC") : "Batería interna",
                    color: .secondary
                )
            }
        }
    }
}

private struct ThermalAndFansCard: View {
    let appState: AppState
    let historyWindow: HistoryWindow

    var body: some View {
        let power = appState.powerThermal

        MetricCard(
            title: "Estado térmico y ventiladores",
            systemImage: "thermometer.medium",
            accent: thermalAccent(power.thermalState),
            trailingText: power.socTemperatureC.map { Formatting.temperature($0) }
        ) {
            HStack(spacing: 16) {
                ThermalBadge(state: power.thermalState)
                if let avg = power.socTemperatureC {
                    Text("SoC media \(Formatting.temperature(avg))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let peak = power.socMaxTemperatureC {
                    Text("Pico \(Formatting.temperature(peak))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }

            let socValues = appState.socTempValues(for: historyWindow)
            if !socValues.isEmpty {
                SparklineView(
                    series: [SparklineSeries(values: socValues, color: thermalAccent(power.thermalState), label: "SoC")],
                    maxValue: 105,
                    showGrid: true,
                    interactive: true,
                    sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                    valueFormatter: { Formatting.temperature($0) },
                    showPeakLabel: true
                )
                .frame(height: 80)
            }

            if !power.sensors.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 115, maximum: 170), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(power.sensors) { sensor in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(sensor.name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(Formatting.temperature(sensor.celsius))
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            Divider().padding(.vertical, 2)

            if power.fans.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "wind")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Sin ventiladores detectados (refrigeración pasiva o SMC no expuesto)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(power.fans) { fan in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label(fan.name, systemImage: "fanblades")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text(
                                    fan.currentRPM < 1
                                        ? "0 RPM (Silencio)"
                                        : "\(Formatting.rpm(fan.currentRPM)) · \(Formatting.percent(fan.usagePercent))"
                                )
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(fan.currentRPM < 1 ? .secondary : .primary)
                            }
                            MiniBarView(
                                fraction: fan.usagePercent / 100.0,
                                color: fan.usagePercent > 75 ? .orange : .cyan
                            )
                            .frame(height: 6)
                            if fan.maxRPM > 0 {
                                Text("Rango: \(Formatting.rpm(fan.minRPM)) – \(Formatting.rpm(fan.maxRPM))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func thermalAccent(_ state: ThermalPressureLevel) -> Color {
        switch state {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }
}

struct SiliconEnginesCard: View {
    let siliconEnergy: SiliconEnergyMetrics
    let aneValues: [Double]
    let historyWindow: HistoryWindow

    var body: some View {
        MetricCard(
            title: "Apple Neural Engine (ANE) y Media Engines",
            systemImage: "brain.head.profile",
            accent: .pink,
            trailingText: siliconEnergy.isAvailable
                ? (siliconEnergy.isANEActive
                    ? "ANE activo · \(Formatting.watts(siliconEnergy.anePowerWatts, decimals: 2))" : "ANE en reposo")
                : "No disponible"
        ) {
            if !siliconEnergy.isAvailable {
                Text("Los contadores de energía de Apple Silicon (IOReport) no están disponibles en este equipo o versión de macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 22) {
                    PowerStatColumn(
                        label: "Neural Engine (ANE)",
                        value: Formatting.watts(siliconEnergy.anePowerWatts, decimals: 2),
                        color: .pink
                    )
                    PowerStatColumn(
                        label: "Carga ANE est.",
                        value: Formatting.percent(siliconEnergy.aneActivityPercent, decimals: 0),
                        color: siliconEnergy.isANEActive ? .pink : .secondary
                    )
                    PowerStatColumn(
                        label: "Media Engines",
                        value: Formatting.watts(siliconEnergy.mediaEnginePowerWatts, decimals: 2),
                        color: .cyan
                    )
                    PowerStatColumn(
                        label: "SoC total",
                        value: Formatting.watts(siliconEnergy.totalPackagePowerWatts, decimals: 1),
                        color: .primary
                    )
                    Spacer(minLength: 0)
                }

                SparklineView(
                    series: [SparklineSeries(values: aneValues, color: .pink, label: "ANE")],
                    minCeiling: 2.0,
                    showGrid: true,
                    interactive: true,
                    sampleIntervalSeconds: historyWindow.sampleIntervalSeconds,
                    valueFormatter: { Formatting.watts($0, decimals: 2) },
                    showPeakLabel: true
                )
                .frame(height: 80)

                HStack(spacing: 14) {
                    Text("AVE (Vídeo): \(Formatting.watts(siliconEnergy.avePowerWatts, decimals: 2))")
                    Text("ISP (Imagen): \(Formatting.watts(siliconEnergy.ispPowerWatts, decimals: 2))")
                    Text("DRAM: \(Formatting.watts(siliconEnergy.dramPowerWatts, decimals: 2))")
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
    }
}

private struct PowerStatColumn: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.headline.weight(.semibold))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }
}

private struct SubsystemPowerPill: View {
    let label: String
    let watts: Double
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(Formatting.watts(watts, decimals: 2))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.10), in: Capsule())
    }
}
