import Foundation
import CoreWLAN
import Darwin
import Network

public final class NetworkDiagnosticsMonitor: @unchecked Sendable {
    public static let defaultDNSTarget = "1.1.1.1"
    public static let presetDNSTargets = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]

    private let lock = NSLock()
    private var gatewayTracker = LatencyTracker(capacity: 60)
    private var dnsTracker = LatencyTracker(capacity: 60)
    private var lastGatewayIP: String?
    private var lastDNSTarget: String = NetworkDiagnosticsMonitor.defaultDNSTarget

    public init() {}

    public func resetTrackers() {
        lock.lock()
        gatewayTracker.reset()
        dnsTracker.reset()
        lock.unlock()
    }

    /// Lee detalles de calidad Wi-Fi usando CoreWLAN sin acceder al SSID (no requiere permisos de Ubicación).
    public func sampleWiFi() -> WiFiDetails? {
        guard let iface = CWWiFiClient.shared().interface() else {
            return nil
        }
        guard iface.powerOn() else {
            return nil
        }

        let rssi = iface.rssiValue()
        let txRate = iface.transmitRate()
        let channel = iface.wlanChannel()
        guard rssi != 0 || txRate > 0 || channel != nil else {
            return nil
        }

        let noise = iface.noiseMeasurement()
        let band = Self.bandLabel(for: channel?.channelBand)
        let widthMHz = Self.channelWidthMHz(for: channel?.channelWidth)
        let phyMode = Self.phyModeLabel(for: iface.activePHYMode(), band: channel?.channelBand)

        return WiFiDetails(
            interfaceName: iface.interfaceName ?? "en0",
            phyMode: phyMode,
            band: band,
            channelNumber: channel?.channelNumber,
            channelWidthMHz: widthMHz,
            rssiDbm: rssi,
            noiseDbm: noise,
            transmitRateMbps: txRate
        )
    }

    /// Ejecuta una muestra completa de diagnóstico (Wi-Fi + latencia a gateway y DNS configurable).
    public func sampleDiagnostics(dnsTarget: String) async -> NetworkDiagnosticsSnapshot {
        let trimmedDNS = dnsTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDNS = trimmedDNS.isEmpty ? Self.defaultDNSTarget : trimmedDNS
        let wifi = sampleWiFi()
        let gatewayIP = Self.detectDefaultGatewayIPv4()

        async let gwLatencyTask: Double? = {
            guard let gw = gatewayIP else { return nil }
            return await Self.measureGatewayLatency(host: gw)
        }()
        async let dnsLatencyTask: Double? = Self.measureTCPLatency(host: effectiveDNS, port: 443, fallbackPort: 53)

        let gwMs = await gwLatencyTask
        let dnsMs = await dnsLatencyTask

        let (gatewayStats, dnsStats): (LatencyStats?, LatencyStats) = lock.withLock {
            if gatewayIP != lastGatewayIP {
                gatewayTracker.reset()
                lastGatewayIP = gatewayIP
            }
            if effectiveDNS != lastDNSTarget {
                dnsTracker.reset()
                lastDNSTarget = effectiveDNS
            }

            let gwStats: LatencyStats?
            if let gatewayIP {
                gatewayTracker.record(latencyMs: gwMs)
                gwStats = gatewayTracker.stats(target: gatewayIP, label: "Gateway local")
            } else {
                gwStats = nil
            }

            dnsTracker.record(latencyMs: dnsMs)
            let dStats = dnsTracker.stats(target: effectiveDNS, label: "DNS (\(effectiveDNS))")
            return (gwStats, dStats)
        }

        return NetworkDiagnosticsSnapshot(
            wifi: wifi,
            gatewayIP: gatewayIP,
            gatewayLatency: gatewayStats,
            dnsTarget: effectiveDNS,
            dnsLatency: dnsStats
        )
    }

    /// Consulta la IP pública bajo demanda (100% opt-in).
    public static func fetchPublicIP(session: URLSession? = nil) async throws -> String {
        let activeSession: URLSession
        let ownsSession: Bool
        if let session {
            activeSession = session
            ownsSession = false
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 5
            config.timeoutIntervalForResource = 6
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            activeSession = URLSession(configuration: config)
            ownsSession = true
        }
        defer {
            if ownsSession {
                activeSession.invalidateAndCancel()
            }
        }

        let endpoints = [
            URL(string: "https://api.ipify.org")!,
            URL(string: "https://icanhazip.com")!
        ]

        var lastError: Error = URLError(.cannotFindHost)
        for url in endpoints {
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 5
                request.setValue("MacPulse", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await activeSession.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    lastError = URLError(.badServerResponse)
                    continue
                }
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if isValidIPAddress(text) {
                    return text
                }
                lastError = URLError(.cannotParseResponse)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    public static func isValidIPAddress(_ candidate: String) -> Bool {
        guard !candidate.isEmpty, candidate.count <= 45 else { return false }
        var v4 = in_addr()
        if candidate.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
            return true
        }
        var v6 = in6_addr()
        if candidate.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 {
            return true
        }
        return false
    }

    // MARK: - Detección del Gateway IPv4 por defecto (sysctl NET_RT_DUMP)

    public static func detectDefaultGatewayIPv4() -> String? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0]
        var neededSize = 0
        guard sysctl(&mib, u_int(mib.count), nil, &neededSize, nil, 0) == 0, neededSize > 0 else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: neededSize + 1024)
        var actualSize = buffer.count
        let res = buffer.withUnsafeMutableBytes { rawBuf in
            sysctl(&mib, u_int(mib.count), rawBuf.baseAddress, &actualSize, nil, 0)
        }
        guard res == 0, actualSize > 0 else { return nil }

        let hdrSize = MemoryLayout<rt_msghdr>.size
        return buffer.withUnsafeBytes { rawBuf -> String? in
            guard let base = rawBuf.baseAddress else { return nil }
            let length = min(actualSize, rawBuf.count)
            var offset = 0

            while offset + hdrSize <= length {
                let rtm = base.advanced(by: offset).loadUnaligned(as: rt_msghdr.self)
                let msgLen = Int(rtm.rtm_msglen)
                guard msgLen >= hdrSize, offset + msgLen <= length else { break }
                defer { offset += msgLen }

                guard (rtm.rtm_flags & RTF_GATEWAY) != 0,
                    (rtm.rtm_addrs & RTA_DST) != 0,
                    (rtm.rtm_addrs & RTA_GATEWAY) != 0
                else {
                    continue
                }

                var addrOffset = offset + hdrSize
                var dstIsDefault = false
                var gatewayString: String?

                for bitIndex in 0..<8 {
                    let mask = Int32(1 << bitIndex)
                    guard (rtm.rtm_addrs & mask) != 0 else { continue }
                    guard addrOffset + MemoryLayout<sockaddr>.size <= offset + msgLen else { break }

                    let sa = base.advanced(by: addrOffset).loadUnaligned(as: sockaddr.self)
                    let saLen = Int(sa.sa_len)
                    let step = saLen > 0 ? ((saLen + 3) & ~3) : MemoryLayout<UInt32>.size

                    if sa.sa_family == UInt8(AF_INET), addrOffset + MemoryLayout<sockaddr_in>.size <= offset + msgLen {
                        var sin = base.advanced(by: addrOffset).loadUnaligned(as: sockaddr_in.self)
                        if mask == RTA_DST {
                            dstIsDefault = (sin.sin_addr.s_addr == 0)
                        } else if mask == RTA_GATEWAY {
                            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                            if inet_ntop(AF_INET, &sin.sin_addr, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
                                let len = ipBuf.firstIndex(of: 0) ?? ipBuf.count
                                let ip = String(decoding: ipBuf[..<len].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                                if !ip.isEmpty && ip != "0.0.0.0" {
                                    gatewayString = ip
                                }
                            }
                        }
                    }

                    addrOffset += step
                }

                if dstIsDefault, let gatewayString {
                    return gatewayString
                }
            }
            return nil
        }
    }

    // MARK: - Medición de latencia (ICMP no privilegiado para gateway + NWConnection TCP)

    private static func measureGatewayLatency(host: String) async -> Double? {
        if let icmpMs = await measureICMPLatency(host: host, timeoutSeconds: 1.2) {
            return icmpMs
        }
        return await measureTCPLatency(host: host, port: 80, fallbackPort: 53)
    }

    private static func measureICMPLatency(host: String, timeoutSeconds: Double) async -> Double? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let result = measureICMPLatencySync(host: host, timeoutSeconds: timeoutSeconds)
                continuation.resume(returning: result)
            }
        }
    }

    private static func measureICMPLatencySync(host: String, timeoutSeconds: Double) -> Double? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard host.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
            return nil
        }

        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard sock >= 0 else { return nil }
        defer { close(sock) }

        let sec = Int(timeoutSeconds)
        let usec = Int32((timeoutSeconds - Double(sec)) * 1_000_000.0)
        var tv = timeval(tv_sec: sec, tv_usec: usec)
        _ = withUnsafePointer(to: &tv) { ptr in
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        // Construir paquete ICMP Echo Request de 16 bytes
        let ident = UInt16.random(in: 1...UInt16.max)
        let seq: UInt16 = 1
        var packet = [UInt8](repeating: 0, count: 16)
        packet[0] = 8 // ICMP Echo Request
        packet[1] = 0 // Code
        packet[4] = UInt8(ident >> 8)
        packet[5] = UInt8(ident & 0xFF)
        packet[6] = UInt8(seq >> 8)
        packet[7] = UInt8(seq & 0xFF)
        let checksum = icmpChecksum(packet)
        packet[2] = UInt8(checksum >> 8)
        packet[3] = UInt8(checksum & 0xFF)

        let start = ContinuousClock.now
        let sent = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                sendto(sock, packet, packet.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { return nil }

        var recvBuf = [UInt8](repeating: 0, count: 256)
        let received = recv(sock, &recvBuf, recvBuf.count, 0)
        guard received > 0 else { return nil }

        let duration = start.duration(to: .now).components
        let ms = Double(duration.seconds) * 1000.0 + Double(duration.attoseconds) * 1e-15
        return max(0.05, ms)
    }

    private static func icmpChecksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            let word = (UInt32(bytes[i]) << 8) | UInt32(bytes[i + 1])
            sum &+= word
            i += 2
        }
        if i < bytes.count {
            sum &+= UInt32(bytes[i]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return ~UInt16(sum & 0xFFFF)
    }

    public static func measureTCPLatency(
        host: String,
        port: UInt16,
        fallbackPort: UInt16? = nil,
        timeoutSeconds: Double = 1.8
    ) async -> Double? {
        if let ms = await singleNWConnectRTT(host: host, port: port, timeoutSeconds: timeoutSeconds) {
            return ms
        }
        if let fallbackPort, fallbackPort != port {
            return await singleNWConnectRTT(host: host, port: fallbackPort, timeoutSeconds: timeoutSeconds)
        }
        return nil
    }

    private static func singleNWConnectRTT(host: String, port: UInt16, timeoutSeconds: Double) async -> Double? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let nwHost = NWEndpoint.Host(host)
        let params = NWParameters.tcp
        params.expiredDNSBehavior = .allow
        let connection = NWConnection(host: nwHost, port: nwPort, using: params)
        let queue = DispatchQueue(label: "com.macpulse.latency.\(host).\(port)", qos: .utility)

        final class OnceBox: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            private let continuation: CheckedContinuation<Double?, Never>
            private let start: ContinuousClock.Instant
            private let connection: NWConnection

            init(continuation: CheckedContinuation<Double?, Never>, start: ContinuousClock.Instant, connection: NWConnection) {
                self.continuation = continuation
                self.start = start
                self.connection = connection
            }

            func finish(success: Bool) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()

                let elapsedMs: Double?
                if success {
                    let comps = start.duration(to: .now).components
                    elapsedMs = max(0.05, Double(comps.seconds) * 1000.0 + Double(comps.attoseconds) * 1e-15)
                } else {
                    elapsedMs = nil
                }
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: elapsedMs)
            }
        }

        return await withCheckedContinuation { continuation in
            let box = OnceBox(continuation: continuation, start: .now, connection: connection)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    box.finish(success: true)
                case .failed(let error):
                    // Si el host responde activamente con ECONNREFUSED, el RTT de ida y vuelta es válido
                    if case .posix(let code) = error, code == .ECONNREFUSED {
                        box.finish(success: true)
                    } else {
                        box.finish(success: false)
                    }
                case .waiting(let error):
                    if case .posix(let code) = error, code == .ECONNREFUSED {
                        box.finish(success: true)
                    }
                case .cancelled:
                    box.finish(success: false)
                default:
                    break
                }
            }

            connection.start(queue: queue)

            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                box.finish(success: false)
            }
        }
    }

    // MARK: - Formateo CoreWLAN

    private static func bandLabel(for band: CWChannelBand?) -> String {
        guard let band else { return "—" }
        switch band {
        case .band2GHz: return "2.4 GHz"
        case .band5GHz: return "5 GHz"
        case .band6GHz: return "6 GHz"
        default: return "Desconocida"
        }
    }

    private static func channelWidthMHz(for width: CWChannelWidth?) -> Int? {
        guard let width else { return nil }
        switch width {
        case .width20MHz: return 20
        case .width40MHz: return 40
        case .width80MHz: return 80
        case .width160MHz: return 160
        default: return nil
        }
    }

    private static func phyModeLabel(for mode: CWPHYMode, band: CWChannelBand?) -> String {
        switch mode {
        case .mode11ax:
            return band == .band6GHz ? "Wi-Fi 6E (802.11ax)" : "Wi-Fi 6 (802.11ax)"
        case .mode11ac:
            return "Wi-Fi 5 (802.11ac)"
        case .mode11n:
            return "Wi-Fi 4 (802.11n)"
        case .mode11a:
            return "802.11a"
        case .mode11g:
            return "802.11g"
        case .mode11b:
            return "802.11b"
        case .modeNone:
            return "—"
        default:
            return "Wi-Fi 7 (802.11be)"
        }
    }
}
