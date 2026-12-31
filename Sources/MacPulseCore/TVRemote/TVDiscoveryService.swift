import Foundation
import Network

/// Descubre televisores Android TV / Google TV en la red local mediante Bonjour/mDNS.
/// Escucha `_androidtvremote2._tcp` y, como respaldo para firmwares que no lo anuncian
/// (frecuente en TCL / Google TV), también `_googlecast._tcp` validando que el puerto
/// TCP 6466 (Android TV Remote Protocol v2) responda antes de mostrar el dispositivo.
/// Solo permanece activo mientras el usuario abre el flujo de búsqueda.
public final class TVDiscoveryService: @unchecked Sendable {
    public static let serviceType = "_androidtvremote2._tcp"
    public static let googleCastServiceType = "_googlecast._tcp"
    public static let defaultRemotePort = 6466

    private let queue = DispatchQueue(label: "com.macpulse.tv.discovery", qos: .userInitiated)
    private let lock = NSLock()
    private var primaryBrowser: NWBrowser?
    private var castBrowser: NWBrowser?
    private var activeResolvers: [String: NWConnection] = [:]
    private var activeProbes: [String: NWConnection] = [:]
    private var primaryByName: [String: TVDiscoveredDevice] = [:]
    private var castCandidatesByName: [String: CastCandidate] = [:]
    private var deniedNotified = false
    private var onUpdate: (@Sendable ([TVDiscoveredDevice]) -> Void)?
    private var onDenied: (@Sendable () -> Void)?

    private struct CastCandidate {
        var serviceName: String
        var displayName: String
        var host: String?
        var remotePortVerified: Bool
    }

    public init() {}

    deinit {
        stop()
    }

    public func start(
        onUpdate: @escaping @Sendable ([TVDiscoveredDevice]) -> Void,
        onLocalNetworkDenied: (@Sendable () -> Void)? = nil
    ) {
        stop()

        let primaryParams = NWParameters()
        primaryParams.includePeerToPeer = true
        let primaryDescriptor = NWBrowser.Descriptor.bonjour(type: Self.serviceType, domain: nil)
        let newPrimaryBrowser = NWBrowser(for: primaryDescriptor, using: primaryParams)

        let castParams = NWParameters()
        castParams.includePeerToPeer = true
        let castDescriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
            type: Self.googleCastServiceType,
            domain: nil
        )
        let newCastBrowser = NWBrowser(for: castDescriptor, using: castParams)

        lock.lock()
        self.onUpdate = onUpdate
        self.onDenied = onLocalNetworkDenied
        self.primaryBrowser = newPrimaryBrowser
        self.castBrowser = newCastBrowser
        self.primaryByName.removeAll()
        self.castCandidatesByName.removeAll()
        self.deniedNotified = false
        lock.unlock()

        let stateHandler: @Sendable (NWBrowser.State) -> Void = { [weak self] state in
            guard let self else { return }
            let isDenied: Bool
            switch state {
            case .waiting(let error), .failed(let error):
                isDenied = Self.isLocalNetworkPolicyDenied(error)
            default:
                isDenied = false
            }
            guard isDenied else { return }
            self.lock.lock()
            let shouldNotify = !self.deniedNotified
            self.deniedNotified = true
            let handler = self.onDenied
            self.lock.unlock()
            if shouldNotify {
                handler?()
            }
        }

        newPrimaryBrowser.stateUpdateHandler = stateHandler
        newCastBrowser.stateUpdateHandler = stateHandler

        newPrimaryBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.handlePrimaryBrowseResults(results)
        }

        newCastBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.handleCastBrowseResults(results)
        }

        newPrimaryBrowser.start(queue: queue)
        newCastBrowser.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let currentPrimary = primaryBrowser
        let currentCast = castBrowser
        let resolvers = activeResolvers.values
        let probes = activeProbes.values
        primaryBrowser = nil
        castBrowser = nil
        activeResolvers.removeAll()
        activeProbes.removeAll()
        primaryByName.removeAll()
        castCandidatesByName.removeAll()
        deniedNotified = false
        onUpdate = nil
        onDenied = nil
        lock.unlock()

        currentPrimary?.cancel()
        currentCast?.cancel()
        for conn in resolvers {
            conn.cancel()
        }
        for conn in probes {
            conn.cancel()
        }
    }

    // MARK: - Primary (_androidtvremote2._tcp)

    private func handlePrimaryBrowseResults(_ results: Set<NWBrowser.Result>) {
        var currentNames = Set<String>()
        var toResolve: [(name: String, endpoint: NWEndpoint)] = []

        lock.lock()
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            currentNames.insert(name)
            if primaryByName[name] == nil {
                primaryByName[name] = TVDiscoveredDevice(
                    serviceName: name,
                    displayName: name,
                    host: nil,
                    port: Self.defaultRemotePort
                )
            }
            let resolverKey = "primary:\(name)"
            if primaryByName[name]?.host == nil && activeResolvers[resolverKey] == nil {
                toResolve.append((name: name, endpoint: result.endpoint))
            }
        }
        primaryByName = primaryByName.filter { currentNames.contains($0.key) }
        let snapshot = mergedSnapshotLocked()
        let handler = onUpdate
        lock.unlock()

        handler?(snapshot)

        for item in toResolve {
            resolvePrimaryEndpoint(item.endpoint, serviceName: item.name)
        }
    }

    private func resolvePrimaryEndpoint(_ endpoint: NWEndpoint, serviceName: String) {
        let resolverKey = "primary:\(serviceName)"
        let connection = NWConnection(to: endpoint, using: NWParameters.tcp)

        lock.lock()
        guard primaryBrowser != nil else {
            lock.unlock()
            return
        }
        activeResolvers[resolverKey] = connection
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let resolved = Self.extractHostAndPort(from: connection.currentPath?.remoteEndpoint)
                connection.cancel()
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: resolverKey)
                if var device = self.primaryByName[serviceName], let resolved {
                    device.host = resolved.host
                    device.port = resolved.port
                    self.primaryByName[serviceName] = device
                }
                let snapshot = self.mergedSnapshotLocked()
                let handler = self.onUpdate
                self.lock.unlock()
                handler?(snapshot)
            case .failed, .cancelled:
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: resolverKey)
                self.lock.unlock()
            default:
                break
            }
        }

        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + .seconds(4)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.activeResolvers.removeValue(forKey: resolverKey)
            self.lock.unlock()
            pending?.cancel()
        }
    }

    // MARK: - Fallback (_googlecast._tcp + probe TCP 6466)

    private func handleCastBrowseResults(_ results: Set<NWBrowser.Result>) {
        var currentNames = Set<String>()
        var toResolve: [(name: String, endpoint: NWEndpoint)] = []

        lock.lock()
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            currentNames.insert(name)

            var txtDict: [String: String] = [:]
            if case .bonjour(let txtRecord) = result.metadata {
                txtDict = txtRecord.dictionary
            }
            let displayName = Self.parseGoogleCastDisplayName(
                txtRecord: txtDict,
                fallbackServiceName: name
            )

            if var existing = castCandidatesByName[name] {
                existing.displayName = displayName
                castCandidatesByName[name] = existing
            } else {
                castCandidatesByName[name] = CastCandidate(
                    serviceName: name,
                    displayName: displayName,
                    host: nil,
                    remotePortVerified: false
                )
            }

            let resolverKey = "cast:\(name)"
            if castCandidatesByName[name]?.host == nil && activeResolvers[resolverKey] == nil {
                toResolve.append((name: name, endpoint: result.endpoint))
            }
        }
        castCandidatesByName = castCandidatesByName.filter { currentNames.contains($0.key) }
        let snapshot = mergedSnapshotLocked()
        let handler = onUpdate
        lock.unlock()

        handler?(snapshot)

        for item in toResolve {
            resolveCastEndpoint(item.endpoint, serviceName: item.name)
        }
    }

    private func resolveCastEndpoint(_ endpoint: NWEndpoint, serviceName: String) {
        let resolverKey = "cast:\(serviceName)"
        let connection = NWConnection(to: endpoint, using: NWParameters.tcp)

        lock.lock()
        guard castBrowser != nil else {
            lock.unlock()
            return
        }
        activeResolvers[resolverKey] = connection
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let resolved = Self.extractHostAndPort(from: connection.currentPath?.remoteEndpoint)
                connection.cancel()
                var hostToProbe: String?
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: resolverKey)
                if var candidate = self.castCandidatesByName[serviceName], let resolved {
                    candidate.host = resolved.host
                    self.castCandidatesByName[serviceName] = candidate
                    if !candidate.remotePortVerified && self.activeProbes[serviceName] == nil {
                        hostToProbe = resolved.host
                    }
                }
                self.lock.unlock()

                if let hostToProbe {
                    self.probeCastRemotePort(serviceName: serviceName, host: hostToProbe)
                }
            case .failed, .cancelled:
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: resolverKey)
                self.lock.unlock()
            default:
                break
            }
        }

        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + .seconds(4)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.activeResolvers.removeValue(forKey: resolverKey)
            self.lock.unlock()
            pending?.cancel()
        }
    }

    private func probeCastRemotePort(serviceName: String, host: String) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(Self.defaultRemotePort)) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters.tcp)

        lock.lock()
        guard castBrowser != nil else {
            lock.unlock()
            return
        }
        activeProbes[serviceName] = connection
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                connection.cancel()
                self.lock.lock()
                self.activeProbes.removeValue(forKey: serviceName)
                if var candidate = self.castCandidatesByName[serviceName] {
                    candidate.remotePortVerified = true
                    self.castCandidatesByName[serviceName] = candidate
                }
                let snapshot = self.mergedSnapshotLocked()
                let handler = self.onUpdate
                self.lock.unlock()
                handler?(snapshot)
            case .failed, .cancelled:
                self.lock.lock()
                self.activeProbes.removeValue(forKey: serviceName)
                self.lock.unlock()
            default:
                break
            }
        }

        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + .milliseconds(2500)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.activeProbes.removeValue(forKey: serviceName)
            self.lock.unlock()
            pending?.cancel()
        }
    }

    // MARK: - Snapshot & helpers

    private func mergedSnapshotLocked() -> [TVDiscoveredDevice] {
        let verifiedCast = castCandidatesByName.values.compactMap { candidate -> TVDiscoveredDevice? in
            guard candidate.remotePortVerified, let host = candidate.host else { return nil }
            return TVDiscoveredDevice(
                serviceName: candidate.serviceName,
                displayName: candidate.displayName,
                host: host,
                port: Self.defaultRemotePort
            )
        }
        return Self.mergeDiscoveredDevices(
            primary: Array(primaryByName.values),
            verifiedCast: verifiedCast
        )
    }

    static func mergeDiscoveredDevices(
        primary: [TVDiscoveredDevice],
        verifiedCast: [TVDiscoveredDevice]
    ) -> [TVDiscoveredDevice] {
        var result = primary
        let primaryHosts = Set(primary.compactMap(\.host))
        let primaryServiceNames = Set(primary.map(\.serviceName))

        for device in verifiedCast {
            if primaryServiceNames.contains(device.serviceName) {
                continue
            }
            if let host = device.host, primaryHosts.contains(host) {
                continue
            }
            result.append(device)
        }

        return result.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    static func parseGoogleCastDisplayName(
        txtRecord: [String: String],
        fallbackServiceName: String
    ) -> String {
        if let friendly = txtRecord["fn"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !friendly.isEmpty
        {
            return friendly
        }
        if let model = txtRecord["md"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !model.isEmpty
        {
            return model
        }
        return fallbackServiceName
    }

    static func extractHostAndPort(from endpoint: NWEndpoint?) -> (host: String, port: Int)? {
        guard case .hostPort(let host, let port)? = endpoint else { return nil }
        let rawHost: String
        switch host {
        case .ipv4(let addr):
            rawHost = "\(addr)".split(separator: "%").first.map(String.init) ?? "\(addr)"
        case .ipv6(let addr):
            let formatted = "\(addr)"
            if formatted.lowercased().hasPrefix("fe80:") {
                rawHost = formatted
            } else {
                rawHost = formatted.split(separator: "%").first.map(String.init) ?? formatted
            }
        case .name(let name, _):
            rawHost = name
        @unknown default:
            return nil
        }
        return (rawHost, Int(port.rawValue))
    }

    static func isLocalNetworkPolicyDenied(_ error: NWError) -> Bool {
        switch error {
        case .dns(let code):
            return code == -65570 // kDNSServiceErr_PolicyDenied
        case .posix(let code):
            return code == .EPERM || code == .EACCES
        default:
            return false
        }
    }

    /// Resuelve de forma puntual un servicio Bonjour (respaldo si cambió la IP por DHCP).
    /// Intenta `_androidtvremote2._tcp` y `_googlecast._tcp` en paralelo; para Google Cast
    /// devuelve siempre el puerto de Remote v2 (`6466`) en lugar del `8009`.
    public func resolveServiceOnce(named serviceName: String, timeoutSeconds: TimeInterval = 4.0) async -> (host: String, port: Int)? {
        let primaryEndpoint = NWEndpoint.service(
            name: serviceName,
            type: Self.serviceType,
            domain: "local.",
            interface: nil
        )
        let castEndpoint = NWEndpoint.service(
            name: serviceName,
            type: Self.googleCastServiceType,
            domain: "local.",
            interface: nil
        )
        let primaryConnection = NWConnection(to: primaryEndpoint, using: NWParameters.tcp)
        let castConnection = NWConnection(to: castEndpoint, using: NWParameters.tcp)

        final class ResolutionState: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            private var failedCount = 0

            func finish() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }

            func recordFailureAndShouldFinish() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if done { return false }
                failedCount += 1
                if failedCount >= 2 {
                    done = true
                    return true
                }
                return false
            }
        }

        let state = ResolutionState()
        return await withCheckedContinuation { continuation in
            let handleState: @Sendable (NWConnection, Bool, NWConnection.State) -> Void = {
                connection, isCast, connState in
                switch connState {
                case .ready:
                    let resolved = Self.extractHostAndPort(from: connection.currentPath?.remoteEndpoint)
                    primaryConnection.cancel()
                    castConnection.cancel()
                    if state.finish() {
                        if let resolved {
                            let port = isCast ? Self.defaultRemotePort : resolved.port
                            continuation.resume(returning: (resolved.host, port))
                        } else {
                            continuation.resume(returning: nil)
                        }
                    }
                case .failed, .cancelled:
                    if state.recordFailureAndShouldFinish() {
                        continuation.resume(returning: nil)
                    }
                default:
                    break
                }
            }

            primaryConnection.stateUpdateHandler = { connState in
                handleState(primaryConnection, false, connState)
            }
            castConnection.stateUpdateHandler = { connState in
                handleState(castConnection, true, connState)
            }

            primaryConnection.start(queue: queue)
            castConnection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                primaryConnection.cancel()
                castConnection.cancel()
                if state.finish() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
