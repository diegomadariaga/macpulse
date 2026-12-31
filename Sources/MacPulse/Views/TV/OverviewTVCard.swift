import SwiftUI
import MacPulseCore

struct OverviewTVCard: View {
    @Bindable var tvRemote: TVRemoteController
    let onTap: () -> Void

    var body: some View {
        MetricCard(
            title: tvRemote.selectedDevice?.name ?? "Televisor",
            systemImage: "tv",
            accent: .cyan,
            trailingText: tvRemote.connectionState.statusLabel,
            headerOnlyTap: true,
            onTap: onTap
        ) {
            if tvRemote.devices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sin televisor vinculado")
                        .font(.title3.weight(.semibold))
                    Text("Agrega tu TCL C7L u otro Android TV / Google TV usando un código PIN en pantalla.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Vincular televisor") {
                        onTap()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    TVStatusDot(state: tvRemote.connectionState)
                    Text(
                        tvRemote.liveStatus.currentAppDisplayName
                            ?? tvRemote.selectedDevice?.model
                            ?? tvRemote.connectionState.statusLabel
                    )
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .help(tvRemote.deviceInfoTooltip)
                    Spacer()
                    if let volumeText = tvRemote.volumeShortText {
                        Text(volumeText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                HStack(spacing: 8) {
                    TVRemoteIconButton(
                        systemImage: "power",
                        label: "Encender / Apagar",
                        tint: tvRemote.liveStatus.isPoweredOn == true ? .green : .red,
                        size: .regular
                    ) {
                        tvRemote.sendPowerCommand()
                    }
                    TVRemoteIconButton(systemImage: "speaker.minus.fill", label: "Bajar volumen", size: .regular) {
                        tvRemote.sendKey(.volumeDown)
                    }
                    TVRemoteIconButton(systemImage: "speaker.slash.fill", label: "Silenciar", size: .regular) {
                        tvRemote.sendKey(.volumeMute)
                    }
                    TVRemoteIconButton(systemImage: "speaker.plus.fill", label: "Subir volumen", size: .regular) {
                        tvRemote.sendKey(.volumeUp)
                    }
                    TVRemoteIconButton(systemImage: "playpause.fill", label: "Reproducir / Pausar", size: .regular) {
                        tvRemote.sendKey(.mediaPlayPause)
                    }
                }

                HStack {
                    Text(tvRemote.selectedDevice?.model ?? "Android TV Remote v2")
                        .lineLimit(1)
                    Spacer()
                    Text("Haz clic para abrir el mando completo")
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
