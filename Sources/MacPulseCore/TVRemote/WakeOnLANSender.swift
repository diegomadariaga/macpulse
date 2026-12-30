import Darwin
import Foundation

/// Envía paquetes mágicos Wake-on-LAN (UDP puerto 9) para despertar televisores
/// Android TV / Google TV desde reposo profundo (STR).
public enum WakeOnLANSender {
    public static func parseMACAddress(_ raw: String) throws -> [UInt8] {
        let cleaned =
            raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ".", with: "")
            .uppercased()

        guard cleaned.count == 12 else {
            throw TVRemoteError.invalidMACAddress(raw)
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        var idx = cleaned.startIndex
        for _ in 0..<6 {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let byte = UInt8(cleaned[idx..<next], radix: 16) else {
                throw TVRemoteError.invalidMACAddress(raw)
            }
            bytes.append(byte)
            idx = next
        }
        return bytes
    }

    public static func normalizeMACAddress(_ raw: String) -> String? {
        guard let bytes = try? parseMACAddress(raw) else { return nil }
        return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public static func magicPacket(macAddress: String) throws -> Data {
        let macBytes = try parseMACAddress(macAddress)
        var packet = Data(repeating: 0xFF, count: 6)
        packet.reserveCapacity(102)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    public static func send(macAddress: String, targetHostIPv4: String? = nil, port: UInt16 = 9) throws {
        let packet = try magicPacket(macAddress: macAddress)

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw TVRemoteError.connectionClosed("No se pudo crear socket UDP para Wake-on-LAN.")
        }
        defer { Darwin.close(fd) }

        var broadcast: Int32 = 1
        if Darwin.setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size)) != 0 {
            let detail = String(cString: strerror(errno))
            throw TVRemoteError.connectionClosed("No se pudo habilitar broadcast UDP para Wake-on-LAN (\(detail)).")
        }

        var destinations = ["255.255.255.255"]
        if let ip = targetHostIPv4, let subnetBroadcast = deriveClassCBroadcast(from: ip), !destinations.contains(subnetBroadcast) {
            destinations.append(subnetBroadcast)
        }

        var sentCount = 0
        var lastErrno: Int32 = 0

        for dest in destinations {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            guard dest.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
                continue
            }
            let sent = packet.withUnsafeBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return withUnsafePointer(to: &addr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                        Darwin.sendto(fd, base, rawBuf.count, 0, sockAddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if sent >= 0 {
                sentCount += 1
            } else {
                lastErrno = errno
            }
        }

        if sentCount == 0 {
            if lastErrno == EPERM || lastErrno == EACCES {
                throw TVRemoteError.localNetworkDenied
            }
            let detail = lastErrno != 0 ? String(cString: strerror(lastErrno)) : "sin destinos IPv4 válidos"
            throw TVRemoteError.connectionClosed("No se pudo enviar el paquete Wake-on-LAN (\(detail)).")
        }
    }

    private static func deriveClassCBroadcast(from ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return "\(parts[0]).\(parts[1]).\(parts[2]).255"
    }
}
