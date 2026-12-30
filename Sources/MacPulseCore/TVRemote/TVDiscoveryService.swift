import Foundation
import Network

/// Descubre televisores Android TV / Google TV en la red local mediante Bonjour/mDNS
/// (`_androidtvremote2._tcp`). Solo permanece activo mientras el usuario abre el flujo de búsqueda.
public final class TVDiscoveryService: @unchecked Sendable {
    public static let serviceType = "_androidtvremote2._tcp"

    private let queue = DispatchQueue(label: "com.macpulse.tv.discovery", qos: .userInitiated)
    private let lock = NSLock()
    private var browser: NWBrowser?
    private var activeResolvers: [String: NWConnection] = [:]
    private var discoveredByName: [String: TVDiscoveredDevice] = [:]
    private var onUpdate: (@Sendable ([TVDiscoveredDevice]) -> Void)?
    private var onDenied: (@Sendable () -> Void)?

    public init() {}

    deinit {
        stop()
    }

    public func start(
        onUpdate: @escaping @Sendable ([TVDiscoveredDevice]) -> Void,
        onLocalNetworkDenied: (@Sendable () -> Void)? = nil
    ) {
        stop()

        let params = NWParameters()
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.serviceType, domain: nil)
        let newBrowser = NWBrowser(for: descriptor, using: params)

        lock.lock()
        self.onUpdate = onUpdate
        self.onDenied = onLocalNetworkDenied
        self.browser = newBrowser
        self.discoveredByName.removeAll()
        lock.unlock()

        newBrowser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .waiting(let error) = state, Self.isLocalNetworkPolicyDenied(error) {
                self.lock.lock()
                let handler = self.onDenied
                self.lock.unlock()
                handler?()
            } else if case .failed(let error) = state, Self.isLocalNetworkPolicyDenied(error) {
                self.lock.lock()
                let handler = self.onDenied
                self.lock.unlock()
                handler?()
            }
        }

        newBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.handleBrowseResults(results)
        }

        newBrowser.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let currentBrowser = browser
        let resolvers = activeResolvers.values
        browser = nil
        activeResolvers.removeAll()
        onUpdate = nil
        onDenied = nil
        lock.unlock()

        currentBrowser?.cancel()
        for conn in resolvers {
            conn.cancel()
        }
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        var currentNames = Set<String>()
        var toResolve: [(name: String, endpoint: NWEndpoint)] = []

        lock.lock()
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            currentNames.insert(name)
            if discoveredByName[name] == nil {
                discoveredByName[name] = TVDiscoveredDevice(
                    serviceName: name,
                    displayName: name,
                    host: nil,
                    port: 6466
                )
            }
            if discoveredByName[name]?.host == nil && activeResolvers[name] == nil {
                toResolve.append((name: name, endpoint: result.endpoint))
            }
        }
        discoveredByName = discoveredByName.filter { currentNames.contains($0.key) }
        let snapshot = sortedSnapshotLocked()
        let handler = onUpdate
        lock.unlock()

        handler?(snapshot)

        for item in toResolve {
            resolveEndpoint(item.endpoint, serviceName: item.name)
        }
    }

    private func resolveEndpoint(_ endpoint: NWEndpoint, serviceName: String) {
        let params = NWParameters.tcp
        let connection = NWConnection(to: endpoint, using: params)

        lock.lock()
        guard browser != nil else {
            lock.unlock()
            return
        }
        activeResolvers[serviceName] = connection
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let resolved = Self.extractHostAndPort(from: connection.currentPath?.remoteEndpoint)
                connection.cancel()
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: serviceName)
                if var device = self.discoveredByName[serviceName], let resolved {
                    device.host = resolved.host
                    device.port = resolved.port
                    self.discoveredByName[serviceName] = device
                }
                let snapshot = self.sortedSnapshotLocked()
                let handler = self.onUpdate
                self.lock.unlock()
                handler?(snapshot)
            case .failed, .cancelled:
                self.lock.lock()
                self.activeResolvers.removeValue(forKey: serviceName)
                self.lock.unlock()
            default:
                break
            }
        }

        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + .seconds(4)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.activeResolvers.removeValue(forKey: serviceName)
            self.lock.unlock()
            pending?.cancel()
        }
    }

    private func sortedSnapshotLocked() -> [TVDiscoveredDevice] {
        discoveredByName.values.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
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
    public func resolveServiceOnce(named serviceName: String, timeoutSeconds: TimeInterval = 4.0) async -> (host: String, port: Int)? {
        let endpoint = NWEndpoint.service(name: serviceName, type: Self.serviceType, domain: "local.", interface: nil)
        let connection = NWConnection(to: endpoint, using: NWParameters.tcp)

        final class OnceFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func finish() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }
        }

        let flag = OnceFlag()
        return await withCheckedContinuation { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let resolved = Self.extractHostAndPort(from: connection.currentPath?.remoteEndpoint)
                    connection.cancel()
                    if flag.finish() {
                        continuation.resume(returning: resolved)
                    }
                case .failed, .cancelled:
                    if flag.finish() {
                        continuation.resume(returning: nil)
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                connection.cancel()
                if flag.finish() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
