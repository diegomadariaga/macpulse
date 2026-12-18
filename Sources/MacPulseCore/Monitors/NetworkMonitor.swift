import Foundation
import Darwin
import Network

public final class NetworkMonitor: @unchecked Sendable {
    private struct CounterSample {
        let inBytes: UInt32
        let outBytes: UInt32
    }

    public static let defaultMinimumSampleInterval: TimeInterval = 0.25

    private let lock = NSLock()
    private let minimumSampleInterval: TimeInterval
    private var previousCounters: [String: CounterSample] = [:]
    private var sessionInTotals: [String: UInt64] = [:]
    private var sessionOutTotals: [String: UInt64] = [:]
    private var lastSampleTime: ContinuousClock.Instant?
    private var lastMetrics: NetworkMetrics?
    private var lastMetricsIncludesDetails = false
    private var lastInterfaceDownRates: [String: Double] = [:]
    private var lastInterfaceUpRates: [String: Double] = [:]
    private var rawCounters: [String: CounterSample] = [:]
    private var ipAddresses: [String: String] = [:]
    private var upInterfaces: Set<String> = []
    private var ipBuffer = [UInt8](repeating: 0, count: Int(INET_ADDRSTRLEN))

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.macpulse.network.path")
    private var activePrimaryInterfaceName: String?
    private var activePrimaryInterfaceType: NWInterface.InterfaceType?

    public init(minimumSampleInterval: TimeInterval = NetworkMonitor.defaultMinimumSampleInterval) {
        self.minimumSampleInterval = max(0, minimumSampleInterval)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let primary =
                path.availableInterfaces.first(where: { path.usesInterfaceType($0.type) })
                ?? path.availableInterfaces.first
            self.lock.lock()
            self.activePrimaryInterfaceName = primary?.name
            self.activePrimaryInterfaceType = primary?.type
            self.lock.unlock()
        }
        pathMonitor.start(queue: pathQueue)
    }

    deinit {
        pathMonitor.cancel()
    }

    public func sample(includeDetails: Bool = true) -> NetworkMetrics {
        lock.lock()
        defer { lock.unlock() }

        let now = ContinuousClock.now
        var preserveBaseline = false
        let elapsed: TimeInterval?
        if let lastTime = lastSampleTime {
            let rawElapsed = Self.seconds(from: lastTime, to: now)
            if rawElapsed < minimumSampleInterval {
                if let cached = lastMetrics, !includeDetails || lastMetricsIncludesDetails {
                    return cached
                }
                preserveBaseline = true
                elapsed = nil
            } else {
                elapsed = max(0.05, rawElapsed)
            }
        } else {
            elapsed = nil
        }

        rawCounters.removeAll(keepingCapacity: true)
        ipAddresses.removeAll(keepingCapacity: true)
        upInterfaces.removeAll(keepingCapacity: true)

        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return .empty
        }
        defer { freeifaddrs(ifaddrPointer) }
        if !preserveBaseline {
            lastSampleTime = now
            lastInterfaceDownRates.removeAll(keepingCapacity: true)
            lastInterfaceUpRates.removeAll(keepingCapacity: true)
        }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let ifa = current.pointee
            let flags = Int32(ifa.ifa_flags)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if !isLoopback, let namePtr = ifa.ifa_name, shouldTrackCName(namePtr) {
                let name = String(cString: namePtr)
                let isUpAndRunning = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
                if isUpAndRunning {
                    upInterfaces.insert(name)
                }
                if let addr = ifa.ifa_addr {
                    let family = Int32(addr.pointee.sa_family)
                    if family == AF_LINK, let dataPtr = ifa.ifa_data {
                        let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                        rawCounters[name] = CounterSample(inBytes: data.ifi_ibytes, outBytes: data.ifi_obytes)
                    } else if includeDetails && family == AF_INET {
                        var sinAddr = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                        let converted = ipBuffer.withUnsafeMutableBytes { rawBuf -> Bool in
                            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: CChar.self) else { return false }
                            return inet_ntop(AF_INET, &sinAddr, base, socklen_t(INET_ADDRSTRLEN)) != nil
                        }
                        if converted {
                            let end = ipBuffer.firstIndex(of: 0) ?? ipBuffer.endIndex
                            let ip = String(decoding: ipBuffer[..<end], as: UTF8.self)
                            if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                                ipAddresses[name] = ip
                            }
                        }
                    }
                }
            }
            ptr = ifa.ifa_next
        }

        var snapshots: [NetworkInterfaceSnapshot] = []
        var totalDownPhysical: Double = 0
        var totalUpPhysical: Double = 0
        var sessionDownPhysical: UInt64 = 0
        var sessionUpPhysical: UInt64 = 0

        var totalDownFallback: Double = 0
        var totalUpFallback: Double = 0
        var sessionDownFallback: UInt64 = 0
        var sessionUpFallback: UInt64 = 0
        var hasPhysical = false

        for (name, counter) in rawCounters {
            let isUp = upInterfaces.contains(name)
            let ip = ipAddresses[name]
            let sessIn: UInt64
            let sessOut: UInt64
            let downRate: Double
            let upRate: Double
            if preserveBaseline {
                sessIn = sessionInTotals[name, default: 0]
                sessOut = sessionOutTotals[name, default: 0]
                downRate = lastInterfaceDownRates[name] ?? 0
                upRate = lastInterfaceUpRates[name] ?? 0
            } else {
                let prev = previousCounters[name]
                previousCounters[name] = counter

                var deltaIn: UInt64 = 0
                var deltaOut: UInt64 = 0
                if let prev {
                    deltaIn = wrappedDelta(current: counter.inBytes, previous: prev.inBytes)
                    deltaOut = wrappedDelta(current: counter.outBytes, previous: prev.outBytes)
                }

                sessionInTotals[name, default: 0] += deltaIn
                sessionOutTotals[name, default: 0] += deltaOut
                sessIn = sessionInTotals[name, default: 0]
                sessOut = sessionOutTotals[name, default: 0]

                downRate = elapsed.map { Double(deltaIn) / $0 } ?? 0
                upRate = elapsed.map { Double(deltaOut) / $0 } ?? 0
                lastInterfaceDownRates[name] = downRate
                lastInterfaceUpRates[name] = upRate
            }

            // Filtrar interfaces inactivas sin IP ni tráfico
            let hasActivity = ip != nil || sessIn > 0 || sessOut > 0 || name == activePrimaryInterfaceName
            guard isUp && hasActivity else { continue }

            if includeDetails {
                let displayName = friendlyInterfaceName(name)
                let snapshot = NetworkInterfaceSnapshot(
                    name: name,
                    displayName: displayName,
                    ipAddress: ip,
                    downloadBytesPerSec: downRate,
                    uploadBytesPerSec: upRate,
                    sessionDownloadBytes: sessIn,
                    sessionUploadBytes: sessOut,
                    isActive: name == activePrimaryInterfaceName || ip != nil
                )
                snapshots.append(snapshot)
            }

            if isPhysicalInterface(name) {
                hasPhysical = true
                totalDownPhysical += downRate
                totalUpPhysical += upRate
                sessionDownPhysical += sessIn
                sessionUpPhysical += sessOut
            } else {
                totalDownFallback += downRate
                totalUpFallback += upRate
                sessionDownFallback += sessIn
                sessionUpFallback += sessOut
            }
        }

        let primarySnap: NetworkInterfaceSnapshot?
        if includeDetails {
            snapshots.sort { lhs, rhs in
                if lhs.name == activePrimaryInterfaceName { return true }
                if rhs.name == activePrimaryInterfaceName { return false }
                let lhsRate = lhs.downloadBytesPerSec + lhs.uploadBytesPerSec
                let rhsRate = rhs.downloadBytesPerSec + rhs.uploadBytesPerSec
                if lhsRate != rhsRate { return lhsRate > rhsRate }
                return lhs.name < rhs.name
            }

            primarySnap =
                snapshots.first(where: { $0.name == activePrimaryInterfaceName })
                ?? snapshots.first(where: { $0.ipAddress != nil && isPhysicalInterface($0.name) })
                ?? snapshots.first
        } else {
            primarySnap = nil
        }

        let computedDown = hasPhysical ? totalDownPhysical : totalDownFallback
        let computedUp = hasPhysical ? totalUpPhysical : totalUpFallback
        let totalDown = preserveBaseline ? (lastMetrics?.downloadBytesPerSec ?? computedDown) : computedDown
        let totalUp = preserveBaseline ? (lastMetrics?.uploadBytesPerSec ?? computedUp) : computedUp
        let sessDown = hasPhysical ? sessionDownPhysical : sessionDownFallback
        let sessUp = hasPhysical ? sessionUpPhysical : sessionUpFallback

        let result = NetworkMetrics(
            downloadBytesPerSec: totalDown,
            uploadBytesPerSec: totalUp,
            sessionDownloadBytes: sessDown,
            sessionUploadBytes: sessUp,
            primaryInterfaceName: primarySnap?.name ?? activePrimaryInterfaceName ?? "—",
            primaryInterfaceDisplayName: primarySnap?.displayName ?? "Sin red",
            localIPAddress: primarySnap?.ipAddress,
            interfaces: snapshots
        )
        lastMetrics = result
        lastMetricsIncludesDetails = includeDetails || (preserveBaseline && lastMetricsIncludesDetails)
        return result
    }

    private func shouldTrackCName(_ ptr: UnsafePointer<CChar>) -> Bool {
        let c0 = ptr[0]
        if c0 == 0x65 /* e */ && ptr[1] == 0x6E /* n */ { return true }
        if c0 == 0x75 /* u */ && ptr[1] == 0x74 /* t */ && ptr[2] == 0x75 /* u */ && ptr[3] == 0x6E /* n */ { return true }
        if c0 == 0x70 /* p */ {
            if ptr[1] == 0x70 /* p */ && ptr[2] == 0x70 /* p */ { return true }
            if ptr[1] == 0x64 /* d */ && ptr[2] == 0x70 /* p */ && ptr[3] == 0x5F /* _ */ && ptr[4] == 0x69 /* i */
                && ptr[5] == 0x70 /* p */
            {
                return true
            }
        }
        return false
    }

    public func resetSessionTotals() {
        lock.lock()
        sessionInTotals.removeAll()
        sessionOutTotals.removeAll()
        if let cached = lastMetrics {
            let zeroedInterfaces = cached.interfaces.map { iface in
                NetworkInterfaceSnapshot(
                    name: iface.name,
                    displayName: iface.displayName,
                    ipAddress: iface.ipAddress,
                    downloadBytesPerSec: iface.downloadBytesPerSec,
                    uploadBytesPerSec: iface.uploadBytesPerSec,
                    sessionDownloadBytes: 0,
                    sessionUploadBytes: 0,
                    isActive: iface.isActive
                )
            }
            lastMetrics = NetworkMetrics(
                downloadBytesPerSec: cached.downloadBytesPerSec,
                uploadBytesPerSec: cached.uploadBytesPerSec,
                sessionDownloadBytes: 0,
                sessionUploadBytes: 0,
                primaryInterfaceName: cached.primaryInterfaceName,
                primaryInterfaceDisplayName: cached.primaryInterfaceDisplayName,
                localIPAddress: cached.localIPAddress,
                interfaces: zeroedInterfaces
            )
        }
        lock.unlock()
    }

    private static func seconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> TimeInterval {
        let components = start.duration(to: end).components
        return Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }

    private func wrappedDelta(current: UInt32, previous: UInt32) -> UInt64 {
        if current >= previous {
            return UInt64(current - previous)
        }
        return (UInt64(UInt32.max) - UInt64(previous)) + UInt64(current) + 1
    }

    private func isPhysicalInterface(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    private func friendlyInterfaceName(_ name: String) -> String {
        if name == activePrimaryInterfaceName, let type = activePrimaryInterfaceType {
            switch type {
            case .wifi: return "Wi-Fi (\(name))"
            case .wiredEthernet: return "Ethernet (\(name))"
            case .cellular: return "Celular (\(name))"
            case .other: return "Red (\(name))"
            default: break
            }
        }
        if name == "en0" { return "Wi-Fi (en0)" }
        if name.hasPrefix("en") { return "Ethernet / USB (\(name))" }
        if name.hasPrefix("utun") { return "VPN / Túnel (\(name))" }
        if name.hasPrefix("pdp_ip") { return "Celular (\(name))" }
        if name.hasPrefix("ppp") { return "PPP (\(name))" }
        return name
    }
}
