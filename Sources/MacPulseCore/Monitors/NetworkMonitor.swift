import Foundation
import Darwin
import Network

public final class NetworkMonitor: @unchecked Sendable {
    private struct CounterSample {
        let inBytes: UInt64
        let outBytes: UInt64
    }

    public static let defaultMinimumSampleInterval: TimeInterval = 0.25

    private let lock = NSLock()
    private let minimumSampleInterval: TimeInterval
    private var previousCounters: [String: CounterSample] = [:]
    private var sessionInTotals: [String: UInt64] = [:]
    private var sessionOutTotals: [String: UInt64] = [:]
    private var retiredPhysicalSessionIn: UInt64 = 0
    private var retiredPhysicalSessionOut: UInt64 = 0
    private var retiredFallbackSessionIn: UInt64 = 0
    private var retiredFallbackSessionOut: UInt64 = 0
    private var lastSampleTime: ContinuousClock.Instant?
    private var lastMetrics: NetworkMetrics?
    private var lastMetricsIncludesDetails = false
    private var lastInterfaceDownRates: [String: Double] = [:]
    private var lastInterfaceUpRates: [String: Double] = [:]
    private var pendingUsageDeltas: [String: (download: UInt64, upload: UInt64)] = [:]
    private var rawCounters: [String: CounterSample] = [:]
    private var ipAddresses: [String: String] = [:]
    private var ipv4Addresses: [String: String] = [:]
    private var ipv6GlobalAddresses: [String: String] = [:]
    private var ipv6LinkLocalAddresses: [String: String] = [:]
    private var upInterfaces: Set<String> = []
    private var deadInterfaces: [String] = []
    private var routeBuffer: [UInt8] = []
    private var ipBuffer = [UInt8](repeating: 0, count: Int(INET6_ADDRSTRLEN))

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
        ipv4Addresses.removeAll(keepingCapacity: true)
        ipv6GlobalAddresses.removeAll(keepingCapacity: true)
        ipv6LinkLocalAddresses.removeAll(keepingCapacity: true)
        upInterfaces.removeAll(keepingCapacity: true)

        // Leer contadores de 64 bits (if_data64) vía sysctl NET_RT_IFLIST2 para evitar wraparound de 32 bits
        let gotCounters64 = readInterfaceCounters64()

        // Consultar getifaddrs para direcciones IPv4/IPv6 (en detalle) o como fallback de contadores
        if includeDetails || !gotCounters64 {
            var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
            if getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer {
                defer { freeifaddrs(ifaddrPointer) }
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
                            if !gotCounters64 && family == AF_LINK, let dataPtr = ifa.ifa_data {
                                let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                                rawCounters[name] = CounterSample(
                                    inBytes: UInt64(data.ifi_ibytes),
                                    outBytes: UInt64(data.ifi_obytes)
                                )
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
                                        ipv4Addresses[name] = ip
                                    }
                                }
                            } else if includeDetails && family == AF_INET6 {
                                var sin6Addr = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                                let isLinkLocal = Self.isIPv6LinkLocal(sin6Addr)
                                let converted = ipBuffer.withUnsafeMutableBytes { rawBuf -> Bool in
                                    guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: CChar.self) else { return false }
                                    return inet_ntop(AF_INET6, &sin6Addr, base, socklen_t(INET6_ADDRSTRLEN)) != nil
                                }
                                if converted {
                                    let end = ipBuffer.firstIndex(of: 0) ?? ipBuffer.endIndex
                                    let ip = String(decoding: ipBuffer[..<end], as: UTF8.self)
                                    if !ip.isEmpty && ip != "::1" && ip != "::" {
                                        if isLinkLocal {
                                            if ipv6LinkLocalAddresses[name] == nil {
                                                ipv6LinkLocalAddresses[name] = ip
                                            }
                                        } else if ipv6GlobalAddresses[name] == nil {
                                            ipv6GlobalAddresses[name] = ip
                                        }
                                    }
                                }
                            }
                        }
                    }
                    ptr = ifa.ifa_next
                }
            } else if !gotCounters64 {
                return .empty
            }
        }

        if includeDetails {
            for name in rawCounters.keys {
                if let v4 = ipv4Addresses[name] {
                    ipAddresses[name] = v4
                } else if let v6 = ipv6GlobalAddresses[name] {
                    ipAddresses[name] = v6
                } else if name == activePrimaryInterfaceName, let linkLocal = ipv6LinkLocalAddresses[name] {
                    ipAddresses[name] = linkLocal
                }
            }
        }

        if !preserveBaseline {
            lastSampleTime = now
            lastInterfaceDownRates.removeAll(keepingCapacity: true)
            lastInterfaceUpRates.removeAll(keepingCapacity: true)

            // Purgar interfaces efímeras desaparecidas (ej. utun de VPNs) preservando su acumulado de sesión
            deadInterfaces.removeAll(keepingCapacity: true)
            for name in previousCounters.keys where rawCounters[name] == nil {
                deadInterfaces.append(name)
            }
            for dead in deadInterfaces {
                let inTotal = sessionInTotals.removeValue(forKey: dead) ?? 0
                let outTotal = sessionOutTotals.removeValue(forKey: dead) ?? 0
                if isPhysicalInterface(dead) {
                    retiredPhysicalSessionIn &+= inTotal
                    retiredPhysicalSessionOut &+= outTotal
                } else {
                    retiredFallbackSessionIn &+= inTotal
                    retiredFallbackSessionOut &+= outTotal
                }
                previousCounters.removeValue(forKey: dead)
            }
        }

        var snapshots: [NetworkInterfaceSnapshot] = []
        var totalDownPhysical: Double = 0
        var totalUpPhysical: Double = 0
        var sessionDownPhysical: UInt64 = retiredPhysicalSessionIn
        var sessionUpPhysical: UInt64 = retiredPhysicalSessionOut

        var totalDownFallback: Double = 0
        var totalUpFallback: Double = 0
        var sessionDownFallback: UInt64 = retiredFallbackSessionIn
        var sessionUpFallback: UInt64 = retiredFallbackSessionOut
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
                    deltaIn = Self.counterDelta(current: counter.inBytes, previous: prev.inBytes)
                    deltaOut = Self.counterDelta(current: counter.outBytes, previous: prev.outBytes)
                    if deltaIn > 0 || deltaOut > 0 {
                        let existing = pendingUsageDeltas[name] ?? (0, 0)
                        pendingUsageDeltas[name] = (existing.download &+ deltaIn, existing.upload &+ deltaOut)
                    }
                }

                sessionInTotals[name, default: 0] &+= deltaIn
                sessionOutTotals[name, default: 0] &+= deltaOut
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
                sessionDownPhysical &+= sessIn
                sessionUpPhysical &+= sessOut
            } else {
                totalDownFallback += downRate
                totalUpFallback += upRate
                sessionDownFallback &+= sessIn
                sessionUpFallback &+= sessOut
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

    private func readInterfaceCounters64() -> Bool {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var neededSize = 0
        guard sysctl(&mib, u_int(mib.count), nil, &neededSize, nil, 0) == 0, neededSize > 0 else {
            return false
        }

        var actualSize = 0
        var fetched = false
        for _ in 0..<2 {
            let capacity = max(neededSize + 2048, routeBuffer.count)
            if routeBuffer.count < capacity {
                routeBuffer = [UInt8](repeating: 0, count: capacity)
            }
            actualSize = routeBuffer.count
            let res = routeBuffer.withUnsafeMutableBytes { rawBuf -> Int32 in
                sysctl(&mib, u_int(mib.count), rawBuf.baseAddress, &actualSize, nil, 0)
            }
            if res == 0 && actualSize > 0 {
                fetched = true
                break
            }
            if errno == ENOMEM {
                neededSize = routeBuffer.count * 2
                continue
            }
            return false
        }
        guard fetched else { return false }

        let hdrSize = MemoryLayout<if_msghdr>.size
        let msg2Size = MemoryLayout<if_msghdr2>.size
        let msg2Stride = MemoryLayout<if_msghdr2>.stride
        let sdlFamilyOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_family) ?? 1
        let sdlNlenOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_nlen) ?? 5
        let sdlDataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) ?? 8

        var parsedAny = false
        routeBuffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let length = min(actualSize, rawBuf.count)
            var offset = 0

            while offset + hdrSize <= length {
                let hdr = base.advanced(by: offset).loadUnaligned(as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= length else { break }
                defer { offset += msgLen }

                guard hdr.ifm_type == UInt8(RTM_IFINFO2), msgLen >= msg2Size else { continue }
                let msg = base.advanced(by: offset).loadUnaligned(as: if_msghdr2.self)
                guard (msg.ifm_flags & IFF_LOOPBACK) == 0 else { continue }
                guard (msg.ifm_addrs & RTA_IFP) != 0 else { continue }

                let sdlOffset = offset + msg2Stride
                guard sdlOffset + sdlDataOffset <= offset + msgLen else { continue }
                let sdlBase = base.advanced(by: sdlOffset)
                let family = sdlBase.advanced(by: sdlFamilyOffset).load(as: UInt8.self)
                guard family == UInt8(AF_LINK) else { continue }

                let nameLen = Int(sdlBase.advanced(by: sdlNlenOffset).load(as: UInt8.self))
                guard nameLen > 0, sdlOffset + sdlDataOffset + nameLen <= offset + msgLen else { continue }

                let namePtr = sdlBase.advanced(by: sdlDataOffset).assumingMemoryBound(to: CChar.self)
                let nameBytes = UnsafeRawBufferPointer(start: namePtr, count: nameLen)
                let name = String(decoding: nameBytes, as: UTF8.self)
                guard shouldTrack(name) else { continue }

                parsedAny = true
                if (msg.ifm_flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING) {
                    upInterfaces.insert(name)
                }
                rawCounters[name] = CounterSample(
                    inBytes: msg.ifm_data.ifi_ibytes,
                    outBytes: msg.ifm_data.ifi_obytes
                )
            }
        }
        return parsedAny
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

    private func shouldTrack(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("ppp") || name.hasPrefix("pdp_ip")
    }

    public func drainUsageDeltas() -> [String: (download: UInt64, upload: UInt64)] {
        lock.lock()
        defer { lock.unlock() }
        guard !pendingUsageDeltas.isEmpty else { return [:] }
        let drained = pendingUsageDeltas
        pendingUsageDeltas.removeAll(keepingCapacity: true)
        return drained
    }

    public func resetSessionTotals() {
        lock.lock()
        sessionInTotals.removeAll()
        sessionOutTotals.removeAll()
        retiredPhysicalSessionIn = 0
        retiredPhysicalSessionOut = 0
        retiredFallbackSessionIn = 0
        retiredFallbackSessionOut = 0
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

    static func counterDelta(current: UInt64, previous: UInt64) -> UInt64 {
        current >= previous ? (current - previous) : 0
    }

    static func isIPv6LinkLocal(_ addr: in6_addr) -> Bool {
        var copy = addr
        return withUnsafeBytes(of: &copy) { bytes in
            guard bytes.count >= 2 else { return false }
            return bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
        }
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
