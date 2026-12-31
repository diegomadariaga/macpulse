import AppKit
import SwiftUI
import MacPulseCore

enum TVNavigationSurface: String, CaseIterable, Identifiable {
    case dpad = "D-Pad"
    case trackpad = "Touch"

    var id: String { rawValue }
}

struct TVHDMIInput: Identifiable {
    let index: Int
    let key: TVKeyCode

    var id: Int { index }
    var label: String { "HDMI \(index)" }

    static let all: [TVHDMIInput] = [
        TVHDMIInput(index: 1, key: .hdmi1),
        TVHDMIInput(index: 2, key: .hdmi2),
        TVHDMIInput(index: 3, key: .hdmi3),
        TVHDMIInput(index: 4, key: .hdmi4)
    ]
}

struct TVDetailActions {
    let onAddTV: () -> Void
    let onEditDevice: () -> Void
    let onRepairDevice: () -> Void
    let onForgetDevice: () -> Void
    let onManageApps: () -> Void
    let onSendIMEText: () -> Void
    let onClearIMEText: () -> Void
}

extension TVRemoteController {
    var isPoweredOn: Bool { liveStatus.isPoweredOn == true }
    var isMuted: Bool { liveStatus.isMuted == true }
    var powerTint: Color { isPoweredOn ? .green : .red }
    var powerAccessibilityLabel: String {
        liveStatus.isPoweredOn == false ? "Encender" : "Encender / Apagar"
    }

    var volumeShortText: String? {
        guard let volume = liveStatus.volumeLevel else { return nil }
        return isMuted ? "Mute" : "Vol \(volume)"
    }

    var statusSummarySubtitle: String {
        var parts: [String] = []
        if let app = liveStatus.currentAppDisplayName {
            parts.append(app)
        }
        if let volumeText = volumeShortText {
            parts.append(volumeText)
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        if let model = selectedDevice?.model, !model.isEmpty {
            return model
        }
        return connectionState.statusLabel
    }

    var deviceInfoTooltip: String {
        guard let device = selectedDevice else { return "Sin televisor vinculado" }
        var lines: [String] = [device.name]
        if let model = device.model, !model.isEmpty {
            if let mfg = device.manufacturer, !mfg.isEmpty {
                lines.append("\(mfg) · \(model)")
            } else {
                lines.append(model)
            }
        }
        lines.append("Dirección: \(device.host):\(device.port)")
        if let mac = device.macAddress, !mac.isEmpty {
            lines.append("MAC: \(mac)")
        }
        return lines.joined(separator: "\n")
    }

    var enabledApps: [TVAppShortcut] {
        (selectedDevice?.apps ?? []).filter(\.isEnabled)
    }

    func isCurrentApp(_ app: TVAppShortcut) -> Bool {
        guard let currentApp = liveStatus.currentAppDisplayName else { return false }
        return currentApp.localizedCaseInsensitiveCompare(app.name) == .orderedSame
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r: Double
        let g: Double
        let b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b)
        } else {
            self = .accentColor
        }
    }
}

struct TVStatusDot: View {
    let state: TVConnectionState

    private var color: Color {
        switch state {
        case .connected: return .green
        case .connecting, .waking: return .orange
        case .disconnected: return .secondary.opacity(0.55)
        case .needsRepairing, .localNetworkDenied, .error: return .red
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .accessibilityLabel(state.statusLabel)
    }
}

struct TVConnectionPill: View {
    let state: TVConnectionState

    private var tint: Color {
        switch state {
        case .connected: return .green
        case .connecting, .waking: return .orange
        case .disconnected: return .secondary
        case .needsRepairing: return .orange
        case .localNetworkDenied, .error: return .red
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            TVStatusDot(state: state)
            Text(state.statusLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(state == .disconnected ? Color.secondary : tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            tint.opacity(state == .disconnected ? 0.10 : 0.14),
            in: Capsule()
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Estado: \(state.statusLabel)")
    }
}

struct TVDeviceOptionsMenu<MenuLabel: View>: View {
    @Bindable var tvRemote: TVRemoteController
    let onEditDevice: () -> Void
    let onRepairDevice: () -> Void
    let onForgetDevice: () -> Void
    @ViewBuilder let label: () -> MenuLabel

    var body: some View {
        Menu {
            if let device = tvRemote.selectedDevice {
                if let model = device.model, !model.isEmpty {
                    Text(
                        device.manufacturer.map { "\($0) · \(model)" } ?? model
                    )
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(device.host):\(device.port)", forType: .string)
                } label: {
                    Text("Dirección: \(device.host):\(device.port)")
                }
                Divider()
            }

            Menu {
                Picker("Tema del mando", selection: $tvRemote.theme) {
                    ForEach(TVRemoteTheme.allCases) { theme in
                        Label(theme.displayName, systemImage: theme.symbolName)
                            .tag(theme)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label("Tema: \(tvRemote.theme.displayName)", systemImage: "paintpalette")
            }

            Divider()

            Button("Editar IP / MAC…", action: onEditDevice)
            Button("Volver a vincular con PIN…", action: onRepairDevice)

            Divider()

            Button("Olvidar televisor", role: .destructive, action: onForgetDevice)
        } label: {
            label()
        }
    }
}

struct TVStatusAlertBanner: View {
    let tvRemote: TVRemoteController
    let onRepair: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            switch tvRemote.connectionState {
            case .needsRepairing(let msg):
                HStack(spacing: 10) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.orange)
                    Text(msg)
                        .font(.callout)
                    Spacer()
                    Button("Vincular ahora", action: onRepair)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
                )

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
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.25), lineWidth: 1)
                )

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
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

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
                    .accessibilityLabel("Descartar aviso")
                }
                .padding(10)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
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
}

struct TVPopoverErrorBanner: View {
    let tvRemote: TVRemoteController

    var body: some View {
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
                .accessibilityLabel("Descartar aviso")
            }
        }
    }
}

struct TVFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            widest = max(widest, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return CGSize(width: min(maxWidth, widest), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + lineSpacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

struct TVDevicePicker: View {
    @Bindable var tvRemote: TVRemoteController

    var body: some View {
        if tvRemote.devices.count > 1 {
            Picker("Televisor", selection: $tvRemote.selectedDeviceID) {
                ForEach(tvRemote.devices) { device in
                    Text(device.name).tag(Optional(device.id))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
        }
    }
}

struct TVDPadView: View {
    let size: CGFloat
    let onKey: (TVKeyCode) -> Void
    var onLongKeyStart: ((TVKeyCode) -> Void)? = nil
    var onLongKeyEnd: ((TVKeyCode) -> Void)? = nil

    private var centerSize: CGFloat { max(36, size * 0.36) }
    private var iconSize: CGFloat { max(12, size * 0.115) }

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.11), lineWidth: 1)
                )

            // Flechas cardinales
            VStack {
                dpadButton(.dpadUp, systemImage: "chevron.up", label: "Arriba")
                Spacer()
                dpadButton(.dpadDown, systemImage: "chevron.down", label: "Abajo")
            }
            .padding(size * 0.05)

            HStack {
                dpadButton(.dpadLeft, systemImage: "chevron.left", label: "Izquierda")
                Spacer()
                dpadButton(.dpadRight, systemImage: "chevron.right", label: "Derecha")
            }
            .padding(size * 0.05)

            // Botón central OK
            TVDPadPressableButton(
                key: .dpadCenter,
                label: "Seleccionar (OK)",
                onKey: onKey,
                onLongKeyStart: onLongKeyStart,
                onLongKeyEnd: onLongKeyEnd
            ) { isPressed in
                Text("OK")
                    .font(.system(size: max(11, size * 0.105), weight: .semibold))
                    .frame(width: centerSize, height: centerSize)
                    .background(Color.accentColor.opacity(isPressed ? 0.28 : 0.14), in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.accentColor.opacity(isPressed ? 0.55 : 0.32), lineWidth: 1)
                    )
            }
        }
        .frame(width: size, height: size)
    }

    private func dpadButton(_ key: TVKeyCode, systemImage: String, label: String) -> some View {
        TVDPadPressableButton(
            key: key,
            label: label,
            onKey: onKey,
            onLongKeyStart: onLongKeyStart,
            onLongKeyEnd: onLongKeyEnd
        ) { isPressed in
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(isPressed ? Color.accentColor : .primary.opacity(0.85))
                .frame(width: size * 0.27, height: size * 0.27)
                .background(isPressed ? Color.accentColor.opacity(0.12) : .clear, in: Circle())
                .contentShape(Circle())
        }
    }
}

struct TVDPadPressableButton<Label: View>: View {
    let key: TVKeyCode
    let label: String
    let onKey: (TVKeyCode) -> Void
    let onLongKeyStart: ((TVKeyCode) -> Void)?
    let onLongKeyEnd: ((TVKeyCode) -> Void)?
    @ViewBuilder let content: (Bool) -> Label

    @State private var isPressed = false
    @State private var didStartLong = false
    @State private var holdTask: Task<Void, Never>?

    init(
        key: TVKeyCode,
        label: String,
        onKey: @escaping (TVKeyCode) -> Void,
        onLongKeyStart: ((TVKeyCode) -> Void)? = nil,
        onLongKeyEnd: ((TVKeyCode) -> Void)? = nil,
        @ViewBuilder content: @escaping (Bool) -> Label
    ) {
        self.key = key
        self.label = label
        self.onKey = onKey
        self.onLongKeyStart = onLongKeyStart
        self.onLongKeyEnd = onLongKeyEnd
        self.content = content
    }

    var body: some View {
        content(isPressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        if let onLongKeyStart {
                            holdTask?.cancel()
                            holdTask = Task { @MainActor in
                                do {
                                    try await Task.sleep(for: .milliseconds(350))
                                } catch {
                                    return
                                }
                                didStartLong = true
                                onLongKeyStart(key)
                            }
                        }
                    }
                    .onEnded { _ in
                        holdTask?.cancel()
                        holdTask = nil
                        isPressed = false
                        if didStartLong {
                            didStartLong = false
                            onLongKeyEnd?(key)
                        } else {
                            onKey(key)
                        }
                    }
            )
            .onDisappear {
                holdTask?.cancel()
                holdTask = nil
                if didStartLong {
                    didStartLong = false
                    onLongKeyEnd?(key)
                }
                isPressed = false
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onKey(key)
            }
    }
}

struct TVTrackpadView: View {
    let onKey: (TVKeyCode) -> Void

    @State private var activeDirection: TVKeyCode?
    @State private var lastStepTranslation: CGSize = .zero
    @State private var didStepDuringDrag = false

    private let stepThreshold: CGFloat = 34

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            activeDirection != nil ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12),
                            lineWidth: 1
                        )
                )

            VStack(spacing: 6) {
                Image(systemName: "chevron.up")
                    .opacity(activeDirection == .dpadUp ? 1 : 0.28)
                    .foregroundStyle(activeDirection == .dpadUp ? Color.accentColor : .secondary)
                Spacer()
                HStack {
                    Image(systemName: "chevron.left")
                        .opacity(activeDirection == .dpadLeft ? 1 : 0.28)
                        .foregroundStyle(activeDirection == .dpadLeft ? Color.accentColor : .secondary)
                    Spacer()
                    VStack(spacing: 4) {
                        Image(systemName: "hand.point.up.left")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.75))
                        Text("Desliza para navegar\nClic = OK · Clic derecho = Atrás")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .opacity(activeDirection == .dpadRight ? 1 : 0.28)
                        .foregroundStyle(activeDirection == .dpadRight ? Color.accentColor : .secondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .opacity(activeDirection == .dpadDown ? 1 : 0.28)
                    .foregroundStyle(activeDirection == .dpadDown ? Color.accentColor : .secondary)
            }
            .padding(14)
            .font(.system(size: 12, weight: .bold))
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                        flashDirection(key)
                        onKey(key)
                    }
                }
                .onEnded { value in
                    if !didStepDuringDrag && hypot(value.translation.width, value.translation.height) < 12 {
                        flashDirection(.dpadCenter)
                        onKey(.dpadCenter)
                    }
                    lastStepTranslation = .zero
                    didStepDuringDrag = false
                }
        )
        .overlay(
            TVTrackpadRightClickOverlay {
                flashDirection(.back)
                onKey(.back)
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trackpad direccional del televisor")
        .accessibilityHint("Desliza para mover el foco en el televisor, haz clic para OK o clic derecho para Atrás")
    }

    private func flashDirection(_ key: TVKeyCode) {
        activeDirection = key
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            if activeDirection == key {
                activeDirection = nil
            }
        }
    }
}

struct TVTrackpadRightClickOverlay: NSViewRepresentable {
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> RightClickCatcherNSView {
        let view = RightClickCatcherNSView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherNSView, context: Context) {
        nsView.onRightClick = onRightClick
    }

    final class RightClickCatcherNSView: NSView {
        var onRightClick: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                event.type == .rightMouseDown || event.type == .rightMouseUp
            else {
                return nil
            }
            let localPoint = superview.map { convert(point, from: $0) } ?? point
            return bounds.contains(localPoint) ? self : nil
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick?()
        }
    }
}

struct TVRemoteIconButton: View {
    let systemImage: String
    let label: String
    var tint: Color?
    var prominent: Bool = false
    var size: ControlSize = .small
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size == .regular ? 13 : 11.5, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: size == .regular ? 28 : 22)
        }
        .modifier(TVButtonStyleModifier(prominent: prominent, tint: tint, controlSize: size))
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct TVButtonStyleModifier: ViewModifier {
    let prominent: Bool
    let tint: Color?
    let controlSize: ControlSize

    func body(content: Content) -> some View {
        if prominent {
            content
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .controlSize(controlSize)
        } else {
            content
                .buttonStyle(.bordered)
                .tint(tint)
                .controlSize(controlSize)
        }
    }
}

// MARK: - Monitor de teclado físico del Mac

@MainActor
private final class TVKeyMonitorState {
    var shouldIntercept: Bool = true
    var enableCommandAppShortcuts: Bool = false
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

struct TVKeyboardMonitorModifier: ViewModifier {
    let tvRemote: TVRemoteController
    let isEnabled: Bool
    let enableCommandAppShortcuts: Bool

    @State private var keyMonitor: Any?
    @State private var keyMonitorState = TVKeyMonitorState()

    func body(content: Content) -> some View {
        content
            .background(
                TVWindowAccessor { window in
                    keyMonitorState.hostWindow = window
                }
            )
            .onAppear {
                syncState()
                installMonitor()
            }
            .onDisappear {
                removeMonitor()
            }
            .onChange(of: isEnabled) { _, _ in syncState() }
            .onChange(of: enableCommandAppShortcuts) { _, _ in syncState() }
    }

    private func syncState() {
        keyMonitorState.shouldIntercept = isEnabled
        keyMonitorState.enableCommandAppShortcuts = enableCommandAppShortcuts
    }

    private func installMonitor() {
        removeMonitor()
        let state = keyMonitorState
        let controller = tvRemote
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let decision = MainActor.assumeIsolated { () -> (consume: Bool, key: TVKeyCode?, appIndex: Int?) in
                guard state.shouldIntercept,
                    let hostWindow = state.hostWindow,
                    event.window === hostWindow,
                    hostWindow.isKeyWindow,
                    !(hostWindow.firstResponder is NSTextView),
                    !(hostWindow.firstResponder is NSTextField)
                else {
                    return (false, nil, nil)
                }

                let modifiers = event.modifierFlags.intersection([.command, .control, .option])
                if state.enableCommandAppShortcuts, modifiers == .command {
                    switch event.charactersIgnoringModifiers {
                    case "1": return (true, nil, 0)
                    case "2": return (true, nil, 1)
                    case "3": return (true, nil, 2)
                    case "4": return (true, nil, 3)
                    default: return (false, nil, nil)
                    }
                }

                guard modifiers.isEmpty else {
                    return (false, nil, nil)
                }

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
                return (mapped != nil, mapped, nil)
            }

            if let appIndex = decision.appIndex {
                let launched = MainActor.assumeIsolated { () -> Bool in
                    let apps = controller.enabledApps
                    guard apps.indices.contains(appIndex) else { return false }
                    controller.launchApp(apps[appIndex])
                    return true
                }
                return launched ? nil : event
            }

            if decision.consume, let mapped = decision.key {
                MainActor.assumeIsolated {
                    controller.sendKey(mapped)
                }
                return nil
            }
            return event
        }
    }

    private func removeMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

extension View {
    func tvKeyboardMonitor(
        tvRemote: TVRemoteController,
        isEnabled: Bool,
        enableCommandAppShortcuts: Bool = false
    ) -> some View {
        modifier(
            TVKeyboardMonitorModifier(
                tvRemote: tvRemote,
                isEnabled: isEnabled,
                enableCommandAppShortcuts: enableCommandAppShortcuts
            )
        )
    }
}
