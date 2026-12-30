import Foundation
import Network
import Security

/// Sesión TLS de control remoto de Android TV Remote v2 (puerto 6466).
/// Maneja handshake `remote_configure` / `remote_set_active`, ping/pong keepalive,
/// inyección de teclas, estado en vivo (encendido, app, volumen) e IME bidireccional.
public final class TVRemoteSession: @unchecked Sendable {
    public enum Event: Sendable {
        case connected
        case disconnected(Error?)
        case needsRepairing(String)
        case localNetworkDenied
        case statusUpdated(TVLiveStatus)
    }

    private final class VerifyState: @unchecked Sendable {
        private let lock = NSLock()
        private var mismatch = false

        var isMismatch: Bool {
            lock.lock()
            defer { lock.unlock() }
            return mismatch
        }

        func markMismatch() {
            lock.lock()
            mismatch = true
            lock.unlock()
        }
    }

    private let identityStore: TVClientIdentityStore
    private let queue = DispatchQueue(label: "com.macpulse.tv.session", qos: .userInitiated)
    private let lock = NSLock()

    private struct PendingCommand {
        let data: Data
        let enqueuedAt: Date
    }

    private static let maxPendingCommands = 16
    private static let pendingCommandTTL: TimeInterval = 4.0

    private var connection: NWConnection?
    private var framer = TVMessageFramer()
    private var activeFeatures: TVRemoteFeature = .defaultClientFeatures
    private var status: TVLiveStatus = .empty
    private var imeCounter: Int32 = 0
    private var imeFieldCounter: Int32 = 0
    private var pendingCommands: [PendingCommand] = []
    private var handshakeCompleted = false
    private var idleWatchdog: DispatchWorkItem?
    private var onEvent: (@Sendable (Event) -> Void)?

    public init(identityStore: TVClientIdentityStore = TVClientIdentityStore()) {
        self.identityStore = identityStore
    }

    deinit {
        disconnect()
    }

    public func connect(
        host: String,
        port: Int = 6466,
        expectedFingerprint: String?,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        disconnect()

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            onEvent(.disconnected(TVRemoteError.invalidAddress("\(host):\(port)")))
            return
        }

        let loaded: TVClientIdentityStore.LoadedIdentity
        do {
            loaded = try identityStore.loadOrCreateIdentity()
        } catch {
            onEvent(.disconnected(error))
            return
        }

        let expectedFP = expectedFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let verifyState = VerifyState()
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, loaded.secIdentity)
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { _, trust, verifyComplete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate]
                if let expected = expectedFP, !expected.isEmpty {
                    guard let leaf = chain?.first else {
                        verifyState.markMismatch()
                        verifyComplete(false)
                        return
                    }
                    let der = SecCertificateCopyData(leaf) as Data
                    let fp = TVClientIdentityStore.certificateSHA256Hex(der)
                    if expected.lowercased() != fp.lowercased() {
                        verifyState.markMismatch()
                        verifyComplete(false)
                        return
                    }
                }
                verifyComplete(true)
            },
            queue
        )

        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        let conn = NWConnection(host: NWEndpoint.Host(trimmedHost), port: nwPort, using: parameters)

        lock.lock()
        self.handshakeCompleted = false
        self.activeFeatures = .defaultClientFeatures
        self.status = .empty
        self.imeCounter = 0
        self.imeFieldCounter = 0
        self.pendingCommands.removeAll()
        self.framer.reset()
        self.onEvent = onEvent
        self.connection = conn
        lock.unlock()

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.resetIdleWatchdog()
                self.receiveLoop(conn)
            case .waiting(let error):
                if verifyState.isMismatch {
                    self.emitAndClose(.needsRepairing(TVRemoteError.certificateFingerprintMismatch.localizedDescription), for: conn)
                } else if TVDiscoveryService.isLocalNetworkPolicyDenied(error) {
                    self.emitAndClose(.localNetworkDenied, for: conn)
                }
            case .failed(let error):
                self.lock.lock()
                let wasReady = self.handshakeCompleted
                self.lock.unlock()

                if verifyState.isMismatch {
                    self.emitAndClose(.needsRepairing(TVRemoteError.certificateFingerprintMismatch.localizedDescription), for: conn)
                } else if TVDiscoveryService.isLocalNetworkPolicyDenied(error) {
                    self.emitAndClose(.localNetworkDenied, for: conn)
                } else if Self.isTLSAuthRejection(error) && !wasReady {
                    self.emitAndClose(
                        .needsRepairing("El televisor rechazó el certificado. Vuelve a vincularlo con el código en pantalla."),
                        for: conn
                    )
                } else {
                    self.emitAndClose(.disconnected(TVRemoteError.connectionClosed(error.localizedDescription)), for: conn)
                }
            case .cancelled:
                break
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    public func disconnect() {
        lock.lock()
        let conn = connection
        let watchdog = idleWatchdog
        connection = nil
        idleWatchdog = nil
        onEvent = nil
        handshakeCompleted = false
        pendingCommands.removeAll()
        framer.reset()
        lock.unlock()

        watchdog?.cancel()
        conn?.cancel()
    }

    public func sendKey(_ keyCode: TVKeyCode, direction: TVKeyDirection = .short) {
        send(TVRemoteMessageCodec.encodeKeyInject(keyCode: keyCode, direction: direction))
    }

    public func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        let (imeCtr, fieldCtr, existingLen) = lock.withLock {
            let currentLen = Int32(status.imeText.utf16.count)
            status.imeText = text
            return (imeCounter, imeFieldCounter, currentLen)
        }
        send(TVRemoteMessageCodec.encodeImeBatchEdit(imeCounter: imeCtr, fieldCounter: fieldCtr, text: text, start: 0, end: existingLen))
    }

    public func clearText() {
        let (imeCtr, fieldCtr, existingLen) = lock.withLock {
            let currentLen = Int32(status.imeText.utf16.count)
            status.imeText = ""
            return (imeCounter, imeFieldCounter, currentLen)
        }
        send(TVRemoteMessageCodec.encodeImeBatchEdit(imeCounter: imeCtr, fieldCounter: fieldCtr, text: "", start: 0, end: existingLen))
    }

    public func launchApp(uri: String) {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        send(TVRemoteMessageCodec.encodeAppLinkLaunch(trimmed))
    }

    // MARK: - Internos

    private func send(_ data: Data) {
        let readyConn: NWConnection? = lock.withLock {
            guard let conn = connection else { return nil }
            guard handshakeCompleted else {
                if pendingCommands.count >= Self.maxPendingCommands {
                    pendingCommands.removeFirst()
                }
                pendingCommands.append(PendingCommand(data: data, enqueuedAt: Date()))
                return nil
            }
            return conn
        }
        guard let readyConn else { return }
        resetIdleWatchdog()
        readyConn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else { return }

            if let data = content, !data.isEmpty {
                self.resetIdleWatchdog()
                do {
                    let messages = try self.lock.withLock {
                        try self.framer.append(data)
                    }
                    for raw in messages {
                        self.handleMessage(raw, for: conn)
                    }
                } catch {
                    self.emitAndClose(.disconnected(error), for: conn)
                    return
                }
            }

            if let error {
                self.lock.lock()
                let wasReady = self.handshakeCompleted
                self.lock.unlock()
                if !wasReady && Self.isTLSAuthRejection(error) {
                    self.emitAndClose(.needsRepairing("El televisor rechazó el certificado. Vuelve a vincularlo."), for: conn)
                } else {
                    self.emitAndClose(.disconnected(TVRemoteError.connectionClosed(error.localizedDescription)), for: conn)
                }
                return
            }

            if isComplete {
                self.lock.lock()
                let wasReady = self.handshakeCompleted
                self.lock.unlock()
                if !wasReady {
                    self.emitAndClose(
                        .needsRepairing("El televisor cerró la conexión durante el arranque. Verifica si necesita volver a vincularse."),
                        for: conn
                    )
                } else {
                    self.emitAndClose(.disconnected(TVRemoteError.connectionClosed("El televisor cerró la conexión.")), for: conn)
                }
                return
            }

            self.lock.lock()
            let stillActive = self.connection === conn
            self.lock.unlock()
            if stillActive {
                self.receiveLoop(conn)
            }
        }
    }

    private func handleMessage(_ raw: Data, for conn: NWConnection) {
        guard let message = try? TVRemoteMessageCodec.decode(from: raw) else { return }

        var eventToEmit: Event?
        var reply: Data?

        lock.lock()
        guard connection === conn else {
            lock.unlock()
            return
        }

        switch message {
        case .configure(let supportedRaw, let info):
            let supported = TVRemoteFeature(rawValue: supportedRaw)
            let negotiated = activeFeatures.intersection(supported)
            activeFeatures = negotiated.isEmpty ? activeFeatures : negotiated
            status.deviceManufacturer = info.vendor.isEmpty ? status.deviceManufacturer : info.vendor
            status.deviceModel = info.model.isEmpty ? status.deviceModel : info.model
            status.deviceSoftwareVersion = info.appVersion.isEmpty ? status.deviceSoftwareVersion : info.appVersion
            reply = TVRemoteMessageCodec.encodeConfigure(features: activeFeatures)
            eventToEmit = .statusUpdated(status)

        case .setActive:
            reply = TVRemoteMessageCodec.encodeSetActive(activeFeatures)

        case .start(let isPoweredOn):
            let firstReady = !handshakeCompleted
            handshakeCompleted = true
            status.isPoweredOn = isPoweredOn
            if !isPoweredOn {
                status.imeActive = false
            }
            let currentStatus = status
            let handler = onEvent
            let queuedToFlush: [Data]
            if firstReady {
                let cutoff = Date().addingTimeInterval(-Self.pendingCommandTTL)
                queuedToFlush = pendingCommands.compactMap { $0.enqueuedAt >= cutoff ? $0.data : nil }
                pendingCommands.removeAll()
            } else {
                queuedToFlush = []
            }
            lock.unlock()
            if firstReady {
                handler?(.connected)
            }
            handler?(.statusUpdated(currentStatus))
            if !queuedToFlush.isEmpty {
                resetIdleWatchdog()
                for payload in queuedToFlush {
                    conn.send(content: payload, completion: .contentProcessed { _ in })
                }
            }
            return

        case .pingRequest(let val1):
            reply = TVRemoteMessageCodec.encodePingResponse(val1: val1)

        case .setVolumeLevel(let level, let maxVol, let muted):
            status.volumeLevel = level
            status.volumeMax = maxVol > 0 ? maxVol : status.volumeMax
            status.isMuted = muted
            eventToEmit = .statusUpdated(status)

        case .imeKeyInject(let pkg, _, let newImeCounter, let textField):
            if !pkg.isEmpty && pkg != status.currentAppPackage {
                status.currentAppPackage = pkg
                status.imeActive = false
                status.imeText = ""
                status.imeLabel = nil
            }
            imeCounter = newImeCounter
            if let textField {
                imeFieldCounter = textField.counterField
                status.imeText = textField.value
                status.imeLabel = textField.label.isEmpty ? nil : textField.label
            } else {
                status.imeActive = false
            }
            eventToEmit = .statusUpdated(status)

        case .imeShowRequest(let textField):
            status.imeActive = true
            if let textField {
                imeFieldCounter = textField.counterField
                status.imeText = textField.value
                status.imeLabel = textField.label.isEmpty ? nil : textField.label
            }
            eventToEmit = .statusUpdated(status)

        case .imeBatchEdit(let newImeCounter, let newFieldCounter):
            if newImeCounter != 0 { imeCounter = newImeCounter }
            if newFieldCounter != 0 { imeFieldCounter = newFieldCounter }

        case .error, .unknown:
            break
        }

        let handler = onEvent
        lock.unlock()

        if let reply {
            conn.send(content: reply, completion: .contentProcessed { _ in })
        }
        if let eventToEmit {
            handler?(eventToEmit)
        }
    }

    private func resetIdleWatchdog() {
        lock.lock()
        idleWatchdog?.cancel()
        guard let conn = connection else {
            idleWatchdog = nil
            lock.unlock()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.emitAndClose(.disconnected(TVRemoteError.connectionClosed("Tiempo de espera agotado (sin respuesta del TV).")), for: conn)
        }
        idleWatchdog = work
        lock.unlock()
        // Android TV envía pings cada ~5 s; 20 s sin tráfico indica que el TV entró en reposo o se desconectó.
        queue.asyncAfter(deadline: .now() + .seconds(20), execute: work)
    }

    private func emitAndClose(_ event: Event, for conn: NWConnection) {
        lock.lock()
        guard connection === conn else {
            lock.unlock()
            return
        }
        let handler = onEvent
        let watchdog = idleWatchdog
        connection = nil
        idleWatchdog = nil
        onEvent = nil
        handshakeCompleted = false
        pendingCommands.removeAll()
        framer.reset()
        lock.unlock()

        watchdog?.cancel()
        conn.cancel()
        handler?(event)
    }

    private static func isTLSAuthRejection(_ error: NWError) -> Bool {
        if case .tls(let osStatus) = error {
            // errSSLPeerBadCert (-9842), errSSLPeerCertUnknown (-9829), errSSLXCertChainInvalid (-9807), errSSLPeerAccessDenied (-9837)
            return osStatus == -9842 || osStatus == -9829 || osStatus == -9837 || osStatus == -9846 || osStatus == -9847
        }
        return false
    }
}
