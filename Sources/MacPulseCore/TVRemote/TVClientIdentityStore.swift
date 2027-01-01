import CryptoKit
import Darwin
import Foundation
import Network
import Security

/// Almacena y carga la identidad TLS cliente (RSA-2048 + X.509 v3 autofirmado)
/// usando un archivo local con permisos 0600 y un keychain efímero para evitar
/// prompts del llavero en builds de MacPulse con firma ad-hoc (`codesign --sign -`).
public final class TVClientIdentityStore: @unchecked Sendable {
    fileprivate final class EphemeralKeychainHandle: @unchecked Sendable {
        let keychain: SecKeychain
        let tempDirectory: URL
        let keychainPath: String
        let password: String

        init(keychain: SecKeychain, tempDirectory: URL, keychainPath: String, password: String) {
            self.keychain = keychain
            self.tempDirectory = tempDirectory
            self.keychainPath = keychainPath
            self.password = password
        }

        func ensureUnlocked() -> Bool {
            guard FileManager.default.fileExists(atPath: keychainPath) else {
                return false
            }
            let unlockStatus = TVClientIdentityStore.unlockTemporaryKeychain(keychain, password: password)
            guard unlockStatus == errSecSuccess else {
                return false
            }
            return TVClientIdentityStore.isTemporaryKeychainUnlocked(keychain)
        }

        deinit {
            TVClientIdentityStore.deleteTemporaryKeychain(keychain)
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    public struct LoadedIdentity: @unchecked Sendable {
        public let certificateDER: Data
        public let secIdentity: sec_identity_t
        public let rsaModulus: Data
        public let rsaExponent: Data
        private let keychainHandle: EphemeralKeychainHandle

        fileprivate init(
            certificateDER: Data,
            secIdentity: sec_identity_t,
            rsaModulus: Data,
            rsaExponent: Data,
            keychainHandle: EphemeralKeychainHandle
        ) {
            self.certificateDER = certificateDER
            self.secIdentity = secIdentity
            self.rsaModulus = rsaModulus
            self.rsaExponent = rsaExponent
            self.keychainHandle = keychainHandle
        }

        fileprivate func ensureKeychainReady() -> Bool {
            keychainHandle.ensureUnlocked()
        }

        internal var ephemeralKeychainPath: String {
            keychainHandle.keychainPath
        }

        internal var ephemeralKeychainRef: SecKeychain {
            keychainHandle.keychain
        }
    }

    private static let orphanCleanupOnce: Void = {
        cleanupOrphanedKeychains()
    }()

    private let lock = NSLock()
    private let directoryURL: URL
    private var cachedIdentity: LoadedIdentity?

    private var certURL: URL { directoryURL.appendingPathComponent("client-cert.der") }
    private var keyURL: URL { directoryURL.appendingPathComponent("client-key.der") }

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport =
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL =
                appSupport
                .appendingPathComponent("MacPulse", isDirectory: true)
                .appendingPathComponent("tv-identity", isDirectory: true)
        }
    }

    public func loadOrCreateIdentity() throws -> LoadedIdentity {
        lock.lock()
        defer { lock.unlock() }

        if let cachedIdentity {
            if cachedIdentity.ensureKeychainReady() {
                return cachedIdentity
            }
            // Si el keychain efímero fue bloqueado sin poder desbloquearse o purgado de $TMPDIR,
            // descartar la referencia cacheada y recrearlo limpiamente desde disco.
            self.cachedIdentity = nil
        }

        let fm = FileManager.default
        let certData: Data
        let keyData: Data

        if fm.fileExists(atPath: certURL.path), fm.fileExists(atPath: keyURL.path) {
            let existingCert = try Data(contentsOf: certURL)
            let existingKey = try Data(contentsOf: keyURL)
            if SecCertificateCreateWithData(nil, existingCert as CFData) != nil {
                // Propaga errores transitorios de carga en lugar de sobrescribir la identidad emparejada.
                let loaded = try Self.buildLoadedIdentity(certificateDER: existingCert, privateKeyDER: existingKey)
                cachedIdentity = loaded
                return loaded
            }
        }

        (certData, keyData) = try Self.generateSelfSignedRSAIdentity(commonName: "MacPulse Remote")

        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)

        try keyData.write(to: keyURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)

        try certData.write(to: certURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: certURL.path)

        let loaded = try Self.buildLoadedIdentity(certificateDER: certData, privateKeyDER: keyData)
        cachedIdentity = loaded
        return loaded
    }

    /// Libera la identidad cacheada y elimina el keychain temporal asociado.
    public func invalidateCachedIdentity() {
        lock.lock()
        cachedIdentity = nil
        lock.unlock()
    }

    // MARK: - Huella SHA-256 y cálculo de secreto Polo

    public static func certificateSHA256Hex(_ certificateDER: Data) -> String {
        let digest = SHA256.hash(data: certificateDER)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Calcula el secreto Polo de Android TV Remote v2:
    /// SHA-256(clientModulus || clientExponent || serverModulus || serverExponent || pinSuffixBytes)
    public static func computePairingSecret(
        clientModulus: Data,
        clientExponent: Data,
        serverModulus: Data,
        serverExponent: Data,
        pairingCodeHex: String
    ) throws -> Data {
        let cleaned =
            pairingCodeHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard cleaned.count == 6, let pinBytes = dataFromHex(cleaned), pinBytes.count == 3 else {
            throw TVRemoteError.invalidPairingCode
        }

        var hasher = SHA256()
        hasher.update(data: clientModulus)
        hasher.update(data: clientExponent)
        hasher.update(data: serverModulus)
        hasher.update(data: serverExponent)
        hasher.update(data: pinBytes.dropFirst())
        let digest = Data(hasher.finalize())

        guard digest.first == pinBytes.first else {
            throw TVRemoteError.pairingHashMismatch
        }
        return digest
    }

    public static func dataFromHex(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var result = Data(capacity: hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            result.append(byte)
            idx = next
        }
        return result
    }

    // MARK: - Generación de RSA-2048 + X.509 v3 DER

    public static func generateSelfSignedRSAIdentity(commonName: String) throws -> (certificateDER: Data, privateKeyDER: Data) {
        let keyAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: false
            ]
        ]

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(keyAttrs as CFDictionary, &error) else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "SecKeyCreateRandomKey falló"
            throw TVRemoteError.identityCreationFailed(msg)
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw TVRemoteError.identityCreationFailed("No se pudo derivar la llave pública")
        }

        guard let privateKeyData = SecKeyCopyExternalRepresentation(privateKey, &error) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "No se pudo exportar la llave privada"
            throw TVRemoteError.identityCreationFailed(msg)
        }
        guard let publicKeyPKCS1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "No se pudo exportar la llave pública"
            throw TVRemoteError.identityCreationFailed(msg)
        }

        let spkiDER = DER.sequence([
            // rsaEncryption OID 1.2.840.113549.1.1.1 + NULL
            DER.sequence([
                DER.oid([1, 2, 840, 113549, 1, 1, 1]),
                DER.null()
            ]),
            DER.bitString(publicKeyPKCS1)
        ])

        let sha256WithRSA = DER.sequence([
            DER.oid([1, 2, 840, 113549, 1, 1, 11]),
            DER.null()
        ])

        let name = DER.sequence([
            DER.set([
                DER.sequence([
                    DER.oid([2, 5, 4, 3]), // commonName
                    DER.utf8String(commonName)
                ])
            ])
        ])

        var serialBytes = (0..<8).map { _ in UInt8.random(in: 0...255) }
        serialBytes[0] &= 0x7F
        if serialBytes[0] == 0 { serialBytes[0] = 0x01 }

        let now = Date()
        let notBefore = now.addingTimeInterval(-86_400)
        let notAfter = now.addingTimeInterval(10 * 365 * 86_400)

        let tbsCert = DER.sequence([
            DER.contextExplicit(tag: 0, content: DER.integer(Data([0x02]))), // v3
            DER.integer(Data(serialBytes)),
            sha256WithRSA,
            name, // issuer
            DER.sequence([
                DER.generalizedTime(notBefore),
                DER.generalizedTime(notAfter)
            ]),
            name, // subject
            spkiDER
        ])

        guard
            let signature = SecKeyCreateSignature(
                privateKey,
                .rsaSignatureMessagePKCS1v15SHA256,
                tbsCert as CFData,
                &error
            ) as Data?
        else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "No se pudo firmar el certificado"
            throw TVRemoteError.identityCreationFailed(msg)
        }

        let certificateDER = DER.sequence([
            tbsCert,
            sha256WithRSA,
            DER.bitString(signature)
        ])

        return (certificateDER, privateKeyData)
    }

    // MARK: - Extracción de módulo y exponente RSA desde certificado X.509 DER

    public static func extractRSAPublicNumbers(fromCertificateDER certDER: Data) throws -> (modulus: Data, exponent: Data) {
        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw TVRemoteError.protocolError("Certificado X.509 inválido")
        }
        guard let pubKey = SecCertificateCopyKey(cert) else {
            throw TVRemoteError.protocolError("No se pudo obtener la llave pública del certificado")
        }
        var error: Unmanaged<CFError>?
        guard let pkcs1Data = SecKeyCopyExternalRepresentation(pubKey, &error) as Data? else {
            let msg = error?.takeRetainedValue().localizedDescription ?? "No se pudo exportar la llave pública del servidor"
            throw TVRemoteError.protocolError(msg)
        }
        return try parseRSAPublicKeyPKCS1(pkcs1Data)
    }

    /// Parsea RSAPublicKey (SEQUENCE { INTEGER modulus, INTEGER publicExponent }) sin ceros iniciales.
    public static func parseRSAPublicKeyPKCS1(_ data: Data) throws -> (modulus: Data, exponent: Data) {
        let seq = try DERReader.readTLV(data, expectedTag: 0x30)
        var cursor = seq.valueStart
        let modulusTLV = try DERReader.readTLV(data, at: &cursor, expectedTag: 0x02)
        let exponentTLV = try DERReader.readTLV(data, at: &cursor, expectedTag: 0x02)

        let modulus = stripLeadingZeros(Data(data[modulusTLV.valueStart..<modulusTLV.valueEnd]))
        let exponent = stripLeadingZeros(Data(data[exponentTLV.valueStart..<exponentTLV.valueEnd]))
        return (modulus, exponent)
    }

    private static func stripLeadingZeros(_ data: Data) -> Data {
        var idx = data.startIndex
        while idx < data.endIndex && data[idx] == 0 {
            idx = data.index(after: idx)
        }
        return idx < data.endIndex ? Data(data[idx...]) : Data([0])
    }

    // MARK: - Keychain efímero (sin prompts en firmas ad-hoc)

    private static func buildLoadedIdentity(certificateDER: Data, privateKeyDER: Data) throws -> LoadedIdentity {
        let numbers = try extractRSAPublicNumbers(fromCertificateDER: certificateDER)
        guard let certificate = SecCertificateCreateWithData(nil, certificateDER as CFData) else {
            throw TVRemoteError.identityCreationFailed("Certificado DER inválido")
        }

        let (secIdentity, keychainHandle) = try makeEphemeralSecIdentity(certificate: certificate, privateKeyDER: privateKeyDER)
        return LoadedIdentity(
            certificateDER: certificateDER,
            secIdentity: secIdentity,
            rsaModulus: numbers.modulus,
            rsaExponent: numbers.exponent,
            keychainHandle: keychainHandle
        )
    }

    private static func makeEphemeralSecIdentity(
        certificate: SecCertificate,
        privateKeyDER: Data
    ) throws -> (sec_identity_t, EphemeralKeychainHandle) {
        cleanupOrphanedKeychainsIfNeeded()

        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(
                "macpulse-tv-kc-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
                isDirectory: true
            )
        let kcPath = tempDir.appendingPathComponent("ephemeral.keychain-db").path
        let fm = FileManager.default
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempDir.path)

        var createdKeychain: SecKeychain?
        var shouldCleanup = true
        defer {
            if shouldCleanup {
                if let createdKeychain {
                    deleteTemporaryKeychain(createdKeychain)
                }
                try? fm.removeItem(at: tempDir)
            }
        }

        let password = UUID().uuidString
        var keychain: SecKeychain?
        let createStatus = createTemporaryKeychain(path: kcPath, password: password, outKeychain: &keychain)
        guard createStatus == errSecSuccess, let keychain else {
            throw TVRemoteError.identityCreationFailed("No se pudo crear keychain temporal (\(createStatus))")
        }
        createdKeychain = keychain

        // Evitar el auto-bloqueo por defecto de macOS (5 min de inactividad / suspensión)
        // que dispararía el diálogo del sistema pidiendo contraseña para "ephemeral".
        let settingsStatus = disableAutoLock(for: keychain)
        guard settingsStatus == errSecSuccess else {
            throw TVRemoteError.identityCreationFailed("SecKeychainSetSettings falló (\(settingsStatus))")
        }

        // Importar llave privada RSA PKCS#1 en el keychain efímero con ACL permisiva
        // (applicationList = nil, sin confirmación) para que securityd nunca muestre
        // el diálogo "wants to sign using key 'Imported Private Key'" en builds ad-hoc.
        let keyAccess = try makePermissiveKeychainAccess(description: "MacPulse TV Identity")
        var importFormat = SecExternalFormat.formatOpenSSL
        var itemType = SecExternalItemType.itemTypePrivateKey
        var params = SecItemImportExportKeyParameters()
        params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
        var importedItems: CFArray?
        let keyImportStatus: OSStatus = withExtendedLifetime(keyAccess) {
            params.accessRef = Unmanaged.passUnretained(keyAccess)
            return SecItemImport(
                privateKeyDER as CFData,
                "key.der" as CFString,
                &importFormat,
                &itemType,
                [],
                &params,
                keychain,
                &importedItems
            )
        }
        guard keyImportStatus == errSecSuccess else {
            throw TVRemoteError.identityCreationFailed("SecItemImport(key) falló (\(keyImportStatus))")
        }

        // Añadir certificado al mismo keychain efímero
        let certAddQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecUseKeychain as String: keychain
        ]
        let certStatus = SecItemAdd(certAddQuery as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            throw TVRemoteError.identityCreationFailed("SecItemAdd(cert) falló (\(certStatus))")
        }

        var identity: SecIdentity?
        let idStatus = createIdentityFromKeychain(keychain: keychain, certificate: certificate, outIdentity: &identity)
        guard idStatus == errSecSuccess, let identity else {
            throw TVRemoteError.identityCreationFailed("SecIdentityCreateWithCertificate falló (\(idStatus))")
        }

        guard let secId = sec_identity_create(identity) else {
            throw TVRemoteError.identityCreationFailed("sec_identity_create devolvió nil")
        }

        shouldCleanup = false
        return (
            secId,
            EphemeralKeychainHandle(
                keychain: keychain,
                tempDirectory: tempDir,
                keychainPath: kcPath,
                password: password
            )
        )
    }

    private static func cleanupOrphanedKeychainsIfNeeded() {
        _ = orphanCleanupOnce
    }

    internal static func cleanupOrphanedKeychains(
        in baseDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
        legacyMaxAge: TimeInterval = 86_400,
        now: Date = Date()
    ) {
        let fm = FileManager.default
        guard
            let entries = try? fm.contentsOfDirectory(
                at: baseDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsSubdirectoryDescendants]
            )
        else {
            return
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let prefix = "macpulse-tv-kc-"

        for url in entries where url.lastPathComponent.hasPrefix(prefix) {
            let suffix = String(url.lastPathComponent.dropFirst(prefix.count))
            let parts = suffix.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let pid = pid_t(parts[0]), pid > 0 {
                if pid == currentPID { continue }
                if kill(pid, 0) == -1 && errno == ESRCH {
                    try? fm.removeItem(at: url)
                }
            } else if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                let modified = values.contentModificationDate,
                now.timeIntervalSince(modified) > legacyMaxAge
            {
                try? fm.removeItem(at: url)
            }
        }
    }

    @available(macOS, deprecated: 10.10)
    private static func createTemporaryKeychain(
        path: String,
        password: String,
        outKeychain: inout SecKeychain?
    ) -> OSStatus {
        password.withCString { cPass in
            SecKeychainCreate(path, UInt32(strlen(cPass)), cPass, false, nil, &outKeychain)
        }
    }

    @available(macOS, deprecated: 10.10)
    private static func disableAutoLock(for keychain: SecKeychain) -> OSStatus {
        var settings = SecKeychainSettings(
            version: UInt32(SEC_KEYCHAIN_SETTINGS_VERS1),
            lockOnSleep: false,
            useLockInterval: false,
            lockInterval: UInt32(Int32.max)
        )
        return SecKeychainSetSettings(keychain, &settings)
    }

    @available(macOS, deprecated: 10.10)
    private static func unlockTemporaryKeychain(_ keychain: SecKeychain, password: String) -> OSStatus {
        password.withCString { cPass in
            SecKeychainUnlock(keychain, UInt32(strlen(cPass)), cPass, true)
        }
    }

    @available(macOS, deprecated: 10.10)
    private static func isTemporaryKeychainUnlocked(_ keychain: SecKeychain) -> Bool {
        var status: SecKeychainStatus = 0
        guard SecKeychainGetStatus(keychain, &status) == errSecSuccess else {
            return false
        }
        return (status & UInt32(kSecUnlockStateStatus)) != 0
    }

    @available(macOS, deprecated: 10.10)
    private static func deleteTemporaryKeychain(_ keychain: SecKeychain) {
        _ = SecKeychainDelete(keychain)
    }

    @available(macOS, deprecated: 10.10)
    private static func makePermissiveKeychainAccess(description: String) throws -> SecAccess {
        var access: SecAccess?
        let createStatus = SecAccessCreate(description as CFString, [] as CFArray, &access)
        guard createStatus == errSecSuccess, let access else {
            throw TVRemoteError.identityCreationFailed("SecAccessCreate falló (\(createStatus))")
        }

        var aclList: CFArray?
        let listStatus = SecAccessCopyACLList(access, &aclList)
        guard listStatus == errSecSuccess, let acls = aclList as? [SecACL] else {
            throw TVRemoteError.identityCreationFailed("SecAccessCopyACLList falló (\(listStatus))")
        }

        for acl in acls {
            let auths = (SecACLCopyAuthorizations(acl) as? [String]) ?? []
            if auths.contains(kSecACLAuthorizationChangeACL as String) {
                continue
            }
            let setStatus = SecACLSetContents(acl, nil, description as CFString, [])
            guard setStatus == errSecSuccess else {
                throw TVRemoteError.identityCreationFailed("SecACLSetContents falló (\(setStatus))")
            }
        }

        return access
    }

    @available(macOS, deprecated: 10.10)
    private static func createIdentityFromKeychain(
        keychain: SecKeychain,
        certificate: SecCertificate,
        outIdentity: inout SecIdentity?
    ) -> OSStatus {
        SecIdentityCreateWithCertificate(keychain, certificate, &outIdentity)
    }
}

// MARK: - Helpers ASN.1 DER minimalistas

private enum DER {
    static func tlv(tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        out.append(encodeLength(content.count))
        out.append(content)
        return out
    }

    static func encodeLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 {
            bytes.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func sequence(_ items: [Data]) -> Data {
        var body = Data()
        for item in items { body.append(item) }
        return tlv(tag: 0x30, content: body)
    }

    static func set(_ items: [Data]) -> Data {
        var body = Data()
        for item in items { body.append(item) }
        return tlv(tag: 0x31, content: body)
    }

    static func contextExplicit(tag: UInt8, content: Data) -> Data {
        tlv(tag: 0xA0 | (tag & 0x1F), content: content)
    }

    static func integer(_ rawUnsigned: Data) -> Data {
        var bytes = rawUnsigned
        while bytes.count > 1 && bytes.first == 0 {
            bytes.removeFirst()
        }
        if let first = bytes.first, (first & 0x80) != 0 {
            bytes.insert(0x00, at: 0)
        }
        return tlv(tag: 0x02, content: bytes)
    }

    static func bitString(_ content: Data) -> Data {
        var body = Data([0x00]) // 0 unused bits
        body.append(content)
        return tlv(tag: 0x03, content: body)
    }

    static func null() -> Data {
        Data([0x05, 0x00])
    }

    static func oid(_ arcs: [Int]) -> Data {
        guard arcs.count >= 2 else { return tlv(tag: 0x06, content: Data()) }
        var body = Data([UInt8(arcs[0] * 40 + arcs[1])])
        for arc in arcs.dropFirst(2) {
            body.append(encodeBase128(arc))
        }
        return tlv(tag: 0x06, content: body)
    }

    static func utf8String(_ value: String) -> Data {
        tlv(tag: 0x0C, content: Data(value.utf8))
    }

    static func generalizedTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        return tlv(tag: 0x18, content: Data(formatter.string(from: date).utf8))
    }

    private static func encodeBase128(_ value: Int) -> Data {
        var v = value
        var bytes: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.insert(UInt8((v & 0x7F) | 0x80), at: 0)
            v >>= 7
        }
        return Data(bytes)
    }
}

private enum DERReader {
    struct TLV {
        let tag: UInt8
        let valueStart: Data.Index
        let valueEnd: Data.Index
    }

    static func readTLV(_ data: Data, expectedTag: UInt8) throws -> TLV {
        var cursor = data.startIndex
        return try readTLV(data, at: &cursor, expectedTag: expectedTag)
    }

    static func readTLV(_ data: Data, at cursor: inout Data.Index, expectedTag: UInt8) throws -> TLV {
        guard cursor < data.endIndex else {
            throw TVRemoteError.protocolError("ASN.1 DER truncado")
        }
        let tag = data[cursor]
        cursor = data.index(after: cursor)
        guard tag == expectedTag else {
            throw TVRemoteError.protocolError("Etiqueta ASN.1 inesperada: 0x\(String(tag, radix: 16))")
        }
        guard cursor < data.endIndex else {
            throw TVRemoteError.protocolError("Longitud ASN.1 truncada")
        }
        let firstLen = data[cursor]
        cursor = data.index(after: cursor)
        let length: Int
        if (firstLen & 0x80) == 0 {
            length = Int(firstLen)
        } else {
            let count = Int(firstLen & 0x7F)
            guard count > 0, count <= 4,
                data.distance(from: cursor, to: data.endIndex) >= count
            else {
                throw TVRemoteError.protocolError("Longitud ASN.1 inválida")
            }
            var parsed = 0
            for _ in 0..<count {
                parsed = (parsed << 8) | Int(data[cursor])
                cursor = data.index(after: cursor)
            }
            length = parsed
        }
        guard data.distance(from: cursor, to: data.endIndex) >= length else {
            throw TVRemoteError.protocolError("Valor ASN.1 truncado")
        }
        let start = cursor
        let end = data.index(cursor, offsetBy: length)
        cursor = end
        return TLV(tag: tag, valueStart: start, valueEnd: end)
    }
}
