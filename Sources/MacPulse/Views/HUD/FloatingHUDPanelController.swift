import AppKit
import SwiftUI
import MacPulseCore

@MainActor
final class FloatingHUDPanelController: NSObject, NSWindowDelegate {
    private enum DefaultsKey {
        static let originX = "macpulse.hud.originX"
        static let originY = "macpulse.hud.originY"
    }

    private let appState: AppState
    private let onOpenDetail: (DetailTab) -> Void
    private var panel: NSPanel?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    init(appState: AppState, onOpenDetail: @escaping (DetailTab) -> Void) {
        self.appState = appState
        self.onOpenDetail = onOpenDetail
        super.init()
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        if let existing = panel {
            existing.orderFrontRegardless()
            appState.isFloatingHUDVisible = true
            return
        }

        let contentRect = NSRect(x: 0, y: 0, width: 320, height: 108)
        let hudPanel = NSPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hudPanel.level = .floating
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hudPanel.isMovableByWindowBackground = true
        hudPanel.hidesOnDeactivate = false
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = true
        hudPanel.delegate = self

        let hudView = FloatingHUDView(
            appState: appState,
            onOpenDetail: { [weak self] tab in
                self?.onOpenDetail(tab)
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )
        let hostingController = NSHostingController(rootView: hudView)
        hostingController.sizingOptions = [.preferredContentSize]
        hudPanel.contentViewController = hostingController
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        if fitting.width > 0 && fitting.height > 0 {
            hudPanel.setContentSize(fitting)
        }

        positionPanel(hudPanel)
        panel = hudPanel
        hudPanel.orderFrontRegardless()
        appState.isFloatingHUDVisible = true
    }

    func hide() {
        if let existing = panel {
            savePosition(of: existing)
            existing.orderOut(nil)
            existing.contentViewController = nil
            panel = nil
        }
        appState.isFloatingHUDVisible = false
    }

    func windowDidMove(_ notification: Notification) {
        if let moved = notification.object as? NSPanel, moved == panel {
            savePosition(of: moved)
        }
    }

    private func positionPanel(_ panel: NSPanel) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.originX) != nil,
            defaults.object(forKey: DefaultsKey.originY) != nil
        {
            let x = defaults.double(forKey: DefaultsKey.originX)
            let y = defaults.double(forKey: DefaultsKey.originY)
            let candidate = NSPoint(x: x, y: y)
            let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(candidate) }
            if onAnyScreen {
                panel.setFrameOrigin(candidate)
                return
            }
        }
        if let frame = NSScreen.main?.visibleFrame {
            let origin = NSPoint(
                x: frame.maxX - panel.frame.width - 20,
                y: frame.maxY - panel.frame.height - 20
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
    }

    private func savePosition(of panel: NSPanel) {
        let defaults = UserDefaults.standard
        defaults.set(panel.frame.origin.x, forKey: DefaultsKey.originX)
        defaults.set(panel.frame.origin.y, forKey: DefaultsKey.originY)
    }
}

struct FloatingHUDView: View {
    @Bindable var appState: AppState
    let onOpenDetail: (DetailTab) -> Void
    let onClose: () -> Void

    var body: some View {
        let _ = appState.localizationRevision
        VStack(spacing: 8) {
            // Header bar (draggable)
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.tint)
                Text(L10n.tr("hud.title"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    onOpenDetail(.overview)
                } label: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("hud.open_detail"))

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("hud.close"))
            }

            // Compact live metrics grid
            HStack(spacing: 10) {
                HUDMetricPill(
                    label: "CPU",
                    value: Formatting.percent(appState.cpu.totalUsage),
                    accent: appState.cpu.totalUsage >= 90 ? .red : .indigo,
                    onTap: { onOpenDetail(.compute) }
                )
                HUDMetricPill(
                    label: "GPU",
                    value: Formatting.percent(appState.gpu.deviceUtilization),
                    accent: appState.gpu.deviceUtilization >= 90 ? .red : .purple,
                    onTap: { onOpenDetail(.compute) }
                )
                HUDMetricPill(
                    label: "RAM",
                    value: Formatting.percent(appState.memory.usagePercent),
                    accent: appState.memory.pressure == .critical ? .red : .teal,
                    onTap: { onOpenDetail(.memory) }
                )
                if let watts = appState.effectiveSystemPowerWatts {
                    HUDMetricPill(
                        label: "PWR",
                        value: Formatting.compactWatts(watts),
                        accent: .orange,
                        onTap: { onOpenDetail(.power) }
                    )
                }
            }

            // Network + Thermal footer
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.blue)
                    Text(Formatting.compactSpeed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                }
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.green)
                    Text(Formatting.compactSpeed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                if let temp = appState.powerThermal.socTemperatureC {
                    Text(Formatting.temperature(temp))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if appState.powerThermal.hasBattery {
                    HStack(spacing: 2) {
                        Image(systemName: appState.powerThermal.isCharging ? "bolt.fill" : "battery.75")
                            .font(.system(size: 9))
                            .foregroundStyle(appState.powerThermal.chargePercent <= 15 ? .red : .secondary)
                        Text(Formatting.percent(appState.powerThermal.chargePercent))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 316)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct HUDMetricPill: View {
    let label: String
    let value: String
    let accent: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 13.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
