import Foundation
import Darwin
import Network

public final class NetworkMonitor: @unchecked Sendable {
    private struct CounterSample {
        let inBytes: UInt32
        let outBytes: UInt32
    }

    private let lock = NSLock()
    private var previousCounters: [String: CounterSample] = [:]
    private var sessionInTotals: [String: UInt64] = [:]
    private var sessionOutTotals: [String: UInt64] = [:]
    private var lastSampleTime: CFAbsoluteTime?

    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.macpulse.network.path")
    private var activePrimaryInterfaceName: String?
    private var activePrimaryInterfaceType: NWInterface.InterfaceType?

    public init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let primary = path.availableInterfaces.first(where: { path.usesInterfaceType($0.type) })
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

    public func sample() -> NetworkMetrics {
        lock.lock()
        defer { lock.unlock() }

        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = lastSampleTime.map { max(0.05, now - $0) }
        lastSampleTime = now

        var rawCounters: [String: CounterSample] = [:]
        var ipAddresses: [String: String] = [:]
        var upFlags: [String: Bool] = [:]

        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return .empty
        }
        defer { freeifaddrs(ifaddrPointer) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let ifa = current.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            let isUpAndRunning = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if !isLoopback, shouldTrackInterface(name) {
                if isUpAndRunning {
                    upFlags[name] = true
                }
                if let addr = ifa.ifa_addr {
                    let family = Int32(addr.pointee.sa_family)
                    if family == AF_LINK, let dataPtr = ifa.ifa_data {
                        let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                        rawCounters[name] = CounterSample(inBytes: data.ifi_ibytes, outBytes: data.ifi_obytes)
                    } else if family == AF_INET {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        let len = socklen_t(addr.pointee.sa_len)
                        if getnameinfo(addr, len, &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                            let ip = String(decoding: hostname.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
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
            let isUp = upFlags[name] ?? false
            let ip = ipAddresses[name]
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

            let downRate = elapsed.map { Double(deltaIn) / $0 } ?? 0
            let upRate = elapsed.map { Double(deltaOut) / $0 } ?? 0
            let sessIn = sessionInTotals[name, default: 0]
            let sessOut = sessionOutTotals[name, default: 0]

            // Filtrar interfaces inactivas sin IP ni tráfico
            let hasActivity = ip != nil || sessIn > 0 || sessOut > 0 || name == activePrimaryInterfaceName
            guard isUp && hasActivity else { continue }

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

        snapshots.sort { lhs, rhs in
            if lhs.name == activePrimaryInterfaceName { return true }
            if rhs.name == activePrimaryInterfaceName { return false }
            let lhsRate = lhs.downloadBytesPerSec + lhs.uploadBytesPerSec
            let rhsRate = rhs.downloadBytesPerSec + rhs.uploadBytesPerSec
            if lhsRate != rhsRate { return lhsRate > rhsRate }
            return lhs.name < rhs.name
        }

        let primarySnap = snapshots.first(where: { $0.name == activePrimaryInterfaceName })
            ?? snapshots.first(where: { $0.ipAddress != nil && isPhysicalInterface($0.name) })
            ?? snapshots.first

        let totalDown = hasPhysical ? totalDownPhysical : totalDownFallback
        let totalUp = hasPhysical ? totalUpPhysical : totalUpFallback
        let sessDown = hasPhysical ? sessionDownPhysical : sessionDownFallback
        let sessUp = hasPhysical ? sessionUpPhysical : sessionUpFallback

        return NetworkMetrics(
            downloadBytesPerSec: totalDown,
            uploadBytesPerSec: totalUp,
            sessionDownloadBytes: sessDown,
            sessionUploadBytes: sessUp,
            primaryInterfaceName: primarySnap?.name ?? "—",
            primaryInterfaceDisplayName: primarySnap?.displayName ?? "Sin red",
            localIPAddress: primarySnap?.ipAddress,
            interfaces: snapshots
        )
    }

    public func resetSessionTotals() {
        lock.lock()
        sessionInTotals.removeAll()
        sessionOutTotals.removeAll()
        lock.unlock()
    }

    private func wrappedDelta(current: UInt32, previous: UInt32) -> UInt64 {
        if current >= previous {
            return UInt64(current - previous)
        }
        return (UInt64(UInt32.max) - UInt64(previous)) + UInt64(current) + 1
    }

    private func shouldTrackInterface(_ name: String) -> Bool {
        if name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("pdp_ip") || name.hasPrefix("ppp") {
            return true
        }
        return false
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
