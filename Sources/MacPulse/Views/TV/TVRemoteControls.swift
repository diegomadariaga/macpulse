import AppKit
import SwiftUI
import MacPulseCore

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

private struct TVDPadPressableButton<Label: View>: View {
    let key: TVKeyCode
    let label: String
    let onKey: (TVKeyCode) -> Void
    let onLongKeyStart: ((TVKeyCode) -> Void)?
    let onLongKeyEnd: ((TVKeyCode) -> Void)?
    @ViewBuilder let content: (Bool) -> Label

    @State private var isPressed = false
    @State private var didStartLong = false
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        content(isPressed)
            .contentShape(Circle())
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

private struct TVTrackpadRightClickOverlay: NSViewRepresentable {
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
