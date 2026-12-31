import Foundation
import Observation

@MainActor
@Observable
public final class TVRemoteController {
    public enum DefaultsKey {
        public static let isEnabled = "macpulse.tv.enabled"
        public static let theme = "macpulse.tv.theme"
        public static let devices = "macpulse.tv.devices"
        public static let selectedDeviceID = "macpulse.tv.selectedDeviceID"
    }

    public var theme: TVRemoteTheme {
        didSet {
            guard theme != oldValue else { return }
            defaults.set(theme.rawValue, forKey: DefaultsKey.theme)
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: DefaultsKey.isEnabled)
            if isEnabled {
                if isExpandedUIActive && !isSystemSuspended {
                    connectIfNeeded()
                }
            } else {
                stopDiscovery()
                cancelPairing()
                disconnectNow()
            }
        }
    }

    public private(set) var devices: [TVDeviceConfig] = []
    public var selectedDeviceID: UUID? {
        didSet {
            guard selectedDeviceID != oldValue else { return }
            if let id = selectedDeviceID {
                defaults.set(id.uuidString, forKey: DefaultsKey.selectedDeviceID)
            } else {
                defaults.removeObject(forKey: DefaultsKey.selectedDeviceID)
            }
            liveStatus = .empty
            if isEnabled && isExpandedUIActive && !isSystemSuspended {
                disconnectNow(resetState: true)
                connectIfNeeded()
            }
        }
    }

    public private(set) var connectionState: TVConnectionState = .disconnected
    public private(set) var liveStatus: TVLiveStatus = .empty
    public private(set) var discoveredDevices: [TVDiscoveredDevice] = []
    public private(set) var isDiscovering: Bool = false
    public private(set) var localNetworkDeniedDuringDiscovery: Bool = false
    public private(set) var isSessionOpen: Bool = false
    public private(set) var lastActionError: String?

    public var selectedDevice: TVDeviceConfig? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
            return match
        }
        return devices.first
    }

    public var hasGracePeriodTask: Bool {
        gracePeriodTask != nil
    }

    public let gracePeriodSeconds: TimeInterval

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let identityStore: TVClientIdentityStore
    @ObservationIgnored private let discoveryService = TVDiscoveryService()
    @ObservationIgnored private let session: TVRemoteSession
    @ObservationIgnored private let pairingClient: TVPairingClient

    @ObservationIgnored private var isExpandedUIActive = false
    @ObservationIgnored private var isSystemSuspended = false
    @ObservationIgnored private var gracePeriodTask: Task<Void, Never>?
    @ObservationIgnored private var wakeRetryTask: Task<Void, Never>?
    @ObservationIgnored private var bonjourFallbackAttempted = false

    public init(
        defaults: UserDefaults = .standard,
        identityStore: TVClientIdentityStore = TVClientIdentityStore(),
        gracePeriodSeconds: TimeInterval = 45.0
    ) {
        self.defaults = defaults
        self.identityStore = identityStore
        self.gracePeriodSeconds = gracePeriodSeconds
        self.session = TVRemoteSession(identityStore: identityStore)
        self.pairingClient = TVPairingClient(identityStore: identityStore)
        if defaults.object(forKey: DefaultsKey.isEnabled) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: DefaultsKey.isEnabled)
        }
        if let rawTheme = defaults.string(forKey: DefaultsKey.theme),
            let savedTheme = TVRemoteTheme(rawValue: rawTheme)
        {
            self.theme = savedTheme
        } else {
            self.theme = .default
        }
        self.devices = Self.loadDevices(from: defaults)
        if let rawID = defaults.string(forKey: DefaultsKey.selectedDeviceID),
            let id = UUID(uuidString: rawID),
            devices.contains(where: { $0.id == id })
        {
            self.selectedDeviceID = id
        } else {
            self.selectedDeviceID = devices.first?.id
        }
    }

    deinit {
        gracePeriodTask?.cancel()
        wakeRetryTask?.cancel()
    }

    // MARK: - Ciclo de vida (ahorro en reposo)

    public func setExpandedUIActive(_ active: Bool) {
        guard isExpandedUIActive != active else { return }
        isExpandedUIActive = active

        guard isEnabled else { return }
        if active {
            gracePeriodTask?.cancel()
            gracePeriodTask = nil
            if !isSystemSuspended {
                connectIfNeeded()
            }
        } else {
            scheduleGracePeriodDisconnect()
        }
    }

    public func setSystemSuspended(_ suspended: Bool) {
        guard isSystemSuspended != suspended else { return }
        isSystemSuspended = suspended

        if suspended {
            stopDiscovery()
            disconnectNow()
            identityStore.invalidateCachedIdentity()
        } else if isEnabled && isExpandedUIActive {
            connectIfNeeded()
        }
    }

    public func stop() {
        stopDiscovery()
        cancelPairing()
        disconnectNow()
        identityStore.invalidateCachedIdentity()
    }

    public func clearActionError() {
        lastActionError = nil
    }

    private func scheduleGracePeriodDisconnect() {
        gracePeriodTask?.cancel()
        guard isSessionOpen || connectionState.isBusy else {
            gracePeriodTask = nil
            return
        }
        let delay = gracePeriodSeconds
        gracePeriodTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0.01, delay) * 1_000_000_000))
            } catch {
                return
            }
            guard let self, !self.isExpandedUIActive else { return }
            self.disconnectNow()
        }
    }

    // MARK: - Conexión

    public func connectIfNeeded() {
        guard isEnabled, !isSystemSuspended else { return }
        guard selectedDevice != nil else {
            connectionState = .disconnected
            return
        }
        guard !connectionState.isConnected, !connectionState.isBusy else { return }
        if case .needsRepairing = connectionState { return }
        connectNow()
    }

    public func reconnect() {
        guard isEnabled, !isSystemSuspended, selectedDevice != nil else { return }
        bonjourFallbackAttempted = false
        lastActionError = nil
        disconnectNow(resetState: true)
        connectNow()
    }

    public func disconnectNow(resetState: Bool = true) {
        gracePeriodTask?.cancel()
        gracePeriodTask = nil
        wakeRetryTask?.cancel()
        wakeRetryTask = nil
        session.disconnect()
        isSessionOpen = false
        if resetState {
            connectionState = .disconnected
            liveStatus = .empty
        }
    }

    private func connectNow(preserveWakingState: Bool = false) {
        guard let device = selectedDevice else { return }
        lastActionError = nil
        if !preserveWakingState {
            connectionState = .connecting
        }
        isSessionOpen = true

        let targetID = device.id
        session.connect(
            host: device.host,
            port: device.port,
            expectedFingerprint: device.serverCertFingerprint
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self, self.selectedDevice?.id == targetID else { return }
                self.handleSessionEvent(event, for: targetID)
            }
        }
    }

    private func handleSessionEvent(_ event: TVRemoteSession.Event, for deviceID: UUID) {
        switch event {
        case .connected:
            bonjourFallbackAttempted = false
            wakeRetryTask?.cancel()
            wakeRetryTask = nil
            connectionState = .connected
            lastActionError = nil

        case .statusUpdated(let updated):
            liveStatus = updated
            if let index = devices.firstIndex(where: { $0.id == deviceID }) {
                var changed = false
                if let mfg = updated.deviceManufacturer, devices[index].manufacturer != mfg {
                    devices[index].manufacturer = mfg
                    changed = true
                }
                if let model = updated.deviceModel, devices[index].model != model {
                    devices[index].model = model
                    changed = true
                }
                if changed {
                    saveDevices()
                }
            }

        case .needsRepairing(let message):
            isSessionOpen = false
            connectionState = .needsRepairing(message)

        case .localNetworkDenied:
            isSessionOpen = false
            connectionState = .localNetworkDenied

        case .disconnected(let error):
            isSessionOpen = false
            if wakeRetryTask != nil {
                // Mantener .waking mientras el flujo de Wake-on-LAN siga reintentando.
                connectionState = .waking
                return
            }
            if let error {
                // Si cambió la IP por DHCP y tenemos nombre de servicio Bonjour, re-resolver una vez.
                if !bonjourFallbackAttempted,
                    isExpandedUIActive,
                    !isSystemSuspended,
                    let device = devices.first(where: { $0.id == deviceID }),
                    let serviceName = device.bonjourServiceName,
                    !serviceName.isEmpty
                {
                    bonjourFallbackAttempted = true
                    Task { @MainActor [weak self] in
                        await self?.attemptBonjourReResolve(deviceID: deviceID, serviceName: serviceName, fallbackError: error)
                    }
                    return
                }
                connectionState = .error(error.localizedDescription)
            } else {
                connectionState = .disconnected
            }
        }
    }

    private func attemptBonjourReResolve(deviceID: UUID, serviceName: String, fallbackError: Error) async {
        guard let resolved = await discoveryService.resolveServiceOnce(named: serviceName) else {
            connectionState = .error(fallbackError.localizedDescription)
            return
        }
        guard let index = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        if devices[index].host != resolved.host || devices[index].port != resolved.port {
            devices[index].host = resolved.host
            devices[index].port = resolved.port
            saveDevices()
            if isExpandedUIActive && !isSystemSuspended && selectedDevice?.id == deviceID {
                connectNow()
                return
            }
        }
        connectionState = .error(fallbackError.localizedDescription)
    }

    // MARK: - Descubrimiento Bonjour

    public func startDiscovery() {
        guard isEnabled else { return }
        localNetworkDeniedDuringDiscovery = false
        isDiscovering = true
        discoveryService.start(
            onUpdate: { [weak self] devices in
                Task { @MainActor [weak self] in
                    self?.discoveredDevices = devices
                }
            },
            onLocalNetworkDenied: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.localNetworkDeniedDuringDiscovery = true
                    self?.isDiscovering = false
                }
            }
        )
    }

    public func stopDiscovery() {
        discoveryService.stop()
        isDiscovering = false
    }

    // MARK: - Vinculación (Pairing)

    public struct PendingPairing: Sendable {
        public let host: String
        public let port: Int
        public let bonjourServiceName: String?
        public let displayName: String
        public let macAddress: String?
        public let serverName: String?
        public let serverCertFingerprint: String
    }

    @ObservationIgnored private var pendingPairing: PendingPairing?

    public func startPairing(
        host: String,
        port: Int = 6466,
        pairingPort: Int = 6467,
        bonjourServiceName: String? = nil,
        displayName: String,
        macAddress: String? = nil
    ) async throws -> String? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw TVRemoteError.invalidAddress(host)
        }
        let normalizedMAC: String?
        if let mac = macAddress?.trimmingCharacters(in: .whitespacesAndNewlines), !mac.isEmpty {
            guard let norm = WakeOnLANSender.normalizeMACAddress(mac) else {
                throw TVRemoteError.invalidMACAddress(mac)
            }
            normalizedMAC = norm
        } else {
            normalizedMAC = nil
        }

        let result = try await pairingClient.startPairing(host: trimmedHost, port: pairingPort)
        pendingPairing = PendingPairing(
            host: trimmedHost,
            port: port,
            bonjourServiceName: bonjourServiceName,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            macAddress: normalizedMAC,
            serverName: result.serverName,
            serverCertFingerprint: result.serverCertFingerprint
        )
        return result.serverName
    }

    @discardableResult
    public func submitPairingCode(_ code: String, existingDeviceID: UUID? = nil) async throws -> TVDeviceConfig {
        guard let pending = pendingPairing else {
            throw TVRemoteError.connectionClosed("No hay una vinculación en curso.")
        }
        let fingerprint = try await pairingClient.submitPairingCode(code)
        pendingPairing = nil

        let resolvedName =
            pending.displayName.isEmpty
            ? (pending.serverName?.isEmpty == false ? pending.serverName! : pending.host)
            : pending.displayName

        let saved: TVDeviceConfig
        if let existingID = existingDeviceID, let idx = devices.firstIndex(where: { $0.id == existingID }) {
            devices[idx].name = resolvedName
            devices[idx].host = pending.host
            devices[idx].port = pending.port
            devices[idx].bonjourServiceName = pending.bonjourServiceName ?? devices[idx].bonjourServiceName
            devices[idx].macAddress = pending.macAddress ?? devices[idx].macAddress
            devices[idx].serverCertFingerprint = fingerprint.isEmpty ? pending.serverCertFingerprint : fingerprint
            saved = devices[idx]
        } else if let idx = devices.firstIndex(where: { $0.host == pending.host }) {
            devices[idx].name = resolvedName
            devices[idx].port = pending.port
            devices[idx].bonjourServiceName = pending.bonjourServiceName ?? devices[idx].bonjourServiceName
            devices[idx].macAddress = pending.macAddress ?? devices[idx].macAddress
            devices[idx].serverCertFingerprint = fingerprint.isEmpty ? pending.serverCertFingerprint : fingerprint
            saved = devices[idx]
        } else {
            let newDevice = TVDeviceConfig(
                name: resolvedName,
                host: pending.host,
                port: pending.port,
                bonjourServiceName: pending.bonjourServiceName,
                macAddress: pending.macAddress,
                serverCertFingerprint: fingerprint.isEmpty ? pending.serverCertFingerprint : fingerprint
            )
            devices.append(newDevice)
            saved = newDevice
        }

        saveDevices()
        selectedDeviceID = saved.id
        disconnectNow(resetState: true)
        if isExpandedUIActive && !isSystemSuspended {
            connectNow()
        }
        return saved
    }

    public func cancelPairing() {
        pendingPairing = nil
        pairingClient.cancel()
    }

    // MARK: - Comandos remotos y Wake-on-LAN

    public func sendPowerCommand() {
        guard isEnabled, let device = selectedDevice else { return }
        lastActionError = nil

        if connectionState.isConnected {
            session.sendKey(.power, direction: .short)
            return
        }

        if let mac = device.macAddress, !mac.isEmpty {
            wakeDeviceWithWOL(device, mac: mac)
        } else {
            reconnect()
        }
    }

    private func wakeDeviceWithWOL(_ device: TVDeviceConfig, mac: String) {
        guard isExpandedUIActive, !isSystemSuspended else { return }

        wakeRetryTask?.cancel()
        wakeRetryTask = nil
        session.disconnect()
        isSessionOpen = false
        lastActionError = nil
        connectionState = .waking

        do {
            try WakeOnLANSender.send(macAddress: mac, targetHostIPv4: device.host)
        } catch {
            lastActionError = error.localizedDescription
            if (error as? TVRemoteError) == .localNetworkDenied {
                connectionState = .localNetworkDenied
            } else {
                connectionState = .error(error.localizedDescription)
            }
            return
        }

        wakeRetryTask = Task { @MainActor [weak self] in
            let delays: [TimeInterval] = [1.5, 3.0, 5.0]
            for delay in delays {
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    return
                }
                guard let self,
                    !Task.isCancelled,
                    self.isEnabled,
                    self.isExpandedUIActive,
                    !self.isSystemSuspended,
                    self.selectedDevice?.id == device.id
                else {
                    return
                }
                if self.connectionState.isConnected {
                    self.wakeRetryTask = nil
                    return
                }
                if !self.isSessionOpen {
                    self.connectNow(preserveWakingState: true)
                }
            }
            guard let self,
                !Task.isCancelled,
                self.selectedDevice?.id == device.id
            else {
                return
            }
            self.wakeRetryTask = nil
            if !self.connectionState.isConnected && !self.isSessionOpen {
                self.connectionState = .error("El televisor no respondió tras enviar Wake-on-LAN.")
            }
        }
    }

    public func sendKey(_ key: TVKeyCode) {
        guard isEnabled else { return }
        if !connectionState.isConnected {
            connectIfNeeded()
        }
        session.sendKey(key, direction: .short)
    }

    public func sendLongKeyStart(_ key: TVKeyCode) {
        guard isEnabled, connectionState.isConnected else { return }
        session.sendKey(key, direction: .startLong)
    }

    public func sendLongKeyEnd(_ key: TVKeyCode) {
        guard isEnabled, connectionState.isConnected else { return }
        session.sendKey(key, direction: .endLong)
    }

    public func sendText(_ text: String) {
        guard isEnabled, connectionState.isConnected, !text.isEmpty else { return }
        session.sendText(text)
    }

    public func clearText() {
        guard isEnabled, connectionState.isConnected else { return }
        session.clearText()
    }

    public func launchApp(_ shortcut: TVAppShortcut) {
        guard isEnabled else { return }
        if !connectionState.isConnected {
            connectIfNeeded()
        }
        session.launchApp(uri: shortcut.uri)
    }

    // MARK: - Gestión de dispositivos y accesos directos

    public func updateDevice(_ updated: TVDeviceConfig) {
        guard let idx = devices.firstIndex(where: { $0.id == updated.id }) else { return }
        let hostChanged = devices[idx].host != updated.host || devices[idx].port != updated.port
        devices[idx] = updated
        saveDevices()
        if hostChanged && selectedDevice?.id == updated.id && isEnabled && isExpandedUIActive {
            reconnect()
        }
    }

    public func removeDevice(id: UUID) {
        devices.removeAll { $0.id == id }
        saveDevices()
        if selectedDeviceID == id {
            selectedDeviceID = devices.first?.id
        }
        if devices.isEmpty {
            disconnectNow(resetState: true)
        }
    }

    public func toggleAppShortcut(id: String) {
        guard let idx = selectedDeviceIndex() else { return }
        guard let appIdx = devices[idx].apps.firstIndex(where: { $0.id == id }) else { return }
        devices[idx].apps[appIdx].isEnabled.toggle()
        saveDevices()
    }

    public func addCustomAppShortcut(name: String, uri: String, symbolName: String = "app.fill", accentHex: String = "#0A84FF") {
        guard let idx = selectedDeviceIndex() else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURI = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedURI.isEmpty else { return }
        devices[idx].apps.append(
            TVAppShortcut(
                name: trimmedName,
                uri: trimmedURI,
                symbolName: symbolName,
                accentHex: accentHex,
                isEnabled: true,
                isCustom: true
            )
        )
        saveDevices()
    }

    public func updateAppShortcut(_ shortcut: TVAppShortcut) {
        guard let idx = selectedDeviceIndex() else { return }
        guard let appIdx = devices[idx].apps.firstIndex(where: { $0.id == shortcut.id }) else { return }
        devices[idx].apps[appIdx] = shortcut
        saveDevices()
    }

    public func removeAppShortcut(id: String) {
        guard let idx = selectedDeviceIndex() else { return }
        devices[idx].apps.removeAll { $0.id == id }
        saveDevices()
    }

    public func moveAppShortcuts(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard let idx = selectedDeviceIndex() else { return }
        let items = source.sorted(by: >).map { devices[idx].apps.remove(at: $0) }.reversed()
        let adjustedOffset = min(
            max(0, destination - source.filter { $0 < destination }.count),
            devices[idx].apps.count
        )
        devices[idx].apps.insert(contentsOf: items, at: adjustedOffset)
        saveDevices()
    }

    private func selectedDeviceIndex() -> Int? {
        if let id = selectedDeviceID, let idx = devices.firstIndex(where: { $0.id == id }) {
            return idx
        }
        return devices.isEmpty ? nil : 0
    }

    // MARK: - Persistencia

    private static func loadDevices(from defaults: UserDefaults) -> [TVDeviceConfig] {
        guard let data = defaults.data(forKey: DefaultsKey.devices),
            let decoded = try? JSONDecoder().decode([TVDeviceConfig].self, from: data)
        else {
            return []
        }
        return decoded
    }

    private func saveDevices() {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: DefaultsKey.devices)
        }
    }
}
