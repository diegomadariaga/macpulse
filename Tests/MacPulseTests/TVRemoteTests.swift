import CryptoKit
import Foundation
import Network
import Security
import XCTest
@testable import MacPulseCore

final class TVRemoteTests: XCTestCase {
    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "com.macpulse.tests.tv.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    // MARK: - Protobuf y framing

    func testProtobufVarintAndMessageFramerHandlesFragmentedAndConcatenatedStreams() throws {
        let msg1 = TVRemoteMessageCodec.encodeKeyInject(keyCode: .dpadUp, direction: .short)
        let msg2 = TVRemoteMessageCodec.encodeAppLinkLaunch("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let msg3 = TVRemoteMessageCodec.encodePingResponse(val1: 42)

        let combined = msg1 + msg2 + msg3
        var framer = TVMessageFramer()
        var decoded: [Data] = []

        // Entregar en fragmentos pequeños para simular stream TCP fragmentado
        var offset = 0
        let chunkSizes = [1, 2, 1, 5, 3, 10, 7]
        var step = 0
        while offset < combined.count {
            let size = chunkSizes[step % chunkSizes.count]
            let end = min(offset + size, combined.count)
            decoded.append(contentsOf: try framer.append(Data(combined[offset..<end])))
            offset = end
            step += 1
        }

        XCTAssertEqual(decoded.count, 3)

        let f1 = try TVProtobufReader.parseFields(from: decoded[0])
        XCTAssertEqual(f1.first?.number, 10)
        let k1 = try TVProtobufReader.parseFields(from: f1.first!.bytesValue!)
        XCTAssertEqual(k1.first(where: { $0.number == 1 })?.int32Value, TVKeyCode.dpadUp.rawValue)
        XCTAssertEqual(k1.first(where: { $0.number == 2 })?.int32Value, TVKeyDirection.short.rawValue)

        let f2 = try TVProtobufReader.parseFields(from: decoded[1])
        XCTAssertEqual(f2.first?.number, 90)
        let a2 = try TVProtobufReader.parseFields(from: f2.first!.bytesValue!)
        XCTAssertEqual(a2.first(where: { $0.number == 1 })?.stringValue, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

        let f3 = try TVProtobufReader.parseFields(from: decoded[2])
        XCTAssertEqual(f3.first?.number, 9)
        let p3 = try TVProtobufReader.parseFields(from: f3.first!.bytesValue!)
        XCTAssertEqual(p3.first(where: { $0.number == 1 })?.int32Value, 42)
    }

    func testPairingMessageEncodeAndDecodeRoundTrip() throws {
        var reqFramer = TVMessageFramer()
        let reqFramed = TVPairingMessage.encodePairingRequest(serviceName: "atvremote", clientName: "MacPulse")
        let reqRaw = try reqFramer.append(reqFramed)
        XCTAssertEqual(reqRaw.count, 1)

        let outer = try TVProtobufReader.parseFields(from: reqRaw[0])
        XCTAssertEqual(outer.first(where: { $0.number == 1 })?.uint32Value, 2)
        XCTAssertEqual(outer.first(where: { $0.number == 2 })?.uint32Value, 200)

        var serverWriter = TVProtobufWriter()
        serverWriter.writeUInt32(fieldNumber: 1, value: 2)
        serverWriter.writeUInt32(fieldNumber: 2, value: 200)
        serverWriter.writeMessage(fieldNumber: 11) { ack in
            ack.writeString(fieldNumber: 1, value: "TCL C7L")
        }
        let decodedAck = try TVPairingMessage.decode(from: serverWriter.data)
        XCTAssertEqual(decodedAck.status, 200)
        XCTAssertEqual(decodedAck.payload, .pairingRequestAck(serverName: "TCL C7L"))
    }

    func testRemoteMessageDecodeLiveStateAndIME() throws {
        // remote_start (encendido)
        var startW = TVProtobufWriter()
        startW.writeMessage(fieldNumber: 40) { $0.writeBool(fieldNumber: 1, value: true) }
        XCTAssertEqual(try TVRemoteMessageCodec.decode(from: startW.data), .start(isPoweredOn: true))

        // remote_set_volume_level
        var volW = TVProtobufWriter()
        volW.writeMessage(fieldNumber: 50) { v in
            v.writeUInt32(fieldNumber: 6, value: 100)
            v.writeUInt32(fieldNumber: 7, value: 24)
            v.writeBool(fieldNumber: 8, value: true)
        }
        XCTAssertEqual(try TVRemoteMessageCodec.decode(from: volW.data), .setVolumeLevel(level: 24, max: 100, muted: true))

        // remote_ime_show_request
        var imeW = TVProtobufWriter()
        imeW.writeMessage(fieldNumber: 22) { req in
            req.writeMessage(fieldNumber: 2) { tf in
                tf.writeInt32(fieldNumber: 1, value: 7)
                tf.writeString(fieldNumber: 2, value: "hola")
                tf.writeString(fieldNumber: 6, value: "Buscar en YouTube")
            }
        }
        let decodedIME = try TVRemoteMessageCodec.decode(from: imeW.data)
        XCTAssertEqual(
            decodedIME,
            .imeShowRequest(
                textField: TVRemoteTextFieldStatus(
                    counterField: 7,
                    value: "hola",
                    start: 0,
                    end: 0,
                    label: "Buscar en YouTube"
                )
            )
        )

        // encodeImeBatchEdit round-trip
        var batchFramer = TVMessageFramer()
        let batchRaw = try batchFramer.append(
            TVRemoteMessageCodec.encodeImeBatchEdit(imeCounter: 3, fieldCounter: 7, text: "tcl c7l")
        )
        let batchOuter = try TVProtobufReader.parseFields(from: batchRaw[0])
        XCTAssertEqual(batchOuter.first?.number, 21)
        let batchFields = try TVProtobufReader.parseFields(from: batchOuter.first!.bytesValue!)
        XCTAssertEqual(batchFields.first(where: { $0.number == 1 })?.int32Value, 3)
        XCTAssertEqual(batchFields.first(where: { $0.number == 2 })?.int32Value, 7)
    }

    // MARK: - Identidad TLS X.509 DER y secreto Polo

    func testSelfSignedIdentityAndEphemeralSecIdentityCreation() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-id-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let loaded = try store.loadOrCreateIdentity()

        XCTAssertNotNil(SecCertificateCreateWithData(nil, loaded.certificateDER as CFData))
        XCTAssertEqual(loaded.rsaModulus.count, 256) // 2048-bit RSA modulus
        XCTAssertFalse(loaded.rsaExponent.isEmpty)

        // Recarga desde disco debe conservar exactamente el mismo certificado
        let reloadedStore = TVClientIdentityStore(directoryURL: tempDir)
        let reloaded = try reloadedStore.loadOrCreateIdentity()
        XCTAssertEqual(loaded.certificateDER, reloaded.certificateDER)
    }

    func testEphemeralSecIdentityCompletesRealMTLSHandshake() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-mtls-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let identity = try store.loadOrCreateIdentity()
        let queue = DispatchQueue(label: "com.macpulse.tests.mtls")

        let serverTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, identity.secIdentity)
        sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(
            serverTLS.securityProtocolOptions,
            { _, _, complete in
                complete(true)
            }, queue)

        let listener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
        let serverReady = expectation(description: "server mTLS ready")
        let clientReady = expectation(description: "client mTLS ready")
        let clientHolder = ConnectionHolder()

        listener.newConnectionHandler = { conn in
            conn.stateUpdateHandler = { state in
                if case .ready = state {
                    serverReady.fulfill()
                }
            }
            conn.start(queue: queue)
        }

        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port {
                let clientTLS = NWProtocolTLS.Options()
                sec_protocol_options_set_local_identity(clientTLS.securityProtocolOptions, identity.secIdentity)
                sec_protocol_options_set_verify_block(
                    clientTLS.securityProtocolOptions,
                    { _, _, complete in
                        complete(true)
                    }, queue)
                let client = NWConnection(
                    host: "127.0.0.1",
                    port: port,
                    using: NWParameters(tls: clientTLS, tcp: NWProtocolTCP.Options())
                )
                clientHolder.set(client)
                client.stateUpdateHandler = { cState in
                    if case .ready = cState {
                        clientReady.fulfill()
                    }
                }
                client.start(queue: queue)
            }
        }

        listener.start(queue: queue)
        wait(for: [serverReady, clientReady], timeout: 5.0)
        clientHolder.cancel()
        listener.cancel()
    }

    @available(macOS, deprecated: 10.10)
    func testEphemeralKeychainDisablesAutoLockAndRecoversWhenLockedOrDeleted() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-kc-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let first = try store.loadOrCreateIdentity()

        // 1. Auto-lock debe quedar desactivado (ni por tiempo ni al suspender)
        var settings = SecKeychainSettings(
            version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1),
            lockOnSleep: true,
            useLockInterval: true,
            lockInterval: 0
        )
        XCTAssertEqual(SecKeychainCopySettings(first.ephemeralKeychainRef, &settings), errSecSuccess)
        XCTAssertFalse(settings.lockOnSleep.boolValue)
        XCTAssertEqual(settings.lockInterval, UInt32(Int32.max))

        // 2. Si algo bloquea explícitamente el keychain efímero, loadOrCreateIdentity() debe desbloquearlo sin prompt
        XCTAssertEqual(SecKeychainLock(first.ephemeralKeychainRef), errSecSuccess)
        var lockedStatus: SecKeychainStatus = 0
        XCTAssertEqual(SecKeychainGetStatus(first.ephemeralKeychainRef, &lockedStatus), errSecSuccess)
        XCTAssertEqual(lockedStatus & UInt32(kSecUnlockStateStatus), 0)

        let unlockedAgain = try store.loadOrCreateIdentity()
        XCTAssertEqual(unlockedAgain.ephemeralKeychainPath, first.ephemeralKeychainPath)
        var unlockedStatus: SecKeychainStatus = 0
        XCTAssertEqual(SecKeychainGetStatus(unlockedAgain.ephemeralKeychainRef, &unlockedStatus), errSecSuccess)
        XCTAssertNotEqual(unlockedStatus & UInt32(kSecUnlockStateStatus), 0)

        // 3. Si el archivo efímero fue purgado de $TMPDIR, loadOrCreateIdentity() debe recrearlo limpiamente
        let oldPath = unlockedAgain.ephemeralKeychainPath
        try FileManager.default.removeItem(atPath: oldPath)
        let recreated = try store.loadOrCreateIdentity()
        XCTAssertNotEqual(recreated.ephemeralKeychainPath, oldPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recreated.ephemeralKeychainPath))
        XCTAssertEqual(recreated.certificateDER, first.certificateDER)

        // 4. La identidad recuperada debe completar un handshake mTLS real sin prompts
        let queue = DispatchQueue(label: "com.macpulse.tests.mtls.recovered")
        let serverTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, recreated.secIdentity)
        sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(serverTLS.securityProtocolOptions, { _, _, complete in complete(true) }, queue)

        let listener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
        let serverReady = expectation(description: "recovered server mTLS ready")
        let clientReady = expectation(description: "recovered client mTLS ready")
        let clientHolder = ConnectionHolder()

        listener.newConnectionHandler = { conn in
            conn.stateUpdateHandler = { state in
                if case .ready = state { serverReady.fulfill() }
            }
            conn.start(queue: queue)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port {
                let clientTLS = NWProtocolTLS.Options()
                sec_protocol_options_set_local_identity(clientTLS.securityProtocolOptions, recreated.secIdentity)
                sec_protocol_options_set_verify_block(clientTLS.securityProtocolOptions, { _, _, complete in complete(true) }, queue)
                let client = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: clientTLS, tcp: NWProtocolTCP.Options()))
                clientHolder.set(client)
                client.stateUpdateHandler = { cState in
                    if case .ready = cState { clientReady.fulfill() }
                }
                client.start(queue: queue)
            }
        }

        listener.start(queue: queue)
        wait(for: [serverReady, clientReady], timeout: 5.0)
        clientHolder.cancel()
        listener.cancel()
    }

    @available(macOS, deprecated: 10.10)
    func testEphemeralKeychainPrivateKeyHasPermissiveSigningACL() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-acl-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let loaded = try store.loadOrCreateIdentity()

        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecMatchSearchList as String: [loaded.ephemeralKeychainRef],
            kSecReturnRef as String: true
        ]
        var itemRef: CFTypeRef?
        let copyStatus = SecItemCopyMatching(query as CFDictionary, &itemRef)
        XCTAssertEqual(copyStatus, errSecSuccess)
        guard let itemRef else {
            return XCTFail("No se encontró la llave privada en el keychain efímero")
        }

        let keychainItem = itemRef as! SecKeychainItem
        var access: SecAccess?
        XCTAssertEqual(SecKeychainItemCopyAccess(keychainItem, &access), errSecSuccess)
        guard let access else {
            return XCTFail("SecKeychainItemCopyAccess devolvió nil")
        }

        var aclList: CFArray?
        XCTAssertEqual(SecAccessCopyACLList(access, &aclList), errSecSuccess)
        let acls = (aclList as? [SecACL]) ?? []
        var checkedSignACL = false
        for acl in acls {
            let auths = (SecACLCopyAuthorizations(acl) as? [String]) ?? []
            if auths.contains(kSecACLAuthorizationSign as String) {
                var appList: CFArray?
                var desc: CFString?
                var prompt: SecKeychainPromptSelector = []
                XCTAssertEqual(SecACLCopyContents(acl, &appList, &desc, &prompt), errSecSuccess)
                XCTAssertNil(appList, "La ACL de firma debe permitir acceso sin prompt (applicationList == nil)")
                XCTAssertEqual(prompt, [], "La ACL de firma no debe exigir confirmación del usuario")
                checkedSignACL = true
            }
        }
        XCTAssertTrue(checkedSignACL, "Debe existir una ACL con kSecACLAuthorizationSign")
    }

    func testCleanupOrphanedKeychainsRemovesDeadPIDsAndOldLegacyOnly() throws {
        let baseDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-orphan-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let fm = FileManager.default
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownDir = baseDir.appendingPathComponent("macpulse-tv-kc-\(currentPID)-own", isDirectory: true)
        let deadDir = baseDir.appendingPathComponent("macpulse-tv-kc-999999-dead", isDirectory: true)
        let oldLegacyDir = baseDir.appendingPathComponent("macpulse-tv-kc-OLDLEGACY", isDirectory: true)
        let recentLegacyDir = baseDir.appendingPathComponent("macpulse-tv-kc-RECENTLEGACY", isDirectory: true)
        let unrelatedDir = baseDir.appendingPathComponent("other-dir", isDirectory: true)

        for dir in [ownDir, deadDir, oldLegacyDir, recentLegacyDir, unrelatedDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let now = Date()
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-100_000)], ofItemAtPath: oldLegacyDir.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-60)], ofItemAtPath: recentLegacyDir.path)

        TVClientIdentityStore.cleanupOrphanedKeychains(in: baseDir, legacyMaxAge: 86_400, now: now)

        XCTAssertTrue(fm.fileExists(atPath: ownDir.path))
        XCTAssertFalse(fm.fileExists(atPath: deadDir.path))
        XCTAssertFalse(fm.fileExists(atPath: oldLegacyDir.path))
        XCTAssertTrue(fm.fileExists(atPath: recentLegacyDir.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelatedDir.path))
    }

    func testExistingIdentityLoadErrorDoesNotOverwriteCert() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-id-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let (validCert, _) = try TVClientIdentityStore.generateSelfSignedRSAIdentity(commonName: "MacPulse Test")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let certURL = tempDir.appendingPathComponent("client-cert.der")
        let keyURL = tempDir.appendingPathComponent("client-key.der")
        try validCert.write(to: certURL)
        try Data([0xDE, 0xAD, 0xBE, 0xEF]).write(to: keyURL)

        let store = TVClientIdentityStore(directoryURL: tempDir)
        XCTAssertThrowsError(try store.loadOrCreateIdentity())

        let persistedCert = try Data(contentsOf: certURL)
        XCTAssertEqual(persistedCert, validCert)
    }

    func testMalformedFrameDoesNotDeadlockSession() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-framer-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let identity = try store.loadOrCreateIdentity()
        let queue = DispatchQueue(label: "com.macpulse.tests.malformed")

        let serverTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, identity.secIdentity)
        sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(
            serverTLS.securityProtocolOptions,
            { _, _, complete in
                complete(true)
            }, queue)

        let listener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
        let disconnectedExp = expectation(description: "disconnected with protocolError without deadlock")
        let listenerReady = expectation(description: "listener ready")

        listener.newConnectionHandler = { conn in
            conn.stateUpdateHandler = { state in
                if case .ready = state {
                    conn.send(content: Data(repeating: 0xFF, count: 10), completion: .contentProcessed { _ in })
                }
            }
            conn.start(queue: queue)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                listenerReady.fulfill()
            }
        }
        listener.start(queue: queue)
        wait(for: [listenerReady], timeout: 5.0)
        guard let port = listener.port else {
            return XCTFail("Missing listener port")
        }

        let session = TVRemoteSession(identityStore: store)
        session.connect(host: "127.0.0.1", port: Int(port.rawValue), expectedFingerprint: nil) { event in
            if case .disconnected(let error) = event {
                if case .protocolError? = error as? TVRemoteError {
                    disconnectedExp.fulfill()
                }
            }
        }

        wait(for: [disconnectedExp], timeout: 5.0)
        session.disconnect()
        listener.cancel()
    }

    func testSessionRejectsCertificateFingerprintMismatch() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-pin-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let identity = try store.loadOrCreateIdentity()
        let queue = DispatchQueue(label: "com.macpulse.tests.pin")

        let serverTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, identity.secIdentity)
        sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(
            serverTLS.securityProtocolOptions,
            { _, _, complete in
                complete(true)
            }, queue)

        let listener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
        let listenerReady = expectation(description: "listener ready")
        let mismatchExp = expectation(description: "needsRepairing on fingerprint mismatch")

        listener.newConnectionHandler = { conn in
            conn.start(queue: queue)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                listenerReady.fulfill()
            }
        }
        listener.start(queue: queue)
        wait(for: [listenerReady], timeout: 5.0)
        guard let port = listener.port else {
            return XCTFail("Missing listener port")
        }

        let session = TVRemoteSession(identityStore: store)
        session.connect(
            host: "127.0.0.1",
            port: Int(port.rawValue),
            expectedFingerprint: String(repeating: "0", count: 64)
        ) { event in
            if case .needsRepairing = event {
                mismatchExp.fulfill()
            }
        }

        wait(for: [mismatchExp], timeout: 5.0)
        session.disconnect()
        listener.cancel()
    }

    func testSessionQueuesCommandsUntilHandshakeAndTracksIMEState() throws {
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("macpulse-tv-handshake-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TVClientIdentityStore(directoryURL: tempDir)
        let identity = try store.loadOrCreateIdentity()
        let queue = DispatchQueue(label: "com.macpulse.tests.handshake")
        let expectedFP = TVClientIdentityStore.certificateSHA256Hex(identity.certificateDER)

        let serverTLS = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(serverTLS.securityProtocolOptions, identity.secIdentity)
        sec_protocol_options_set_peer_authentication_required(serverTLS.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(
            serverTLS.securityProtocolOptions,
            { _, _, complete in
                complete(true)
            }, queue)

        let listener = try NWListener(using: NWParameters(tls: serverTLS, tcp: NWProtocolTCP.Options()), on: .any)
        let listenerReady = expectation(description: "listener ready")
        let connectedExp = expectation(description: "session connected")
        let queuedKeyOrderExp = expectation(description: "queued home key arrives after configure and setActive")
        let imeShownExp = expectation(description: "ime active true")
        let imeResetExp = expectation(description: "ime active reset on standby")
        let clearEditExp = expectation(description: "clearText sends replacement range 0..4")

        final class ServerState: @unchecked Sendable {
            private let lock = NSLock()
            var framer = TVMessageFramer()
            var receivedOrder: [Int] = []
            var sentIMEAndStandby = false
            var fulfilledKeyOrder = false
            var fulfilledClear = false
            var sawConnected = false
            var sawIMEActive = false
            var fulfilledIMEReset = false

            func appendFields(_ numbers: [Int]) -> [Int] {
                lock.withLock {
                    receivedOrder.append(contentsOf: numbers)
                    return receivedOrder
                }
            }

            func markIMEOnce() -> Bool {
                lock.withLock {
                    if sentIMEAndStandby { return false }
                    sentIMEAndStandby = true
                    return true
                }
            }

            func markKeyOrderOnce() -> Bool {
                lock.withLock {
                    if fulfilledKeyOrder { return false }
                    fulfilledKeyOrder = true
                    return true
                }
            }

            func markClearOnce() -> Bool {
                lock.withLock {
                    if fulfilledClear { return false }
                    fulfilledClear = true
                    return true
                }
            }

            static func makeServerConfigure() -> Data {
                var w = TVProtobufWriter()
                w.writeMessage(fieldNumber: 1) { cfg in
                    cfg.writeInt32(fieldNumber: 1, value: TVRemoteFeature.defaultClientFeatures.rawValue)
                    cfg.writeMessage(fieldNumber: 2) { info in
                        info.writeString(fieldNumber: 1, value: "G08")
                        info.writeString(fieldNumber: 2, value: "TCL")
                    }
                }
                return w.framed()
            }

            static func makeServerSetActive() -> Data {
                var w = TVProtobufWriter()
                w.writeMessage(fieldNumber: 2) { $0.writeInt32(fieldNumber: 1, value: 0) }
                return w.framed()
            }

            static func makeServerStart(_ poweredOn: Bool) -> Data {
                var w = TVProtobufWriter()
                w.writeMessage(fieldNumber: 40) { $0.writeBool(fieldNumber: 1, value: poweredOn) }
                return w.framed()
            }

            static func makeServerIMEShow() -> Data {
                var w = TVProtobufWriter()
                w.writeMessage(fieldNumber: 22) { req in
                    req.writeMessage(fieldNumber: 2) { tf in
                        tf.writeInt32(fieldNumber: 1, value: 5)
                        tf.writeString(fieldNumber: 2, value: "hola")
                        tf.writeString(fieldNumber: 6, value: "Buscar")
                    }
                }
                return w.framed()
            }

            static func makeServerIMEBatch(imeCounter: Int32, fieldCounter: Int32) -> Data {
                var w = TVProtobufWriter()
                w.writeMessage(fieldNumber: 21) { batch in
                    batch.writeInt32(fieldNumber: 1, value: imeCounter)
                    batch.writeInt32(fieldNumber: 2, value: fieldCounter)
                }
                return w.framed()
            }

            func readLoop(
                _ conn: NWConnection,
                queuedKeyOrderExp: XCTestExpectation,
                clearEditExp: XCTestExpectation
            ) {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                    guard let self else { return }
                    if let data, !data.isEmpty {
                        let messages = self.lock.withLock { (try? self.framer.append(data)) ?? [] }
                        for msg in messages {
                            let fields = (try? TVProtobufReader.parseFields(from: msg)) ?? []
                            guard let field = fields.first else { continue }
                            let order = self.appendFields([field.number])
                            if field.number == 1 {
                                conn.send(content: Self.makeServerSetActive(), completion: .contentProcessed { _ in })
                            } else if field.number == 2 {
                                conn.send(content: Self.makeServerStart(true), completion: .contentProcessed { _ in })
                            } else if field.number == 10 {
                                if order.prefix(3) == [1, 2, 10], self.markKeyOrderOnce() {
                                    queuedKeyOrderExp.fulfill()
                                }
                                if self.markIMEOnce() {
                                    conn.send(
                                        content: Self.makeServerIMEBatch(imeCounter: 9, fieldCounter: 12),
                                        completion: .contentProcessed { _ in })
                                    conn.send(content: Self.makeServerIMEShow(), completion: .contentProcessed { _ in })
                                }
                            } else if field.number == 21 {
                                if let batchBytes = field.bytesValue,
                                    let batchFields = try? TVProtobufReader.parseFields(from: batchBytes),
                                    let imeCtr = batchFields.first(where: { $0.number == 1 })?.int32Value,
                                    let fieldCtr = batchFields.first(where: { $0.number == 2 })?.int32Value,
                                    let editBytes = batchFields.first(where: { $0.number == 3 })?.bytesValue,
                                    let editFields = try? TVProtobufReader.parseFields(from: editBytes),
                                    let objBytes = editFields.first(where: { $0.number == 2 })?.bytesValue,
                                    let objFields = try? TVProtobufReader.parseFields(from: objBytes)
                                {
                                    let start = objFields.first(where: { $0.number == 1 })?.int32Value ?? 0
                                    let end = objFields.first(where: { $0.number == 2 })?.int32Value ?? 0
                                    let val = objFields.first(where: { $0.number == 3 })?.stringValue ?? ""
                                    if imeCtr == 9 && fieldCtr == 5 && start == 0 && end == 4 && val.isEmpty {
                                        if self.markClearOnce() {
                                            clearEditExp.fulfill()
                                            conn.send(content: Self.makeServerStart(false), completion: .contentProcessed { _ in })
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if !isComplete && error == nil {
                        self.readLoop(conn, queuedKeyOrderExp: queuedKeyOrderExp, clearEditExp: clearEditExp)
                    }
                }
            }
        }

        let serverState = ServerState()
        let session = TVRemoteSession(identityStore: store)

        listener.newConnectionHandler = { conn in
            conn.stateUpdateHandler = { state in
                if case .ready = state {
                    conn.send(content: ServerState.makeServerConfigure(), completion: .contentProcessed { _ in })
                    serverState.readLoop(conn, queuedKeyOrderExp: queuedKeyOrderExp, clearEditExp: clearEditExp)
                }
            }
            conn.start(queue: queue)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                listenerReady.fulfill()
            }
        }
        listener.start(queue: queue)
        wait(for: [listenerReady], timeout: 5.0)
        guard let port = listener.port else {
            return XCTFail("Missing listener port")
        }

        session.connect(host: "127.0.0.1", port: Int(port.rawValue), expectedFingerprint: expectedFP) { event in
            switch event {
            case .connected:
                if !serverState.sawConnected {
                    serverState.sawConnected = true
                    connectedExp.fulfill()
                }
            case .statusUpdated(let status):
                if status.imeActive && !serverState.sawIMEActive {
                    serverState.sawIMEActive = true
                    imeShownExp.fulfill()
                    session.clearText()
                } else if serverState.sawIMEActive && !status.imeActive && !serverState.fulfilledIMEReset {
                    serverState.fulfilledIMEReset = true
                    imeResetExp.fulfill()
                }
            default:
                break
            }
        }
        // Enviar tecla antes de completar el handshake: debe encolarse y salir después de configure y setActive.
        session.sendKey(.home)

        wait(for: [connectedExp, queuedKeyOrderExp, imeShownExp, clearEditExp, imeResetExp], timeout: 5.0)
        session.disconnect()
        listener.cancel()
    }

    func testDiscoveryExtractHostAndPortPreservesLinkLocalIPv6() {
        let ipv6LinkLocal = NWEndpoint.hostPort(
            host: NWEndpoint.Host("fe80::1234:5678%en0"),
            port: NWEndpoint.Port(integerLiteral: 6466)
        )
        let resolvedLinkLocal = TVDiscoveryService.extractHostAndPort(from: ipv6LinkLocal)
        XCTAssertEqual(resolvedLinkLocal?.port, 6466)
        XCTAssertTrue(resolvedLinkLocal?.host.contains("%en0") == true)

        let ipv4 = NWEndpoint.hostPort(
            host: NWEndpoint.Host("192.168.3.36"),
            port: NWEndpoint.Port(integerLiteral: 6466)
        )
        let resolvedIPv4 = TVDiscoveryService.extractHostAndPort(from: ipv4)
        XCTAssertEqual(resolvedIPv4?.host, "192.168.3.36")
        XCTAssertEqual(resolvedIPv4?.port, 6466)
    }

    func testGoogleCastDisplayNameAndMergeDeduplication() {
        XCTAssertEqual(
            TVDiscoveryService.parseGoogleCastDisplayName(
                txtRecord: ["fn": "Nicolas", "md": "Smart TV Pro"],
                fallbackServiceName: "Smart-TV-Pro-0aa6"
            ),
            "Nicolas"
        )
        XCTAssertEqual(
            TVDiscoveryService.parseGoogleCastDisplayName(
                txtRecord: ["fn": "  ", "md": "Smart TV Pro"],
                fallbackServiceName: "Smart-TV-Pro-0aa6"
            ),
            "Smart TV Pro"
        )
        XCTAssertEqual(
            TVDiscoveryService.parseGoogleCastDisplayName(
                txtRecord: [:],
                fallbackServiceName: "Smart-TV-Pro-0aa6"
            ),
            "Smart-TV-Pro-0aa6"
        )

        let primary = [
            TVDiscoveredDevice(
                serviceName: "Living Room TV",
                displayName: "Living Room TV",
                host: "192.168.3.10",
                port: 6466
            )
        ]
        let verifiedCast = [
            TVDiscoveredDevice(
                serviceName: "Living-Room-Cast-1234",
                displayName: "Living Room",
                host: "192.168.3.10",
                port: 6466
            ),
            TVDiscoveredDevice(
                serviceName: "Smart-TV-Pro-0aa6",
                displayName: "Nicolas",
                host: "192.168.3.36",
                port: 6466
            )
        ]

        let merged = TVDiscoveryService.mergeDiscoveredDevices(
            primary: primary,
            verifiedCast: verifiedCast
        )
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.map(\.displayName), ["Living Room TV", "Nicolas"])
        XCTAssertEqual(merged.last?.host, "192.168.3.36")
        XCTAssertEqual(merged.last?.port, 6466)
    }

    func testComputePairingSecretMatchesSHA256Vector() throws {
        let cMod = Data([0xAA, 0xBB])
        let cExp = Data([0x01, 0x00, 0x01])
        let sMod = Data([0xCC, 0xDD])
        let sExp = Data([0x01, 0x00, 0x01])
        let suffix = Data([0x12, 0x34])

        var hasher = SHA256()
        hasher.update(data: cMod)
        hasher.update(data: cExp)
        hasher.update(data: sMod)
        hasher.update(data: sExp)
        hasher.update(data: suffix)
        let expected = Data(hasher.finalize())

        let validPIN = String(format: "%02X%02X%02X", expected[0], suffix[0], suffix[1])
        let computed = try TVClientIdentityStore.computePairingSecret(
            clientModulus: cMod,
            clientExponent: cExp,
            serverModulus: sMod,
            serverExponent: sExp,
            pairingCodeHex: validPIN
        )
        XCTAssertEqual(computed, expected)

        let badPIN = String(format: "%02X%02X%02X", expected[0] ^ 0xFF, suffix[0], suffix[1])
        XCTAssertThrowsError(
            try TVClientIdentityStore.computePairingSecret(
                clientModulus: cMod,
                clientExponent: cExp,
                serverModulus: sMod,
                serverExponent: sExp,
                pairingCodeHex: badPIN
            )
        ) { error in
            XCTAssertEqual(error as? TVRemoteError, .pairingHashMismatch)
        }
    }

    // MARK: - Wake-on-LAN

    func testWakeOnLANMagicPacketAndMACValidation() throws {
        XCTAssertEqual(WakeOnLANSender.normalizeMACAddress("aa-bb-cc-dd-ee-ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(WakeOnLANSender.normalizeMACAddress("aabbccddeeff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertNil(WakeOnLANSender.normalizeMACAddress("ZZ:11:22:33:44:55"))
        XCTAssertNil(WakeOnLANSender.normalizeMACAddress("AA:BB:CC"))

        let packet = try WakeOnLANSender.magicPacket(macAddress: "10:20:30:40:50:60")
        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(packet.prefix(6), Data(repeating: 0xFF, count: 6))
        let expectedMAC = Data([0x10, 0x20, 0x30, 0x40, 0x50, 0x60])
        for i in 0..<16 {
            let start = 6 + i * 6
            XCTAssertEqual(packet.subdata(in: start..<(start + 6)), expectedMAC)
        }
    }

    // MARK: - Default activado, persistencia y grace period

    @MainActor
    func testThemeDefaultsToSiriTactileAndPersistsChanges() {
        XCTAssertEqual(TVRemoteTheme.default, .siriTactile)
        XCTAssertEqual(
            TVRemoteTheme.allCases,
            [.siriTactile, .controlCenter, .bentoMedia, .minimalPro]
        )
        for theme in TVRemoteTheme.allCases {
            XCTAssertFalse(theme.displayName.isEmpty)
            XCTAssertFalse(theme.subtitle.isEmpty)
            XCTAssertFalse(theme.symbolName.isEmpty)
        }

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.1)
        defer { controller.stop() }
        XCTAssertEqual(controller.theme, .siriTactile)

        controller.theme = .minimalPro
        XCTAssertEqual(defaults.string(forKey: TVRemoteController.DefaultsKey.theme), "minimalPro")

        let reloaded = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.1)
        defer { reloaded.stop() }
        XCTAssertEqual(reloaded.theme, .minimalPro)

        defaults.set("tema_invalido", forKey: TVRemoteController.DefaultsKey.theme)
        let fallback = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.1)
        defer { fallback.stop() }
        XCTAssertEqual(fallback.theme, .siriTactile)
    }

    @MainActor
    func testEnabledByDefaultAndMakesNoConnectionsWithoutDevices() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.1)
        defer { controller.stop() }

        XCTAssertTrue(controller.isEnabled)
        controller.setExpandedUIActive(true)
        XCTAssertFalse(controller.isSessionOpen)
        XCTAssertEqual(controller.connectionState, .disconnected)

        controller.isEnabled = false
        let reloaded = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.1)
        defer { reloaded.stop() }
        XCTAssertFalse(reloaded.isEnabled)
    }

    @MainActor
    func testGracePeriodAndSystemSuspendDisconnect() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "com.macpulse.tests.grace")
        let listenerReady = expectation(description: "tcp listener ready")
        listener.newConnectionHandler = { conn in
            conn.start(queue: queue)
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                listenerReady.fulfill()
            }
        }
        listener.start(queue: queue)
        await fulfillment(of: [listenerReady], timeout: 5.0)
        defer { listener.cancel() }
        guard let port = listener.port else {
            return XCTFail("Missing listener port")
        }

        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let device = TVDeviceConfig(
            name: "TCL C7L",
            host: "127.0.0.1",
            port: Int(port.rawValue),
            macAddress: "AA:BB:CC:DD:EE:FF"
        )
        defaults.set(try JSONEncoder().encode([device]), forKey: TVRemoteController.DefaultsKey.devices)
        defaults.set(true, forKey: TVRemoteController.DefaultsKey.isEnabled)

        let controller = TVRemoteController(defaults: defaults, gracePeriodSeconds: 0.15)
        defer { controller.stop() }

        controller.setExpandedUIActive(true)
        XCTAssertTrue(controller.isSessionOpen)

        controller.setExpandedUIActive(false)
        XCTAssertTrue(controller.hasGracePeriodTask)

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(controller.isSessionOpen)
        XCTAssertFalse(controller.hasGracePeriodTask)

        // Suspensión del sistema cierra de inmediato
        controller.setExpandedUIActive(true)
        XCTAssertTrue(controller.isSessionOpen)
        controller.setSystemSuspended(true)
        XCTAssertFalse(controller.isSessionOpen)
    }
}

private final class ConnectionHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NWConnection?

    func set(_ conn: NWConnection) {
        lock.withLock {
            connection = conn
        }
    }

    func cancel() {
        let conn = lock.withLock { () -> NWConnection? in
            let current = connection
            connection = nil
            return current
        }
        conn?.cancel()
    }
}
