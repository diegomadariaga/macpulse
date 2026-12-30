import AppKit
import SwiftUI
import MacPulseCore

private enum TVNavigationSurface: String, CaseIterable, Identifiable {
    case dpad = "D-Pad"
    case trackpad = "Trackpad"

    var id: String { rawValue }
}

@MainActor
private final class TVKeyMonitorState {
    var shouldIntercept: Bool = true
    weak var hostWindow: NSWindow?
}

private struct TVWindowAccessor: NSViewRepresentable {
    let onWindowResolved: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            onWindowResolved(view?.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            onWindowResolved(nsView?.window)
        }
    }
}

struct TVTabView: View {
    @Bindable var tvRemote: TVRemoteController

    @State private var surface: TVNavigationSurface = .dpad
    @State private var keyboardControlEnabled = true
    @State private var imeDraft = ""
    @State private var showPairingSheet = false
    @State private var repairDevice: TVDeviceConfig?
    @State private var showAppEditor = false
    @State private var showDeviceSettings = false
    @State private var editName = ""
    @State private var editHost = ""
    @State private var editMAC = ""
    @State private var editDeviceError: String?
    @State private var keyMonitor: Any?
    @State private var keyMonitorState = TVKeyMonitorState()
    @FocusState private var isIMEFieldFocused: Bool

    private var isAnySheetOpen: Bool {
        showPairingSheet || repairDevice != nil || showAppEditor || showDeviceSettings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerBar

            if tvRemote.devices.isEmpty {
                emptyStateView
            } else {
                statusAlertBanner

                HStack(alignment: .top, spacing: 16) {
                    leftRemoteColumn
                        .frame(width: 300)

                    rightInteractionColumn
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: $showPairingSheet) {
            TVPairingSheetView(tvRemote: tvRemote)
        }
        .sheet(item: $repairDevice) { device in
            TVPairingSheetView(tvRemote: tvRemote, existingDevice: device)
        }
        .sheet(isPresented: $showAppEditor) {
            TVAppShortcutEditorView(tvRemote: tvRemote)
        }
        .sheet(isPresented: $showDeviceSettings) {
            deviceSettingsSheet
        }
        .background(
            TVWindowAccessor { window in
                keyMonitorState.hostWindow = window
            }
        )
        .onAppear {
            syncKeyMonitorState()
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onChange(of: keyboardControlEnabled) { _, _ in syncKeyMonitorState() }
        .onChange(of: isAnySheetOpen) { _, _ in syncKeyMonitorState() }
        .onChange(of: isIMEFieldFocused) { _, _ in syncKeyMonitorState() }
        .onChange(of: tvRemote.liveStatus.imeActive) { _, isActive in
            if isActive && !isAnySheetOpen {
                isIMEFieldFocused = true
            }
        }
        .onChange(of: tvRemote.liveStatus.imeText) { _, newText in
            if !isIMEFieldFocused && !newText.isEmpty {
                imeDraft = newText
            }
        }
    }

    // MARK: - Cabecera

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tvRemote.selectedDevice?.name ?? "Control de TV")
                    .font(.title2.weight(.semibold))
                if let device = tvRemote.selectedDevice {
                    HStack(spacing: 6) {
                        TVStatusDot(state: tvRemote.connectionState)
                        Text(tvRemote.connectionState.statusLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(device.host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if let app = tvRemote.liveStatus.currentAppDisplayName {
                            Text("· \(app)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Spacer()

            TVDevicePicker(tvRemote: tvRemote)

            if tvRemote.selectedDevice != nil {
                Button {
                    tvRemote.reconnect()
                } label: {
                    Label("Reconectar", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(tvRemote.connectionState.isBusy)

                Menu {
                    Button("Editar IP / MAC…") {
                        prepareEditDevice()
                    }
                    Button("Volver a vincular con PIN…") {
                        repairDevice = tvRemote.selectedDevice
                    }
                    Divider()
                    Button("Olvidar televisor", role: .destructive) {
                        if let id = tvRemote.selectedDevice?.id {
                            tvRemote.removeDevice(id: id)
                        }
                    }
                } label: {
                    Image(systemName: "gearshape")
                }
                .controlSize(.small)
                .frame(width: 30)
                .help("Configuración del televisor")
            }

            Button {
                showPairingSheet = true
            } label: {
                Label("Agregar TV", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tv.badge.wifi")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.cyan)
            Text("Ningún televisor vinculado")
                .font(.title3.weight(.semibold))
            Text(
                "Descubre automáticamente tu TCL C7L u otro televisor Android TV / Google TV en tu red local y vincúlalo con un código PIN en pantalla. No requiere Depuración USB."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 430)
            Button("Vincular Android TV / Google TV") {
                showPairingSheet = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusAlertBanner: some View {
        switch tvRemote.connectionState {
        case .needsRepairing(let msg):
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .foregroundStyle(.orange)
                Text(msg)
                    .font(.callout)
                Spacer()
                Button("Vincular ahora") {
                    repairDevice = tvRemote.selectedDevice
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.25), lineWidth: 1))

        case .localNetworkDenied:
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.red)
                Text(
                    "MacPulse no tiene permiso de Red local. Actívalo en Ajustes del Sistema → Privacidad y seguridad → Red local → MacPulse."
                )
                .font(.callout)
                Spacer()
                Button("Abrir Ajustes") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.25), lineWidth: 1))

        case .error(let msg):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(msg)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Reintentar") {
                    tvRemote.reconnect()
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

        default:
            EmptyView()
        }

        if let actionError = tvRemote.lastActionError,
            !matchesConnectionError(actionError)
        {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(actionError)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    tvRemote.clearActionError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func matchesConnectionError(_ message: String) -> Bool {
        if case .error(let connMsg) = tvRemote.connectionState {
            return connMsg == message
        }
        if case .localNetworkDenied = tvRemote.connectionState {
            return message == TVRemoteError.localNetworkDenied.localizedDescription
        }
        return false
    }

    // MARK: - Columna izquierda: Mando y Trackpad

    private var leftRemoteColumn: some View {
        MetricCard(
            title: "Mando",
            systemImage: "dpad.fill",
            accent: .cyan,
            trailingText: tvRemote.liveStatus.volumeLevel.map {
                tvRemote.liveStatus.isMuted == true ? "Mute" : "Vol \($0)"
            }
        ) {
            VStack(spacing: 12) {
                Picker("", selection: $surface) {
                    ForEach(TVNavigationSurface.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                if surface == .dpad {
                    TVDPadView(
                        size: 168,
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
                    .padding(.vertical, 4)
                } else {
                    TVTrackpadView { key in
                        tvRemote.sendKey(key)
                    }
                    .frame(height: 176)
                }

                // Sistema y encendido
                HStack(spacing: 8) {
                    TVRemoteIconButton(
                        systemImage: "power",
                        label: tvRemote.liveStatus.isPoweredOn == false ? "Encender" : "Encender / Apagar",
                        tint: tvRemote.liveStatus.isPoweredOn == true ? .green : .red,
                        size: .regular
                    ) {
                        tvRemote.sendPowerCommand()
                    }
                    TVRemoteIconButton(systemImage: "arrow.uturn.backward", label: "Atrás", size: .regular) {
                        tvRemote.sendKey(.back)
                    }
                    TVRemoteIconButton(systemImage: "house.fill", label: "Inicio", size: .regular) {
                        tvRemote.sendKey(.home)
                    }
                    TVRemoteIconButton(systemImage: "gearshape.fill", label: "Ajustes del TV", size: .regular) {
                        tvRemote.sendKey(.settings)
                    }
                }

                // Reproducción
                HStack(spacing: 8) {
                    TVRemoteIconButton(systemImage: "backward.fill", label: "Retroceder", size: .regular) {
                        tvRemote.sendKey(.mediaRewind)
                    }
                    TVRemoteIconButton(systemImage: "playpause.fill", label: "Reproducir / Pausar", size: .regular) {
                        tvRemote.sendKey(.mediaPlayPause)
                    }
                    TVRemoteIconButton(systemImage: "forward.fill", label: "Avanzar", size: .regular) {
                        tvRemote.sendKey(.mediaFastForward)
                    }
                    TVRemoteIconButton(systemImage: "stop.fill", label: "Detener", size: .regular) {
                        tvRemote.sendKey(.mediaStop)
                    }
                }

                // Volumen y canales
                HStack(spacing: 8) {
                    TVRemoteIconButton(systemImage: "speaker.minus.fill", label: "Bajar volumen", size: .regular) {
                        tvRemote.sendKey(.volumeDown)
                    }
                    TVRemoteIconButton(
                        systemImage: tvRemote.liveStatus.isMuted == true ? "speaker.slash.fill" : "speaker.wave.1.fill",
                        label: "Silenciar",
                        tint: tvRemote.liveStatus.isMuted == true ? .orange : nil,
                        size: .regular
                    ) {
                        tvRemote.sendKey(.volumeMute)
                    }
                    TVRemoteIconButton(systemImage: "speaker.plus.fill", label: "Subir volumen", size: .regular) {
                        tvRemote.sendKey(.volumeUp)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        tvRemote.sendKey(.channelDown)
                    } label: {
                        Label("CH −", systemImage: "chevron.down")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    Button {
                        tvRemote.sendKey(.channelUp)
                    } label: {
                        Label("CH +", systemImage: "chevron.up")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }

                Divider()

                // Entradas HDMI
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Entradas")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Selector") {
                            tvRemote.sendKey(.tvInput)
                        }
                        .controlSize(.mini)
                    }
                    HStack(spacing: 6) {
                        ForEach(1...4, id: \.self) { index in
                            let key: TVKeyCode = [.hdmi1, .hdmi2, .hdmi3, .hdmi4][index - 1]
                            Button("HDMI \(index)") {
                                tvRemote.sendKey(key)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Columna derecha: Teclado, IME y Apps

    private var rightInteractionColumn: some View {
        VStack(spacing: 14) {
            // Teclado físico del Mac
            MetricCard(
                title: "Teclado del Mac",
                systemImage: "keyboard",
                accent: .indigo,
                trailingText: keyboardControlEnabled ? "Activo" : "Pausado"
            ) {
                HStack(spacing: 10) {
                    Toggle("Usar flechas y atajos en esta pestaña", isOn: $keyboardControlEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.callout)
                    Spacer()
                }
                Text("↑↓←→ Navegar · ↩ OK · Esc/⌫ Atrás · Espacio Play/Pause · +/- Volumen · M Silenciar · H Inicio")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Escritura rápida (IME)
            MetricCard(
                title: "Escribir en el televisor (IME)",
                systemImage: "text.cursor",
                accent: tvRemote.liveStatus.imeActive ? .green : .blue,
                trailingText: tvRemote.liveStatus.imeActive ? "Campo abierto en TV" : nil
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(
                            tvRemote.liveStatus.imeLabel ?? "Escribe una búsqueda o texto para enviar al TV…",
                            text: $imeDraft
                        )
                        .textFieldStyle(.roundedBorder)
                        .focused($isIMEFieldFocused)
                        .onSubmit {
                            sendIMEText()
                        }

                        Button("Enviar") {
                            sendIMEText()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(!tvRemote.connectionState.isConnected || imeDraft.isEmpty)

                        Button {
                            imeDraft = ""
                            tvRemote.clearText()
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .controlSize(.small)
                        .disabled(!tvRemote.connectionState.isConnected)
                        .help("Borrar texto en el TV")
                    }

                    Text("Al abrir un buscador en YouTube u otra app del TV, el texto se inyecta directo vía Remote Protocol v2.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tvRemote.liveStatus.imeActive ? Color.green.opacity(0.6) : .clear, lineWidth: 1.5)
            )

            // Accesos directos de apps
            MetricCard(
                title: "Aplicaciones",
                systemImage: "square.grid.2x2.fill",
                accent: .purple,
                trailingText: tvRemote.liveStatus.currentAppDisplayName
            ) {
                let enabledApps = (tvRemote.selectedDevice?.apps ?? []).filter(\.isEnabled)
                VStack(alignment: .leading, spacing: 10) {
                    if enabledApps.isEmpty {
                        Text("No hay apps visibles. Activa presets o agrega una personalizada.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                            ForEach(enabledApps) { app in
                                Button {
                                    tvRemote.launchApp(app)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: app.symbolName)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Color(hex: app.accentHex))
                                        Text(app.name)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack {
                        Button {
                            showAppEditor = true
                        } label: {
                            Label("Gestionar / Agregar app", systemImage: "plus.circle")
                        }
                        .controlSize(.small)
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - Sheet editar dispositivo

    private var deviceSettingsSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Configuración del televisor")
                .font(.headline)

            HStack {
                Text("Nombre").frame(width: 90, alignment: .trailing)
                TextField("Ej. TCL C7L", text: $editName).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("Dirección IP").frame(width: 90, alignment: .trailing)
                TextField("Ej. 192.168.3.36", text: $editHost).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("MAC (WoL)").frame(width: 90, alignment: .trailing)
                TextField("Opcional, ej. AA:BB:CC:DD:EE:FF", text: $editMAC).textFieldStyle(.roundedBorder)
            }

            if let editDeviceError {
                Text(editDeviceError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.leading, 96)
            }

            HStack {
                Spacer()
                Button("Cancelar") { showDeviceSettings = false }
                    .keyboardShortcut(.cancelAction)
                Button("Guardar") {
                    guard var device = tvRemote.selectedDevice else { return }
                    let trimmedHost = editHost.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedName = editName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedMAC = editMAC.trimmingCharacters(in: .whitespacesAndNewlines)

                    if !trimmedMAC.isEmpty {
                        guard let normalizedMAC = WakeOnLANSender.normalizeMACAddress(trimmedMAC) else {
                            editDeviceError = TVRemoteError.invalidMACAddress(trimmedMAC).localizedDescription
                            return
                        }
                        device.macAddress = normalizedMAC
                    } else {
                        device.macAddress = nil
                    }

                    editDeviceError = nil
                    device.host = trimmedHost
                    device.name = trimmedName.isEmpty ? trimmedHost : trimmedName
                    tvRemote.updateDevice(device)
                    showDeviceSettings = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(editHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 6)
        }
        .padding(18)
        .frame(width: 420)
    }

    private func prepareEditDevice() {
        guard let device = tvRemote.selectedDevice else { return }
        editName = device.name
        editHost = device.host
        editMAC = device.macAddress ?? ""
        editDeviceError = nil
        showDeviceSettings = true
    }

    private func sendIMEText() {
        guard !imeDraft.isEmpty else { return }
        tvRemote.sendText(imeDraft)
    }

    // MARK: - Monitor de teclado físico del Mac

    private func syncKeyMonitorState() {
        keyMonitorState.shouldIntercept = keyboardControlEnabled && !isAnySheetOpen && !isIMEFieldFocused
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        let state = keyMonitorState
        let controller = tvRemote
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let shouldHandle = MainActor.assumeIsolated {
                guard state.shouldIntercept,
                    let hostWindow = state.hostWindow,
                    event.window === hostWindow,
                    hostWindow.isKeyWindow,
                    !(hostWindow.firstResponder is NSTextView),
                    !(hostWindow.firstResponder is NSTextField),
                    event.modifierFlags.intersection([.command, .control, .option]).isEmpty
                else {
                    return false
                }
                return true
            }
            guard shouldHandle else { return event }

            let mapped: TVKeyCode?
            switch event.keyCode {
            case 126: mapped = .dpadUp
            case 125: mapped = .dpadDown
            case 123: mapped = .dpadLeft
            case 124: mapped = .dpadRight
            case 36, 76: mapped = .dpadCenter
            case 53, 51: mapped = .back
            case 49: mapped = .mediaPlayPause
            case 69: mapped = .volumeUp
            case 78: mapped = .volumeDown
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "+", "=": mapped = .volumeUp
                case "-", "_": mapped = .volumeDown
                case "m": mapped = .volumeMute
                case "h": mapped = .home
                default: mapped = nil
                }
            }

            if let mapped {
                MainActor.assumeIsolated {
                    controller.sendKey(mapped)
                }
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
