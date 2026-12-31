import SwiftUI
import MacPulseCore

struct TVPairingSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var tvRemote: TVRemoteController
    let existingDevice: TVDeviceConfig?

    @State private var displayName: String = ""
    @State private var host: String = ""
    @State private var macAddress: String = ""
    @State private var bonjourServiceName: String?
    @State private var pairingCode: String = ""
    @State private var awaitingPIN = false
    @State private var serverReportedName: String?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showManualEntry: Bool

    init(tvRemote: TVRemoteController, existingDevice: TVDeviceConfig? = nil) {
        self.tvRemote = tvRemote
        self.existingDevice = existingDevice
        _displayName = State(initialValue: existingDevice?.name ?? "")
        _host = State(initialValue: existingDevice?.host ?? "")
        _macAddress = State(initialValue: existingDevice?.macAddress ?? "")
        _bonjourServiceName = State(initialValue: existingDevice?.bonjourServiceName)
        _showManualEntry = State(initialValue: existingDevice != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "tv.badge.wifi")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 1) {
                    Text(existingDevice == nil ? "Vincular televisor" : "Volver a vincular")
                        .font(.headline)
                    Text("Compatible con Android TV y Google TV (Remote Protocol v2, sin Depuración USB).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            if !awaitingPIN {
                connectionStepView
            } else {
                pinStepView
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            HStack {
                Button("Cancelar") {
                    tvRemote.cancelPairing()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if !awaitingPIN {
                    Button {
                        startPairing()
                    } label: {
                        if isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Mostrar código en TV")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Atrás") {
                        tvRemote.cancelPairing()
                        awaitingPIN = false
                        pairingCode = ""
                        errorMessage = nil
                    }
                    .disabled(isWorking)

                    Button {
                        submitPIN()
                    } label: {
                        if isWorking {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Confirmar vínculo")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || pairingCode.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear {
            if existingDevice == nil {
                tvRemote.startDiscovery()
            }
        }
        .onDisappear {
            tvRemote.stopDiscovery()
            tvRemote.cancelPairing()
        }
        .onChange(of: tvRemote.discoveredDevices) { _, devices in
            guard let serviceName = bonjourServiceName,
                host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                let resolvedHost = devices.first(where: { $0.serviceName == serviceName })?.host,
                !resolvedHost.isEmpty
            else {
                return
            }
            host = resolvedHost
        }
    }

    private var connectionStepView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if existingDevice == nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(
                            tvRemote.discoveredDevices.isEmpty
                                ? "Buscando en tu red local"
                                : "Encontrados en tu red local"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        Spacer()
                        if tvRemote.isDiscovering {
                            ProgressView().controlSize(.mini)
                        }
                    }

                    if tvRemote.localNetworkDeniedDuringDiscovery {
                        Text(
                            "Permiso de Red local denegado. Actívalo en Ajustes del Sistema → Privacidad y seguridad → Red local → MacPulse o usa Conexión manual."
                        )
                        .font(.caption)
                        .foregroundStyle(.red)
                    } else if tvRemote.discoveredDevices.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Buscando televisores Android TV / Google TV…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(tvRemote.discoveredDevices) { device in
                                    let isSelected = bonjourServiceName == device.serviceName
                                    Button {
                                        displayName = device.displayName
                                        bonjourServiceName = device.serviceName
                                        if let resolvedHost = device.host {
                                            host = resolvedHost
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: "tv")
                                                .foregroundStyle(.cyan)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(device.displayName)
                                                    .font(.callout.weight(.medium))
                                                Text(device.host ?? "Resolviendo dirección…")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .monospacedDigit()
                                            }
                                            Spacer()
                                            if isSelected {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            isSelected
                                                ? Color.accentColor.opacity(0.14)
                                                : Color.primary.opacity(0.045),
                                            in: RoundedRectangle(cornerRadius: 8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 160)
                    }

                    HStack {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showManualEntry.toggle()
                            }
                        } label: {
                            Label(
                                showManualEntry ? "Ocultar conexión manual" : "Conexión manual",
                                systemImage: showManualEntry ? "chevron.up" : "keyboard"
                            )
                            .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }

            if showManualEntry || existingDevice != nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Nombre")
                            .frame(width: 90, alignment: .trailing)
                            .font(.callout)
                        TextField("Ej. TCL C7L", text: $displayName)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Text("Dirección IP")
                            .frame(width: 90, alignment: .trailing)
                            .font(.callout)
                        TextField("Ej. 192.168.3.36", text: $host)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Text("MAC (WoL)")
                            .frame(width: 90, alignment: .trailing)
                            .font(.callout)
                        TextField("Opcional, ej. AA:BB:CC:DD:EE:FF", text: $macAddress)
                            .textFieldStyle(.roundedBorder)
                    }
                    Text("La dirección MAC es opcional y permite despertar el televisor desde reposo profundo (STR) con Wake-on-LAN.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 96)
                }
            }
        }
    }

    private var pinStepView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "Mira la pantalla de \(serverReportedName ?? (displayName.isEmpty ? host : displayName)) e ingresa el código hexadecimal de 6 caracteres que aparece en el televisor."
            )
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                TextField("A1B2C3", text: $pairingCode)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 170)
                    .onChange(of: pairingCode) { _, newValue in
                        let filtered = String(
                            newValue
                                .uppercased()
                                .filter { "0123456789ABCDEF".contains($0) }
                                .prefix(6)
                        )
                        if filtered != newValue {
                            pairingCode = filtered
                        }
                    }
                Spacer()
            }
            .padding(.vertical, 6)
        }
    }

    private func startPairing() {
        isWorking = true
        errorMessage = nil
        let targetHost = host
        let targetName = displayName
        let targetMAC = macAddress
        let serviceName = bonjourServiceName

        Task { @MainActor in
            do {
                let serverName = try await tvRemote.startPairing(
                    host: targetHost,
                    bonjourServiceName: serviceName,
                    displayName: targetName,
                    macAddress: targetMAC
                )
                serverReportedName = serverName
                if displayName.isEmpty, let serverName, !serverName.isEmpty {
                    displayName = serverName
                }
                awaitingPIN = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func submitPIN() {
        isWorking = true
        errorMessage = nil
        let code = pairingCode

        Task { @MainActor in
            do {
                try await tvRemote.submitPairingCode(code, existingDeviceID: existingDevice?.id)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
