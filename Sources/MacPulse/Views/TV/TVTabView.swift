import SwiftUI
import MacPulseCore

struct TVTabView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @FocusState private var isIMEFieldFocused: Bool

    private var isAnySheetOpen: Bool {
        showPairingSheet || repairDevice != nil || showAppEditor || showDeviceSettings
    }

    private var detailActions: TVDetailActions {
        TVDetailActions(
            onAddTV: { showPairingSheet = true },
            onEditDevice: prepareEditDevice,
            onRepairDevice: { repairDevice = tvRemote.selectedDevice },
            onForgetDevice: {
                if let id = tvRemote.selectedDevice?.id {
                    tvRemote.removeDevice(id: id)
                }
            },
            onManageApps: { showAppEditor = true },
            onSendIMEText: sendIMEText,
            onClearIMEText: clearIMEText
        )
    }

    var body: some View {
        Group {
            if tvRemote.devices.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    emptyHeaderBar
                    emptyStateView
                }
            } else {
                themedDetailView
                    .id(tvRemote.theme)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: tvRemote.theme)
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
        .tvKeyboardMonitor(
            tvRemote: tvRemote,
            isEnabled: keyboardControlEnabled && !isAnySheetOpen && !isIMEFieldFocused,
            enableCommandAppShortcuts: tvRemote.theme == .minimalPro
        )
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

    @ViewBuilder
    private var themedDetailView: some View {
        switch tvRemote.theme {
        case .siriTactile, .controlCenter, .bentoMedia, .minimalPro:
            // Fallback temporal a Siri Remote Táctil para .controlCenter, .bentoMedia y .minimalPro hasta Fases 2–4.
            SiriTactileDetailView(
                tvRemote: tvRemote,
                surface: $surface,
                keyboardControlEnabled: $keyboardControlEnabled,
                imeDraft: $imeDraft,
                isIMEFieldFocused: $isIMEFieldFocused,
                actions: detailActions
            )
        }
    }

    // MARK: - Estado sin televisor vinculado

    private var emptyHeaderBar: some View {
        HStack(spacing: 10) {
            Text("Control de TV")
                .font(.title2.weight(.semibold))
            Spacer()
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

    private func clearIMEText() {
        imeDraft = ""
        tvRemote.clearText()
    }
}
