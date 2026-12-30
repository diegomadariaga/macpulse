import SwiftUI
import MacPulseCore

struct PopoverTVCard: View {
    @Bindable var tvRemote: TVRemoteController
    let onOpenTVDetail: () -> Void

    private var trailingSubtitle: String {
        if let app = tvRemote.liveStatus.currentAppDisplayName {
            return app
        }
        if let vol = tvRemote.liveStatus.volumeLevel {
            return tvRemote.liveStatus.isMuted == true ? "Silencio" : "Vol \(vol)"
        }
        return tvRemote.connectionState.statusLabel
    }

    var body: some View {
        MetricCard(
            title: tvRemote.selectedDevice?.name ?? "Televisor",
            systemImage: "tv.fill",
            accent: .cyan,
            trailingText: tvRemote.selectedDevice != nil ? trailingSubtitle : "Sin vincular",
            headerOnlyTap: true,
            onTap: onOpenTVDetail
        ) {
            if tvRemote.devices.isEmpty {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sin televisor vinculado")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Vincula tu Google TV / Android TV por PIN.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Vincular") {
                        onOpenTVDetail()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    // Estado compacto + selector multi-TV opcional
                    HStack(spacing: 6) {
                        TVStatusDot(state: tvRemote.connectionState)
                        Text(tvRemote.connectionState.statusLabel)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        if tvRemote.devices.count > 1 {
                            Spacer(minLength: 4)
                            TVDevicePicker(tvRemote: tvRemote)
                                .frame(maxWidth: 140)
                        } else {
                            Spacer()
                            if let vol = tvRemote.liveStatus.volumeLevel,
                                let maxVol = tvRemote.liveStatus.volumeMax, maxVol > 0
                            {
                                Text(tvRemote.liveStatus.isMuted == true ? "Silencio" : "Vol \(vol)/\(maxVol)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                    .monospacedDigit()
                            }
                        }

                        if !tvRemote.connectionState.isConnected && !tvRemote.connectionState.isBusy {
                            Button {
                                if case .needsRepairing = tvRemote.connectionState {
                                    onOpenTVDetail()
                                } else {
                                    tvRemote.reconnect()
                                }
                            } label: {
                                if case .needsRepairing = tvRemote.connectionState {
                                    Text("Vincular")
                                        .font(.system(size: 10, weight: .semibold))
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.accentColor)
                            .help("Reconectar televisor")
                        }
                    }

                    // Cuerpo siempre expandido: mini D-Pad + controles esenciales
                    HStack(alignment: .center, spacing: 12) {
                        TVDPadView(
                            size: 112,
                            onKey: { key in
                                tvRemote.sendKey(key)
                            },
                            onLongKeyStart: { key in
                                tvRemote.sendLongKeyStart(key)
                            },
                            onLongKeyEnd: { key in
                                tvRemote.sendLongKeyEnd(key)
                            }
                        )

                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                TVRemoteIconButton(
                                    systemImage: "power",
                                    label: tvRemote.liveStatus.isPoweredOn == false ? "Encender" : "Encender / Apagar",
                                    tint: tvRemote.liveStatus.isPoweredOn == true ? .green : .red
                                ) {
                                    tvRemote.sendPowerCommand()
                                }
                                TVRemoteIconButton(systemImage: "arrow.uturn.backward", label: "Atrás") {
                                    tvRemote.sendKey(.back)
                                }
                                TVRemoteIconButton(systemImage: "house.fill", label: "Inicio") {
                                    tvRemote.sendKey(.home)
                                }
                            }

                            HStack(spacing: 6) {
                                TVRemoteIconButton(systemImage: "speaker.minus.fill", label: "Bajar volumen") {
                                    tvRemote.sendKey(.volumeDown)
                                }
                                TVRemoteIconButton(
                                    systemImage: tvRemote.liveStatus.isMuted == true ? "speaker.slash.fill" : "speaker.wave.1.fill",
                                    label: "Silenciar",
                                    tint: tvRemote.liveStatus.isMuted == true ? .orange : nil
                                ) {
                                    tvRemote.sendKey(.volumeMute)
                                }
                                TVRemoteIconButton(systemImage: "speaker.plus.fill", label: "Subir volumen") {
                                    tvRemote.sendKey(.volumeUp)
                                }
                            }

                            HStack(spacing: 6) {
                                TVRemoteIconButton(systemImage: "playpause.fill", label: "Reproducir / Pausar") {
                                    tvRemote.sendKey(.mediaPlayPause)
                                }
                                TVRemoteIconButton(systemImage: "rectangle.connected.to.line.below", label: "Entradas HDMI") {
                                    tvRemote.sendKey(.tvInput)
                                }
                                TVRemoteIconButton(systemImage: "keyboard", label: "Abrir mando y teclado") {
                                    onOpenTVDetail()
                                }
                            }
                        }
                    }

                    if case .localNetworkDenied = tvRemote.connectionState {
                        Text("Activa el permiso de Red local en Ajustes del Sistema → Privacidad y seguridad.")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if case .needsRepairing(let msg) = tvRemote.connectionState {
                        Text(msg)
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let actionError = tvRemote.lastActionError {
                        HStack(spacing: 4) {
                            Text(actionError)
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button {
                                tvRemote.clearActionError()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .semibold))
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
