import SwiftUI
import MacPulseCore

struct NetworkTabView: View {
    @Bindable var appState: AppState
    let historyWindow: HistoryWindow

    @State private var revealPublicIP: Bool = false
    @State private var copiedBadgeText: String?
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var customDNSInput: String = ""
    @State private var confirmResetUsageHistory: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Red")
                        .font(.title2.weight(.semibold))
                    Text("Ancho de banda en tiempo real, calidad Wi-Fi, latencia e historial de uso")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let copiedBadgeText {
                    Label(copiedBadgeText, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
                Button("Reiniciar sesión") {
                    appState.resetNetworkSession()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Tráfico global en vivo
            MetricCard(
                title: "Tráfico global (\(historyWindow.displayTitle))",
                systemImage: "waveform.path.ecg",
                accent: .blue,
                trailingText: appState.network.primaryInterfaceDisplayName
            ) {
                HStack(spacing: 24) {
                    statBlock(
                        label: "Bajada",
                        value: Formatting.speed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit),
                        color: .blue
                    )
                    statBlock(
                        label: "Subida",
                        value: Formatting.speed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit),
                        color: .green
                    )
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

            // Calidad Wi-Fi (CoreWLAN)
            if let wifi = appState.networkDiagnostics.wifi {
                wifiQualityCard(wifi)
            }

            // Latencia y conectividad (solo activa con esta pestaña abierta)
            latencyCard

            // Direcciones IP (Local + Pública 100% opt-in)
            ipAddressesCard

            // Acumulado histórico persistente (Hoy y Este mes)
            usageHistoryCard

            // Interfaces activas
            activeInterfacesCard
        }
        .onAppear {
            customDNSInput = appState.latencyDNSTarget
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
        .alert("¿Reiniciar historial de tráfico?", isPresented: $confirmResetUsageHistory) {
            Button("Cancelar", role: .cancel) {}
            Button("Reiniciar", role: .destructive) {
                appState.resetNetworkUsageHistory()
            }
        } message: {
            Text("Se borrarán los acumulados diarios y mensuales guardados localmente por interfaz.")
        }
    }

    // MARK: - Tarjeta Calidad Wi-Fi

    private func wifiQualityCard(_ wifi: WiFiDetails) -> some View {
        let signalColor: Color = {
            if wifi.rssiDbm >= -55 { return .green }
            if wifi.rssiDbm >= -67 { return .blue }
            if wifi.rssiDbm >= -75 { return .orange }
            return .red
        }()

        let channelDetail: String = {
            var parts: [String] = [wifi.band]
            if let ch = wifi.channelNumber {
                parts.append("Canal \(ch)")
            }
            if let w = wifi.channelWidthMHz {
                parts.append("\(w) MHz")
            }
            return parts.joined(separator: " · ")
        }()

        return MetricCard(
            title: "Calidad Wi-Fi (\(wifi.interfaceName))",
            systemImage: "wifi",
            accent: signalColor,
            trailingText: wifi.signalQualityLabel
        ) {
            HStack(spacing: 22) {
                compactStat(label: "Estándar", value: wifi.phyMode, color: .primary)
                compactStat(label: "Banda / Canal", value: channelDetail, color: .primary)
                Spacer()
            }

            Divider()

            HStack(spacing: 24) {
                compactStat(label: "Señal (RSSI)", value: "\(wifi.rssiDbm) dBm", color: signalColor)
                compactStat(label: "Ruido", value: "\(wifi.noiseDbm) dBm", color: .secondary)
                compactStat(label: "SNR", value: "\(wifi.snrDb) dB", color: .primary)
                compactStat(
                    label: "Enlace Tx",
                    value: wifi.transmitRateMbps > 0 ? String(format: "%.0f Mbps", wifi.transmitRateMbps) : "—",
                    color: .blue
                )
                Spacer()
            }
        }
    }

    // MARK: - Tarjeta Latencia y Conectividad

    private var latencyCard: some View {
        let diag = appState.networkDiagnostics
        let gwSamples = diag.gatewayLatency?.samples ?? []
        let dnsSamples = diag.dnsLatency?.samples ?? []

        var series: [SparklineSeries] = []
        if !gwSamples.isEmpty {
            series.append(SparklineSeries(values: gwSamples, color: .teal, fillOpacity: 0.14, label: "Gateway"))
        }
        if !dnsSamples.isEmpty {
            series.append(SparklineSeries(values: dnsSamples, color: .orange, fillOpacity: 0.14, label: "DNS \(diag.dnsTarget)"))
        }

        return MetricCard(
            title: "Latencia y conectividad",
            systemImage: "bolt.horizontal.circle",
            accent: .teal,
            trailingText: "Solo activo en esta pestaña"
        ) {
            HStack(spacing: 10) {
                Text("DNS objetivo:")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                ForEach(NetworkDiagnosticsMonitor.presetDNSTargets, id: \.self) { preset in
                    Button(preset) {
                        customDNSInput = preset
                        appState.latencyDNSTarget = preset
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(appState.latencyDNSTarget == preset ? .teal : .secondary)
                }

                TextField("IP o host", text: $customDNSInput)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 115)
                    .onSubmit {
                        appState.latencyDNSTarget = customDNSInput
                    }

                if customDNSInput.trimmingCharacters(in: .whitespacesAndNewlines) != appState.latencyDNSTarget {
                    Button("Aplicar") {
                        appState.latencyDNSTarget = customDNSInput
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                Spacer()
            }

            HStack(spacing: 24) {
                latencySummaryBlock(
                    title: diag.gatewayIP.map { "Gateway (\($0))" } ?? "Gateway local",
                    stats: diag.gatewayLatency,
                    color: .teal
                )
                Divider().frame(height: 36)
                latencySummaryBlock(
                    title: "DNS (\(diag.dnsTarget))",
                    stats: diag.dnsLatency,
                    color: .orange
                )
                Spacer()
            }
            .padding(.top, 2)

            if !series.isEmpty {
                SparklineView(
                    series: series,
                    minCeiling: 20,
                    showGrid: true,
                    interactive: true,
                    sampleIntervalSeconds: 2,
                    valueFormatter: { String(format: "%.1f ms", $0) },
                    showPeakLabel: true
                )
                .frame(height: 95)
                .padding(.top, 4)
            } else {
                Text("Midiendo latencia al gateway y DNS…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
    }

    private func latencySummaryBlock(title: String, stats: LatencyStats?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let latest = stats?.latestMs {
                Text(String(format: "%.1f ms", latest))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
            } else if stats != nil {
                Text("Sin respuesta")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Text("—")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if let avg = stats?.averageMs, let jitter = stats?.jitterMs {
                Text(String(format: "Media %.1f ms · Jitter %.1f ms", avg, jitter))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    // MARK: - Tarjeta Direcciones IP (Local + Pública Opt-in)

    private var ipAddressesCard: some View {
        MetricCard(
            title: "Direcciones IP",
            systemImage: "network",
            accent: .indigo,
            trailingText: "IP pública 100% bajo demanda"
        ) {
            HStack(spacing: 16) {
                // IP Local
                VStack(alignment: .leading, spacing: 3) {
                    Text("IP local (\(appState.network.primaryInterfaceName))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(appState.network.localIPAddress ?? "Sin IP asignada")
                            .font(.system(size: 13.5, weight: .semibold))
                            .monospacedDigit()
                        if let localIP = appState.network.localIPAddress {
                            Button {
                                copyValue(localIP, label: "IP local copiada")
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Copiar IP local")
                        }
                    }
                }

                Divider().frame(height: 32)

                // IP Pública (opt-in)
                VStack(alignment: .leading, spacing: 3) {
                    Text("IP pública")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    switch appState.publicIPState {
                    case .idle:
                        Button {
                            revealPublicIP = false
                            appState.fetchPublicIP()
                        } label: {
                            Label("Consultar IP pública", systemImage: "globe")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    case .loading:
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Consultando…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                    case .loaded(let ip):
                        HStack(spacing: 8) {
                            Text(revealPublicIP ? ip : "•••.•••.•••.•••")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()

                            Button {
                                revealPublicIP.toggle()
                            } label: {
                                Image(systemName: revealPublicIP ? "eye.slash" : "eye")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help(revealPublicIP ? "Ocultar IP pública" : "Mostrar IP pública")

                            Button {
                                copyValue(ip, label: "IP pública copiada")
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Copiar IP pública")

                            Button {
                                appState.fetchPublicIP()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help("Volver a consultar")

                            Button {
                                revealPublicIP = false
                                appState.clearPublicIP()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Limpiar")
                        }

                    case .failed(let message):
                        HStack(spacing: 8) {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Button("Reintentar") {
                                appState.fetchPublicIP()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                Spacer()
            }
        }
    }

    // MARK: - Tarjeta Acumulado Histórico

    private var usageHistoryCard: some View {
        let usage = appState.networkUsageSummary
        return MetricCard(
            title: "Acumulado histórico (local)",
            systemImage: "calendar.badge.clock",
            accent: .blue,
            trailingText: usage.monthKey.isEmpty ? nil : usage.monthKey
        ) {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hoy (\(usage.todayKey))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Text("↓ \(Formatting.bytes(usage.todayDownloadBytes))")
                            .foregroundStyle(.blue)
                        Text("↑ \(Formatting.bytes(usage.todayUploadBytes))")
                            .foregroundStyle(.green)
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                }

                Divider().frame(height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Este mes (\(usage.monthKey))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Text("↓ \(Formatting.bytes(usage.monthDownloadBytes))")
                            .foregroundStyle(.blue)
                        Text("↑ \(Formatting.bytes(usage.monthUploadBytes))")
                            .foregroundStyle(.green)
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                }

                Spacer()

                Button("Reiniciar historial") {
                    confirmResetUsageHistory = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !usage.monthByInterface.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(usage.monthByInterface.prefix(6)) { item in
                        let todayItem = usage.todayByInterface.first(where: { $0.interfaceName == item.interfaceName })
                        HStack {
                            Text(item.interfaceName)
                                .font(.system(size: 12, weight: .medium))
                                .frame(width: 90, alignment: .leading)
                            Text(
                                "Hoy: ↓\(Formatting.bytes(todayItem?.downloadBytes ?? 0)) · ↑\(Formatting.bytes(todayItem?.uploadBytes ?? 0))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            Spacer()
                            Text("Mes: ↓\(Formatting.bytes(item.downloadBytes)) · ↑\(Formatting.bytes(item.uploadBytes))")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tarjeta Interfaces Activas

    private var activeInterfacesCard: some View {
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
                                HStack(spacing: 6) {
                                    Text(iface.ipAddress ?? "Sin IP asignada")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if let ip = iface.ipAddress {
                                        Button {
                                            copyValue(ip, label: "IP copiada")
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Copiar \(ip)")
                                    }
                                }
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

    // MARK: - Helpers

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

    private func compactStat(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }

    private func copyValue(_ value: String, label: String) {
        appState.copyToClipboard(value)
        copyFeedbackTask?.cancel()
        copiedBadgeText = label
        copyFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copiedBadgeText = nil
        }
    }
}
