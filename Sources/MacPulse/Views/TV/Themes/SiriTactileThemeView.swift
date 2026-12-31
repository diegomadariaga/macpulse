import SwiftUI
import MacPulseCore

// MARK: - Paleta adaptativa (Modo Oscuro / Claro de macOS)

private struct SiriSurfacePalette {
    let colorScheme: ColorScheme

    private var isDark: Bool { colorScheme == .dark }

    var shellGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color(white: 0.19), Color(white: 0.145)]
                : [Color.white, Color(white: 0.935)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var shellBorder: Color {
        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
    }

    var shellHighlight: Color {
        isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.85)
    }

    var shellShadow: Color {
        isDark ? Color.black.opacity(0.55) : Color.black.opacity(0.14)
    }

    var cardBackground: Color {
        isDark ? Color(white: 0.155) : Color.white
    }

    var cardDeepBackground: Color {
        isDark ? Color(white: 0.12) : Color(white: 0.93)
    }

    var cardBorder: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var buttonFill: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    var buttonHoverFill: Color {
        isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    var buttonPressedFill: Color {
        isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.15)
    }

    var buttonBorder: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var clickpadRingGradient: RadialGradient {
        RadialGradient(
            colors: isDark
                ? [Color(white: 0.24), Color(white: 0.155), Color(white: 0.13)]
                : [Color.white, Color(white: 0.93), Color(white: 0.89)],
            center: UnitPoint(x: 0.5, y: 0.22),
            startRadius: 8,
            endRadius: 96
        )
    }

    var clickpadRingBorder: Color {
        isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.13)
    }

    var clickpadCenterGradient: RadialGradient {
        RadialGradient(
            colors: isDark
                ? [Color(white: 0.21), Color(white: 0.145)]
                : [Color(white: 0.97), Color(white: 0.90)],
            center: UnitPoint(x: 0.5, y: 0.25),
            startRadius: 4,
            endRadius: 52
        )
    }

    var rockerGradient: LinearGradient {
        LinearGradient(
            colors: isDark
                ? [Color.white.opacity(0.105), Color.white.opacity(0.05)]
                : [Color.black.opacity(0.035), Color.black.opacity(0.07)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var modePillActiveFill: Color {
        isDark ? Color.white.opacity(0.16) : Color.white
    }

    var dotColor: Color {
        isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.45)
    }
}

// MARK: - Vista grande (Pestaña TV en Detalle)

struct SiriTactileDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var tvRemote: TVRemoteController
    @Binding var surface: TVNavigationSurface
    @Binding var keyboardControlEnabled: Bool
    @Binding var imeDraft: String
    var isIMEFieldFocused: FocusState<Bool>.Binding
    let actions: TVDetailActions

    private var palette: SiriSurfacePalette { SiriSurfacePalette(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerBar

            TVStatusAlertBanner(tvRemote: tvRemote, onRepair: actions.onRepairDevice)

            HStack(alignment: .top, spacing: 16) {
                remoteColumn
                    .frame(width: 260)

                rightColumn
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Cabecera

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.cyan.opacity(0.14))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: "tv")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.cyan)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(tvRemote.selectedDevice?.name ?? "Televisor")
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)

                        TVConnectionPill(state: tvRemote.connectionState)
                    }

                    Text(tvRemote.statusSummarySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .monospacedDigit()
                }
            }
            .help(tvRemote.deviceInfoTooltip)

            Spacer(minLength: 8)

            TVDevicePicker(tvRemote: tvRemote)

            HStack(spacing: 6) {
                Button {
                    tvRemote.reconnect()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(palette.buttonFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.buttonBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(tvRemote.connectionState.isBusy)
                .opacity(tvRemote.connectionState.isBusy ? 0.5 : 1)
                .help("Reconectar televisor")
                .accessibilityLabel("Reconectar televisor")

                TVDeviceOptionsMenu(
                    tvRemote: tvRemote,
                    onEditDevice: actions.onEditDevice,
                    onRepairDevice: actions.onRepairDevice,
                    onForgetDevice: actions.onForgetDevice
                ) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(palette.buttonFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.buttonBorder, lineWidth: 1)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Opciones del televisor y tema")
                .accessibilityLabel("Opciones del televisor y tema")

                Button(action: actions.onAddTV) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("TV")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Agregar otro televisor")
                .accessibilityLabel("Agregar televisor")
            }
        }
    }

    // MARK: Columna izquierda — Cuerpo físico Siri Remote

    private var remoteColumn: some View {
        VStack(spacing: 16) {
            // Fila superior: Power + D-Pad | Touch + Ajustes TV
            HStack {
                SiriCircleButton(
                    systemImage: "power",
                    label: tvRemote.powerAccessibilityLabel,
                    tint: tvRemote.powerTint,
                    diameter: 36,
                    palette: palette
                ) {
                    tvRemote.sendPowerCommand()
                }

                Spacer(minLength: 6)

                modeSegmentedPill

                Spacer(minLength: 6)

                SiriCircleButton(
                    systemImage: "gearshape",
                    label: "Ajustes del TV",
                    tint: .secondary,
                    diameter: 36,
                    palette: palette
                ) {
                    tvRemote.sendKey(.settings)
                }
            }

            // Clickpad circular táctil
            SiriClickpadView(
                size: 176,
                surface: surface,
                palette: palette,
                onKey: { tvRemote.sendKey($0) },
                onLongKeyStart: { tvRemote.sendLongKeyStart($0) },
                onLongKeyEnd: { tvRemote.sendLongKeyEnd($0) }
            )

            // Fila primaria: Atrás e Inicio
            HStack(spacing: 10) {
                SiriCapsuleNavButton(
                    systemImage: "chevron.left",
                    title: "Atrás",
                    label: "Atrás",
                    height: 40,
                    palette: palette
                ) {
                    tvRemote.sendKey(.back)
                }

                SiriCapsuleNavButton(
                    systemImage: "house",
                    title: "Inicio",
                    label: "Inicio",
                    height: 40,
                    palette: palette
                ) {
                    tvRemote.sendKey(.home)
                }
            }

            // Bloque 3 columnas: VOL rocker | Play/Pause + Mute | CH rocker
            HStack(alignment: .center, spacing: 12) {
                SiriVerticalRocker(
                    label: "VOL",
                    topLabel: "Subir volumen",
                    bottomLabel: "Bajar volumen",
                    topContent: {
                        Text("+")
                            .font(.system(size: 17, weight: .medium))
                    },
                    bottomContent: {
                        Text("−")
                            .font(.system(size: 17, weight: .medium))
                    },
                    height: 104,
                    palette: palette,
                    onTopKey: { tvRemote.sendKey(.volumeUp) },
                    onTopLongStart: { tvRemote.sendLongKeyStart(.volumeUp) },
                    onTopLongEnd: { tvRemote.sendLongKeyEnd(.volumeUp) },
                    onBottomKey: { tvRemote.sendKey(.volumeDown) },
                    onBottomLongStart: { tvRemote.sendLongKeyStart(.volumeDown) },
                    onBottomLongEnd: { tvRemote.sendLongKeyEnd(.volumeDown) }
                )
                .frame(maxWidth: .infinity)

                VStack(spacing: 12) {
                    SiriCircleButton(
                        systemImage: "playpause.fill",
                        label: "Reproducir / Pausar",
                        diameter: 46,
                        palette: palette
                    ) {
                        tvRemote.sendKey(.mediaPlayPause)
                    }

                    SiriCircleButton(
                        systemImage: tvRemote.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        label: tvRemote.isMuted ? "Activar sonido" : "Silenciar",
                        tint: tvRemote.isMuted ? .orange : nil,
                        diameter: 46,
                        palette: palette
                    ) {
                        tvRemote.sendKey(.volumeMute)
                    }
                }
                .frame(width: 56)

                SiriVerticalRocker(
                    label: "CH",
                    topLabel: "Canal siguiente",
                    bottomLabel: "Canal anterior",
                    topContent: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .semibold))
                    },
                    bottomContent: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                    },
                    height: 104,
                    palette: palette,
                    onTopKey: { tvRemote.sendKey(.channelUp) },
                    onTopLongStart: { tvRemote.sendLongKeyStart(.channelUp) },
                    onTopLongEnd: { tvRemote.sendLongKeyEnd(.channelUp) },
                    onBottomKey: { tvRemote.sendKey(.channelDown) },
                    onBottomLongStart: { tvRemote.sendLongKeyStart(.channelDown) },
                    onBottomLongEnd: { tvRemote.sendLongKeyEnd(.channelDown) }
                )
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 2)

            // Tira sutil inferior de transporte
            VStack(spacing: 8) {
                Rectangle()
                    .fill(palette.cardBorder)
                    .frame(height: 1)

                HStack {
                    SiriTransportButton(systemImage: "backward.fill", label: "Retroceder", palette: palette) {
                        tvRemote.sendKey(.mediaRewind)
                    }
                    Spacer()
                    SiriTransportButton(systemImage: "stop.fill", label: "Detener", iconSize: 11, palette: palette) {
                        tvRemote.sendKey(.mediaStop)
                    }
                    Spacer()
                    SiriTransportButton(systemImage: "forward.fill", label: "Avanzar", palette: palette) {
                        tvRemote.sendKey(.mediaFastForward)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(palette.shellGradient)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(palette.shellBorder, lineWidth: 1)
        )
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(palette.shellHighlight, lineWidth: 0.75)
                .mask(
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
                .allowsHitTesting(false)
        }
        .shadow(color: palette.shellShadow, radius: 18, x: 0, y: 10)
    }

    private var modeSegmentedPill: some View {
        HStack(spacing: 2) {
            ForEach(TVNavigationSurface.allCases) { item in
                let isSelected = surface == item
                Button {
                    if reduceMotion {
                        surface = item
                    } else {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            surface = item
                        }
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? palette.modePillActiveFill : Color.clear)
                        )
                        .shadow(
                            color: isSelected ? Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08) : .clear,
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Modo \(item.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(palette.cardDeepBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 1))
    }

    // MARK: Columna derecha — Teclado IME, Apps y Entradas HDMI

    private var rightColumn: some View {
        VStack(spacing: 14) {
            keyboardCard
            appsCard
            inputsCard
        }
    }

    private var keyboardCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tvRemote.liveStatus.imeActive ? Color.green : Color.cyan)

                Text("Teclado en el televisor")
                    .font(.system(size: 12.5, weight: .semibold))

                if tvRemote.liveStatus.imeActive {
                    Text("Campo activo")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }

                Spacer(minLength: 8)

                Toggle("Atajos Mac", isOn: $keyboardControlEnabled)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField(
                    tvRemote.liveStatus.imeLabel ?? "Escribe para buscar en el TV…",
                    text: $imeDraft
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused(isIMEFieldFocused)
                .onSubmit {
                    actions.onSendIMEText()
                }
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(palette.cardDeepBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            tvRemote.liveStatus.imeActive ? Color.green.opacity(0.55) : palette.cardBorder,
                            lineWidth: tvRemote.liveStatus.imeActive ? 1.2 : 1
                        )
                )

                if tvRemote.connectionState.isConnected && (!imeDraft.isEmpty || tvRemote.liveStatus.imeActive) {
                    Button(action: actions.onClearIMEText) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 34)
                    }
                    .buttonStyle(.plain)
                    .help("Borrar texto en el TV")
                    .accessibilityLabel("Borrar texto en el televisor")
                }

                Button("Enviar", action: actions.onSendIMEText)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!tvRemote.connectionState.isConnected || imeDraft.isEmpty)
            }

            TVFlowLayout(spacing: 6, lineSpacing: 5) {
                ForEach(Self.shortcutChips, id: \.self) { chip in
                    Text(chip)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(palette.buttonFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
        }
        .padding(14)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    tvRemote.liveStatus.imeActive ? Color.green.opacity(0.55) : palette.cardBorder,
                    lineWidth: tvRemote.liveStatus.imeActive ? 1.5 : 1
                )
        )
    }

    private static let shortcutChips: [String] = [
        "↑↓←→ Navegar",
        "⏎ OK",
        "Esc Atrás",
        "Espacio ⏯",
        "+/− Vol",
        "M Mute",
        "H Inicio"
    ]

    private var appsCard: some View {
        let enabledApps = tvRemote.enabledApps
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Aplicaciones")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Editar", action: actions.onManageApps)
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.cyan)
            }

            if enabledApps.isEmpty {
                VStack(spacing: 8) {
                    Text("No hay apps visibles todavía.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Agregar app", action: actions.onManageApps)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(enabledApps) { app in
                        SiriAppTile(
                            app: app,
                            isCurrent: tvRemote.isCurrentApp(app),
                            palette: palette
                        ) {
                            tvRemote.launchApp(app)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
    }

    private var inputsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Entradas")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Menú TV") {
                    tvRemote.sendKey(.tvInput)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 7) {
                ForEach(TVHDMIInput.all) { input in
                    SiriHDMIButton(title: input.label, palette: palette) {
                        tvRemote.sendKey(input.key)
                    }
                }
            }
        }
        .padding(14)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
    }
}

// MARK: - Vista compacta (Popover en barra de menú)

struct SiriTactilePopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var tvRemote: TVRemoteController
    let onOpenTVDetail: () -> Void

    private var palette: SiriSurfacePalette { SiriSurfacePalette(colorScheme: colorScheme) }

    private var secondaryLabel: String {
        if let app = tvRemote.liveStatus.currentAppDisplayName {
            return app
        }
        return tvRemote.connectionState.statusLabel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Cabecera en 1 línea
            HStack(spacing: 6) {
                TVStatusDot(state: tvRemote.connectionState)

                Text(tvRemote.selectedDevice?.name ?? "Televisor")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)

                if tvRemote.devices.count > 1 {
                    TVDevicePicker(tvRemote: tvRemote)
                        .frame(maxWidth: 115)
                } else {
                    Text("· \(secondaryLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let volumeText = tvRemote.volumeShortText {
                    Text(volumeText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .fixedSize()
                }

                if !tvRemote.connectionState.isConnected && !tvRemote.connectionState.isBusy {
                    Button {
                        if case .needsRepairing = tvRemote.connectionState {
                            onOpenTVDetail()
                        } else {
                            tvRemote.reconnect()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .help("Reconectar televisor")
                    .accessibilityLabel("Reconectar televisor")
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenTVDetail)
            .help(tvRemote.deviceInfoTooltip)

            // Cuerpo horizontal en 3 bloques
            HStack(alignment: .center, spacing: 10) {
                SiriClickpadView(
                    size: 112,
                    surface: .dpad,
                    compact: true,
                    palette: palette,
                    onKey: { tvRemote.sendKey($0) },
                    onLongKeyStart: { tvRemote.sendLongKeyStart($0) },
                    onLongKeyEnd: { tvRemote.sendLongKeyEnd($0) }
                )

                SiriPopoverVolumeRocker(
                    isMuted: tvRemote.isMuted,
                    height: 112,
                    palette: palette,
                    onVolumeUp: { tvRemote.sendKey(.volumeUp) },
                    onVolumeUpLongStart: { tvRemote.sendLongKeyStart(.volumeUp) },
                    onVolumeUpLongEnd: { tvRemote.sendLongKeyEnd(.volumeUp) },
                    onMute: { tvRemote.sendKey(.volumeMute) },
                    onVolumeDown: { tvRemote.sendKey(.volumeDown) },
                    onVolumeDownLongStart: { tvRemote.sendLongKeyStart(.volumeDown) },
                    onVolumeDownLongEnd: { tvRemote.sendLongKeyEnd(.volumeDown) }
                )

                // Cluster 2x3 de acciones rápidas
                VStack(spacing: 7) {
                    HStack(spacing: 7) {
                        SiriPopoverPillButton(
                            systemImage: "power",
                            label: tvRemote.powerAccessibilityLabel,
                            tint: tvRemote.powerTint,
                            palette: palette
                        ) {
                            tvRemote.sendPowerCommand()
                        }
                        SiriPopoverPillButton(
                            systemImage: "playpause.fill",
                            label: "Reproducir / Pausar",
                            palette: palette
                        ) {
                            tvRemote.sendKey(.mediaPlayPause)
                        }
                    }
                    HStack(spacing: 7) {
                        SiriPopoverPillButton(
                            systemImage: "chevron.left",
                            label: "Atrás",
                            palette: palette
                        ) {
                            tvRemote.sendKey(.back)
                        }
                        SiriPopoverPillButton(
                            systemImage: "house",
                            label: "Inicio",
                            palette: palette
                        ) {
                            tvRemote.sendKey(.home)
                        }
                    }
                    HStack(spacing: 7) {
                        SiriPopoverPillButton(
                            text: "HDMI",
                            label: "Entradas HDMI",
                            palette: palette
                        ) {
                            tvRemote.sendKey(.tvInput)
                        }
                        SiriPopoverPillButton(
                            systemImage: "keyboard",
                            label: "Abrir mando y teclado",
                            palette: palette,
                            action: onOpenTVDetail
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }

            TVPopoverErrorBanner(tvRemote: tvRemote)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
    }
}

// MARK: - Componentes táctiles de Siri Remote

private struct SiriClickpadView: View {
    let size: CGFloat
    let surface: TVNavigationSurface
    var compact: Bool = false
    let palette: SiriSurfacePalette
    let onKey: (TVKeyCode) -> Void
    var onLongKeyStart: ((TVKeyCode) -> Void)? = nil
    var onLongKeyEnd: ((TVKeyCode) -> Void)? = nil

    @State private var activeFlashDirection: TVKeyCode?
    @State private var lastStepTranslation: CGSize = .zero
    @State private var didStepDuringDrag = false

    private var centerSize: CGFloat { compact ? 48 : 78 }
    private var dotSize: CGFloat { compact ? 4.5 : 6 }
    private var insetPadding: CGFloat { compact ? 5 : 7 }
    private let stepThreshold: CGFloat = 32

    var body: some View {
        ZStack {
            Circle()
                .fill(palette.clickpadRingGradient)
                .overlay(
                    Circle()
                        .strokeBorder(
                            activeFlashDirection != nil ? Color.accentColor.opacity(0.55) : palette.clickpadRingBorder,
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(0.32), radius: compact ? 6 : 12, x: 0, y: compact ? 3 : 6)

            if surface == .dpad {
                dpadOverlay
            } else {
                trackpadOverlay
            }
        }
        .frame(width: size, height: size)
    }

    private var dpadOverlay: some View {
        ZStack {
            VStack {
                directionZone(.dpadUp, label: "Arriba", width: compact ? 34 : 52, height: compact ? 24 : 36)
                Spacer()
                directionZone(.dpadDown, label: "Abajo", width: compact ? 34 : 52, height: compact ? 24 : 36)
            }
            .padding(insetPadding)

            HStack {
                directionZone(.dpadLeft, label: "Izquierda", width: compact ? 24 : 36, height: compact ? 34 : 52)
                Spacer()
                directionZone(.dpadRight, label: "Derecha", width: compact ? 24 : 36, height: compact ? 34 : 52)
            }
            .padding(insetPadding)

            TVDPadPressableButton(
                key: .dpadCenter,
                label: "Seleccionar (OK)",
                onKey: onKey,
                onLongKeyStart: onLongKeyStart,
                onLongKeyEnd: onLongKeyEnd
            ) { isPressed in
                centerCap(title: "OK", isPressed: isPressed)
            }
        }
    }

    private var trackpadOverlay: some View {
        ZStack {
            VStack {
                directionDot(for: .dpadUp)
                    .padding(.top, compact ? 13 : 18)
                Spacer()
                directionDot(for: .dpadDown)
                    .padding(.bottom, compact ? 13 : 18)
            }

            HStack {
                directionDot(for: .dpadLeft)
                    .padding(.leading, compact ? 13 : 18)
                Spacer()
                directionDot(for: .dpadRight)
                    .padding(.trailing, compact ? 13 : 18)
            }

            centerCap(title: "Tap", isPressed: activeFlashDirection == .dpadCenter)
                .allowsHitTesting(false)
        }
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.translation.width - lastStepTranslation.width
                    let dy = value.translation.height - lastStepTranslation.height

                    if abs(dx) >= stepThreshold || abs(dy) >= stepThreshold {
                        let key: TVKeyCode
                        if abs(dx) >= abs(dy) {
                            key = dx > 0 ? .dpadRight : .dpadLeft
                        } else {
                            key = dy > 0 ? .dpadDown : .dpadUp
                        }
                        lastStepTranslation = value.translation
                        didStepDuringDrag = true
                        flash(key)
                        onKey(key)
                    }
                }
                .onEnded { value in
                    if !didStepDuringDrag && hypot(value.translation.width, value.translation.height) < 12 {
                        flash(.dpadCenter)
                        onKey(.dpadCenter)
                    }
                    lastStepTranslation = .zero
                    didStepDuringDrag = false
                }
        )
        .overlay(
            TVTrackpadRightClickOverlay {
                flash(.back)
                onKey(.back)
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clickpad táctil del televisor")
        .accessibilityHint("Desliza para navegar, haz clic para OK o clic derecho para Atrás")
    }

    private func directionZone(_ key: TVKeyCode, label: String, width: CGFloat, height: CGFloat) -> some View {
        TVDPadPressableButton(
            key: key,
            label: label,
            onKey: onKey,
            onLongKeyStart: onLongKeyStart,
            onLongKeyEnd: onLongKeyEnd
        ) { isPressed in
            Capsule()
                .fill(isPressed ? palette.buttonHoverFill : Color.clear)
                .frame(width: width, height: height)
                .overlay {
                    Circle()
                        .fill(isPressed ? Color.accentColor : palette.dotColor)
                        .frame(width: dotSize, height: dotSize)
                }
                .scaleEffect(isPressed ? 0.92 : 1)
                .animation(.easeOut(duration: 0.08), value: isPressed)
        }
    }

    private func directionDot(for key: TVKeyCode) -> some View {
        Circle()
            .fill(activeFlashDirection == key ? Color.accentColor : palette.dotColor)
            .opacity(activeFlashDirection == key ? 1 : 0.45)
            .frame(width: dotSize, height: dotSize)
    }

    private func centerCap(title: String, isPressed: Bool) -> some View {
        Text(title)
            .font(.system(size: compact ? 11 : 12.5, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(isPressed ? Color.accentColor : Color.primary)
            .frame(width: centerSize, height: centerSize)
            .background(palette.clickpadCenterGradient, in: Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        isPressed ? Color.accentColor.opacity(0.55) : palette.clickpadRingBorder,
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.24), radius: 3, x: 0, y: 2)
            .scaleEffect(isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.08), value: isPressed)
    }

    private func flash(_ key: TVKeyCode) {
        activeFlashDirection = key
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            if activeFlashDirection == key {
                activeFlashDirection = nil
            }
        }
    }
}

private struct SiriVerticalRocker<TopContent: View, BottomContent: View>: View {
    let label: String
    let topLabel: String
    let bottomLabel: String
    @ViewBuilder let topContent: () -> TopContent
    @ViewBuilder let bottomContent: () -> BottomContent
    let height: CGFloat
    let palette: SiriSurfacePalette
    let onTopKey: () -> Void
    let onTopLongStart: () -> Void
    let onTopLongEnd: () -> Void
    let onBottomKey: () -> Void
    let onBottomLongStart: () -> Void
    let onBottomLongEnd: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TVDPadPressableButton(
                key: .volumeUp,
                label: topLabel,
                onKey: { _ in onTopKey() },
                onLongKeyStart: { _ in onTopLongStart() },
                onLongKeyEnd: { _ in onTopLongEnd() }
            ) { isPressed in
                topContent()
                    .foregroundStyle(isPressed ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isPressed ? palette.buttonPressedFill : Color.clear)
                    .clipShape(
                        UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 4, bottomTrailingRadius: 4, topTrailingRadius: 24)
                    )
            }

            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.tertiary)
                .padding(.vertical, 2)

            TVDPadPressableButton(
                key: .volumeDown,
                label: bottomLabel,
                onKey: { _ in onBottomKey() },
                onLongKeyStart: { _ in onBottomLongStart() },
                onLongKeyEnd: { _ in onBottomLongEnd() }
            ) { isPressed in
                bottomContent()
                    .foregroundStyle(isPressed ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isPressed ? palette.buttonPressedFill : Color.clear)
                    .clipShape(
                        UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 24, bottomTrailingRadius: 24, topTrailingRadius: 4)
                    )
            }
        }
        .frame(height: height)
        .background(palette.rockerGradient, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.buttonBorder, lineWidth: 1))
    }
}

private struct SiriPopoverVolumeRocker: View {
    let isMuted: Bool
    let height: CGFloat
    let palette: SiriSurfacePalette
    let onVolumeUp: () -> Void
    let onVolumeUpLongStart: () -> Void
    let onVolumeUpLongEnd: () -> Void
    let onMute: () -> Void
    let onVolumeDown: () -> Void
    let onVolumeDownLongStart: () -> Void
    let onVolumeDownLongEnd: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            TVDPadPressableButton(
                key: .volumeUp,
                label: "Subir volumen",
                onKey: { _ in onVolumeUp() },
                onLongKeyStart: { _ in onVolumeUpLongStart() },
                onLongKeyEnd: { _ in onVolumeUpLongEnd() }
            ) { isPressed in
                Text("+")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isPressed ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isPressed ? palette.buttonPressedFill : Color.clear, in: Capsule())
            }

            Button(action: onMute) {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isMuted ? Color.orange : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(isMuted ? Color.orange.opacity(0.16) : Color.clear, in: Circle())
            }
            .buttonStyle(.plain)
            .help(isMuted ? "Activar sonido" : "Silenciar")
            .accessibilityLabel(isMuted ? "Activar sonido" : "Silenciar")

            TVDPadPressableButton(
                key: .volumeDown,
                label: "Bajar volumen",
                onKey: { _ in onVolumeDown() },
                onLongKeyStart: { _ in onVolumeDownLongStart() },
                onLongKeyEnd: { _ in onVolumeDownLongEnd() }
            ) { isPressed in
                Text("−")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isPressed ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(isPressed ? palette.buttonPressedFill : Color.clear, in: Capsule())
            }
        }
        .padding(.vertical, 3)
        .frame(width: 42, height: height)
        .background(palette.rockerGradient, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.buttonBorder, lineWidth: 1))
    }
}

private struct SiriCircleButton: View {
    let systemImage: String
    let label: String
    var tint: Color? = nil
    let diameter: CGFloat
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.36, weight: .medium))
                .foregroundStyle(tint ?? Color.primary)
                .frame(width: diameter, height: diameter)
                .background(
                    isHovered ? palette.buttonHoverFill : palette.buttonFill,
                    in: Circle()
                )
                .overlay(Circle().strokeBorder(palette.buttonBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SiriCapsuleNavButton: View {
    let systemImage: String
    let title: String
    let label: String
    let height: CGFloat
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                isHovered ? palette.buttonHoverFill : palette.buttonFill,
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(palette.buttonBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SiriTransportButton: View {
    let systemImage: String
    let label: String
    var iconSize: CGFloat = 12
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 34, height: 26)
                .background(isHovered ? palette.buttonFill : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SiriPopoverPillButton: View {
    var systemImage: String? = nil
    var text: String? = nil
    let label: String
    var tint: Color? = nil
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .medium))
                } else if let text {
                    Text(text)
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .foregroundStyle(tint ?? Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                isHovered ? palette.buttonHoverFill : palette.buttonFill,
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(palette.buttonBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SiriAppTile: View {
    let app: TVAppShortcut
    let isCurrent: Bool
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(hex: app.accentHex))
                    .frame(width: 32, height: 32)
                    .overlay {
                        Image(systemName: app.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(isCurrent ? "Activa" : "Abrir")
                        .font(.system(size: 10))
                        .foregroundStyle(isCurrent ? Color.green : Color.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(9)
            .background(
                isHovered ? palette.buttonHoverFill : palette.buttonFill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isCurrent ? Color.green.opacity(0.45) : palette.buttonBorder,
                        lineWidth: isCurrent ? 1.2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Abrir \(app.name)")
    }
}

private struct SiriHDMIButton: View {
    let title: String
    let palette: SiriSurfacePalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    isHovered ? palette.buttonHoverFill : palette.buttonFill,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(palette.buttonBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Cambiar a \(title)")
    }
}
