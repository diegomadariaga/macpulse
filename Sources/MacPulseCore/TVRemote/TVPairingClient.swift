import Foundation
import Network
import Security

/// Cliente del protocolo de emparejamiento Polo (TLS puerto 6467) de Android TV Remote v2.
public final class TVPairingClient: @unchecked Sendable {
    public struct PairingStartResult: Sendable {
        public let serverName: String?
        public let serverCertFingerprint: String
    }

    private let identityStore: TVClientIdentityStore
    private let queue = DispatchQueue(label: "com.macpulse.tv.pairing", qos: .userInitiated)
    private let lock = NSLock()

    private var connection: NWConnection?
    private var framer = TVMessageFramer()
    private var clientIdentity: TVClientIdentityStore.LoadedIdentity?
    private var serverCertDER: Data?
    private var serverName: String?
    private var pendingStartContinuation: CheckedContinuation<PairingStartResult, Error>?
    private var pendingFinishContinuation: CheckedContinuation<String, Error>?
    private var startTimeoutWork: DispatchWorkItem?
    private var finishTimeoutWork: DispatchWorkItem?

    public init(identityStore: TVClientIdentityStore = TVClientIdentityStore()) {
        self.identityStore = identityStore
    }

    deinit {
        cancel()
    }

    public func startPairing(host: String, port: Int = 6467, clientName: String = "MacPulse") async throws -> PairingStartResult {
        cancel()

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw TVRemoteError.invalidAddress(host)
        }
        guard (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw TVRemoteError.invalidAddress("\(host):\(port)")
        }

        let loaded = try identityStore.loadOrCreateIdentity()
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, loaded.secIdentity)
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { [weak self] _, trust, verifyComplete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                if let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate],
                    let leaf = chain.first
                {
                    let der = SecCertificateCopyData(leaf) as Data
                    self?.setServerCertDER(der)
                }
                // TOFU: Android TV usa certificados autofirmados; la autenticidad se prueba con el PIN SHA-256.
                verifyComplete(true)
            },
            queue
        )

        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        let conn = NWConnection(host: NWEndpoint.Host(trimmedHost), port: nwPort, using: parameters)

        lock.withLock {
            self.clientIdentity = loaded
            self.serverCertDER = nil
            self.serverName = nil
            self.framer.reset()
            self.connection = conn
        }

        return try await withCheckedThrowingContinuation { continuation in
            let timeout = DispatchWorkItem { [weak self] in
                self?.failPending(with: TVRemoteError.timeout("El televisor no respondió al iniciar la vinculación en el puerto \(port)."))
            }
            lock.withLock {
                pendingStartContinuation = continuation
                startTimeoutWork = timeout
            }
            queue.asyncAfter(deadline: .now() + .seconds(12), execute: timeout)

            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.send(TVPairingMessage.encodePairingRequest(clientName: clientName))
                    self.receiveLoop(conn)
                case .waiting(let error):
                    if TVDiscoveryService.isLocalNetworkPolicyDenied(error) {
                        self.failPending(with: TVRemoteError.localNetworkDenied)
                    }
                case .failed(let error):
                    if TVDiscoveryService.isLocalNetworkPolicyDenied(error) {
                        self.failPending(with: TVRemoteError.localNetworkDenied)
                    } else {
                        self.failPending(
                            with: TVRemoteError.connectionClosed("No se pudo conectar para vincular: \(error.localizedDescription)"))
                    }
                case .cancelled:
                    self.failPending(with: TVRemoteError.connectionClosed("Vinculación cancelada."))
                default:
                    break
                }
            }

            conn.start(queue: queue)
        }
    }

    public func submitPairingCode(_ code: String) async throws -> String {
        let snapshot = lock.withLock {
            (identity: clientIdentity, certDER: serverCertDER, hasConnection: connection != nil)
        }

        guard let identity = snapshot.identity, let certDER = snapshot.certDER, snapshot.hasConnection else {
            throw TVRemoteError.connectionClosed("No hay una sesión de vinculación activa.")
        }

        let serverNumbers = try TVClientIdentityStore.extractRSAPublicNumbers(fromCertificateDER: certDER)
        let secretHash = try TVClientIdentityStore.computePairingSecret(
            clientModulus: identity.rsaModulus,
            clientExponent: identity.rsaExponent,
            serverModulus: serverNumbers.modulus,
            serverExponent: serverNumbers.exponent,
            pairingCodeHex: code
        )

        return try await withCheckedThrowingContinuation { continuation in
            let timeout = DispatchWorkItem { [weak self] in
                self?.failPending(with: TVRemoteError.timeout("El televisor no confirmó el código a tiempo."))
            }
            lock.withLock {
                pendingFinishContinuation = continuation
                finishTimeoutWork = timeout
            }
            queue.asyncAfter(deadline: .now() + .seconds(10), execute: timeout)

            send(TVPairingMessage.encodeSecret(secretHash))
        }
    }

    public func cancel() {
        lock.lock()
        let conn = connection
        let startCont = pendingStartContinuation
        let finishCont = pendingFinishContinuation
        let startWork = startTimeoutWork
        let finishWork = finishTimeoutWork
        connection = nil
        pendingStartContinuation = nil
        pendingFinishContinuation = nil
        startTimeoutWork = nil
        finishTimeoutWork = nil
        clientIdentity = nil
        serverCertDER = nil
        framer.reset()
        lock.unlock()

        startWork?.cancel()
        finishWork?.cancel()
        conn?.cancel()
        startCont?.resume(throwing: CancellationError())
        finishCont?.resume(throwing: CancellationError())
    }

    private func setServerCertDER(_ der: Data) {
        lock.lock()
        serverCertDER = der
        lock.unlock()
    }

    private func send(_ data: Data) {
        lock.lock()
        let conn = connection
        lock.unlock()
        conn?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receiveLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else { return }

            if let data = content, !data.isEmpty {
                do {
                    let messages = try self.lock.withLock {
                        try self.framer.append(data)
                    }
                    for raw in messages {
                        self.handleMessage(raw)
                    }
                } catch {
                    self.failPending(with: error)
                    return
                }
            }

            if let error {
                self.failPending(with: TVRemoteError.connectionClosed("Conexión cerrada: \(error.localizedDescription)"))
                return
            }
            if isComplete {
                self.failPending(with: TVRemoteError.connectionClosed("El televisor cerró la sesión de vinculación."))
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

    private func handleMessage(_ raw: Data) {
        let message: TVPairingMessage
        do {
            message = try TVPairingMessage.decode(from: raw)
        } catch {
            failPending(with: error)
            return
        }

        guard message.status == TVPairingStatus.ok.rawValue else {
            if message.status == TVPairingStatus.badSecret.rawValue {
                failPending(with: TVRemoteError.pairingHashMismatch)
            } else {
                failPending(with: TVRemoteError.pairingRejected(Int(message.status)))
            }
            return
        }

        switch message.payload {
        case .pairingRequestAck(let name):
            lock.lock()
            serverName = name
            lock.unlock()
            send(TVPairingMessage.encodeOptions(symbolLength: 6))

        case .options:
            send(TVPairingMessage.encodeConfiguration(symbolLength: 6))

        case .configurationAck:
            lock.lock()
            let cont = pendingStartContinuation
            let work = startTimeoutWork
            let name = serverName
            let certDER = serverCertDER
            pendingStartContinuation = nil
            startTimeoutWork = nil
            lock.unlock()

            work?.cancel()
            if let cont {
                if let certDER {
                    let fp = TVClientIdentityStore.certificateSHA256Hex(certDER)
                    cont.resume(returning: PairingStartResult(serverName: name, serverCertFingerprint: fp))
                } else {
                    cont.resume(throwing: TVRemoteError.protocolError("No se recibió el certificado TLS del televisor."))
                }
            }

        case .secretAck:
            lock.lock()
            let cont = pendingFinishContinuation
            let work = finishTimeoutWork
            let certDER = serverCertDER
            let conn = connection
            pendingFinishContinuation = nil
            finishTimeoutWork = nil
            connection = nil
            lock.unlock()

            work?.cancel()
            conn?.cancel()

            if let cont {
                let fp = certDER.map { TVClientIdentityStore.certificateSHA256Hex($0) } ?? ""
                cont.resume(returning: fp)
            }

        case .unknown:
            failPending(with: TVRemoteError.protocolError("Mensaje de vinculación no reconocido."))
        }
    }

    private func failPending(with error: Error) {
        lock.lock()
        let conn = connection
        let startCont = pendingStartContinuation
        let finishCont = pendingFinishContinuation
        let startWork = startTimeoutWork
        let finishWork = finishTimeoutWork
        connection = nil
        pendingStartContinuation = nil
        pendingFinishContinuation = nil
        startTimeoutWork = nil
        finishTimeoutWork = nil
        framer.reset()
        lock.unlock()

        startWork?.cancel()
        finishWork?.cancel()
        conn?.cancel()

        startCont?.resume(throwing: error)
        finishCont?.resume(throwing: error)
    }
}
