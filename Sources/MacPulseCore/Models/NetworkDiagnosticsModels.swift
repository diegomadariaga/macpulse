import Foundation

public struct WiFiDetails: Sendable, Equatable {
    public let interfaceName: String
    public let phyMode: String
    public let band: String
    public let channelNumber: Int?
    public let channelWidthMHz: Int?
    public let rssiDbm: Int
    public let noiseDbm: Int
    public let transmitRateMbps: Double

    public var snrDb: Int {
        rssiDbm - noiseDbm
    }

    public var signalQualityLabel: String {
        if rssiDbm >= -55 {
            return "Excelente"
        } else if rssiDbm >= -67 {
            return "Buena"
        } else if rssiDbm >= -75 {
            return "Regular"
        } else {
            return "Débil"
        }
    }

    public init(
        interfaceName: String,
        phyMode: String,
        band: String,
        channelNumber: Int?,
        channelWidthMHz: Int?,
        rssiDbm: Int,
        noiseDbm: Int,
        transmitRateMbps: Double
    ) {
        self.interfaceName = interfaceName
        self.phyMode = phyMode
        self.band = band
        self.channelNumber = channelNumber
        self.channelWidthMHz = channelWidthMHz
        self.rssiDbm = rssiDbm
        self.noiseDbm = noiseDbm
        self.transmitRateMbps = transmitRateMbps
    }
}

public struct LatencyStats: Sendable, Equatable {
    public let target: String
    public let label: String
    public let latestMs: Double?
    public let averageMs: Double?
    public let minMs: Double?
    public let maxMs: Double?
    public let jitterMs: Double?
    public let samples: [Double]
    public let isReachable: Bool

    public init(
        target: String,
        label: String,
        latestMs: Double?,
        averageMs: Double?,
        minMs: Double?,
        maxMs: Double?,
        jitterMs: Double?,
        samples: [Double],
        isReachable: Bool
    ) {
        self.target = target
        self.label = label
        self.latestMs = latestMs
        self.averageMs = averageMs
        self.minMs = minMs
        self.maxMs = maxMs
        self.jitterMs = jitterMs
        self.samples = samples
        self.isReachable = isReachable
    }
}

public struct NetworkDiagnosticsSnapshot: Sendable, Equatable {
    public let wifi: WiFiDetails?
    public let gatewayIP: String?
    public let gatewayLatency: LatencyStats?
    public let dnsTarget: String
    public let dnsLatency: LatencyStats?

    public static let empty = NetworkDiagnosticsSnapshot(
        wifi: nil,
        gatewayIP: nil,
        gatewayLatency: nil,
        dnsTarget: "1.1.1.1",
        dnsLatency: nil
    )

    public init(
        wifi: WiFiDetails?,
        gatewayIP: String?,
        gatewayLatency: LatencyStats?,
        dnsTarget: String,
        dnsLatency: LatencyStats?
    ) {
        self.wifi = wifi
        self.gatewayIP = gatewayIP
        self.gatewayLatency = gatewayLatency
        self.dnsTarget = dnsTarget
        self.dnsLatency = dnsLatency
    }
}

public enum PublicIPState: Sendable, Equatable {
    case idle
    case loading
    case loaded(String)
    case failed(String)
}

public struct InterfaceTrafficTotal: Codable, Sendable, Equatable, Identifiable {
    public var id: String { interfaceName }
    public let interfaceName: String
    public var downloadBytes: UInt64
    public var uploadBytes: UInt64

    public var totalBytes: UInt64 {
        downloadBytes &+ uploadBytes
    }

    public init(interfaceName: String, downloadBytes: UInt64, uploadBytes: UInt64) {
        self.interfaceName = interfaceName
        self.downloadBytes = downloadBytes
        self.uploadBytes = uploadBytes
    }
}

public struct NetworkUsageSummary: Sendable, Equatable {
    public let todayKey: String
    public let monthKey: String
    public let todayDownloadBytes: UInt64
    public let todayUploadBytes: UInt64
    public let monthDownloadBytes: UInt64
    public let monthUploadBytes: UInt64
    public let todayByInterface: [InterfaceTrafficTotal]
    public let monthByInterface: [InterfaceTrafficTotal]

    public static let empty = NetworkUsageSummary(
        todayKey: "",
        monthKey: "",
        todayDownloadBytes: 0,
        todayUploadBytes: 0,
        monthDownloadBytes: 0,
        monthUploadBytes: 0,
        todayByInterface: [],
        monthByInterface: []
    )

    public init(
        todayKey: String,
        monthKey: String,
        todayDownloadBytes: UInt64,
        todayUploadBytes: UInt64,
        monthDownloadBytes: UInt64,
        monthUploadBytes: UInt64,
        todayByInterface: [InterfaceTrafficTotal],
        monthByInterface: [InterfaceTrafficTotal]
    ) {
        self.todayKey = todayKey
        self.monthKey = monthKey
        self.todayDownloadBytes = todayDownloadBytes
        self.todayUploadBytes = todayUploadBytes
        self.monthDownloadBytes = monthDownloadBytes
        self.monthUploadBytes = monthUploadBytes
        self.todayByInterface = todayByInterface
        self.monthByInterface = monthByInterface
    }
}

public struct LatencyTracker: Sendable {
    private var samples: RingBuffer<Double>
    private var consecutiveFailures: Int = 0
    private var lastSampleWasSuccess: Bool = false

    public init(capacity: Int = 60) {
        self.samples = RingBuffer<Double>(capacity: capacity)
    }

    public mutating func record(latencyMs: Double?) {
        if let ms = latencyMs, ms.isFinite, ms >= 0 {
            samples.append(ms)
            consecutiveFailures = 0
            lastSampleWasSuccess = true
        } else {
            consecutiveFailures += 1
            lastSampleWasSuccess = false
        }
    }

    public mutating func reset() {
        samples.removeAll()
        consecutiveFailures = 0
        lastSampleWasSuccess = false
    }

    public func stats(target: String, label: String) -> LatencyStats {
        let values = samples.elements
        guard !values.isEmpty else {
            return LatencyStats(
                target: target,
                label: label,
                latestMs: nil,
                averageMs: nil,
                minMs: nil,
                maxMs: nil,
                jitterMs: nil,
                samples: [],
                isReachable: false
            )
        }

        let sum = values.reduce(0.0, +)
        let avg = sum / Double(values.count)
        let minVal = values.min()
        let maxVal = values.max()

        let jitter: Double?
        if values.count >= 2 {
            var diffSum = 0.0
            for i in 1..<values.count {
                diffSum += abs(values[i] - values[i - 1])
            }
            jitter = diffSum / Double(values.count - 1)
        } else {
            jitter = 0
        }

        return LatencyStats(
            target: target,
            label: label,
            latestMs: lastSampleWasSuccess ? values.last : nil,
            averageMs: avg,
            minMs: minVal,
            maxMs: maxVal,
            jitterMs: jitter,
            samples: values,
            isReachable: lastSampleWasSuccess || consecutiveFailures < 3
        )
    }
}
