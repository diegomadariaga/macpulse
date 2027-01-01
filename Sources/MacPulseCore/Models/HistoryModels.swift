import Foundation

public enum HistoryWindow: String, CaseIterable, Identifiable, Sendable, Equatable, Hashable {
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case oneHour = "1h"

    public var id: String { rawValue }

    public var label: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .oneMinute: return "último minuto"
        case .fiveMinutes: return "últimos 5 min"
        case .fifteenMinutes: return "últimos 15 min"
        case .oneHour: return "última hora"
        }
    }

    /// Intervalo aproximado en segundos entre dos puntos consecutivos de esta ventana.
    public var sampleIntervalSeconds: Double {
        switch self {
        case .oneMinute: return 1.0
        case .fiveMinutes, .fifteenMinutes, .oneHour: return Double(MetricHistoryBuffer.coarseBucketSize)
        }
    }

    /// Número máximo de puntos que cubre esta ventana.
    public var maxPoints: Int {
        switch self {
        case .oneMinute: return 60
        case .fiveMinutes: return 20
        case .fifteenMinutes: return 60
        case .oneHour: return 240
        }
    }
}

/// Buffer dual ligero por métrica:
/// - `fine`: 60 muestras a 1 Hz (1 minuto exacto)
/// - `coarse`: 240 muestras agregadas cada 15 s (1 hora completa en < 2 KB de RAM)
public struct MetricHistoryBuffer: Sendable {
    public static let fineCapacity: Int = 60
    public static let coarseBucketSize: Int = 15
    public static let coarseCapacity: Int = 240

    public private(set) var fine: RingBuffer<Double>
    public private(set) var coarse: RingBuffer<Double>
    private var bucketSum: Double = 0
    private var bucketCount: Int = 0

    public init() {
        self.fine = RingBuffer<Double>(capacity: Self.fineCapacity)
        self.coarse = RingBuffer<Double>(capacity: Self.coarseCapacity)
    }

    public mutating func append(_ value: Double) {
        let safeValue = value.isFinite ? value : 0
        fine.append(safeValue)

        bucketSum += safeValue
        bucketCount += 1
        if bucketCount >= Self.coarseBucketSize {
            let avg = bucketSum / Double(bucketCount)
            coarse.append(avg)
            bucketSum = 0
            bucketCount = 0
        }
    }

    public var isEmpty: Bool {
        fine.isEmpty && coarse.isEmpty
    }

    public var latest: Double? {
        fine.latest ?? coarse.latest
    }

    public mutating func removeAll() {
        fine.removeAll()
        coarse.removeAll()
        bucketSum = 0
        bucketCount = 0
    }

    public mutating func replaceFine(_ newFine: RingBuffer<Double>) {
        fine = newFine
    }

    /// Devuelve la serie temporal para la ventana solicitada en orden cronológico (antiguo → reciente).
    public func values(for window: HistoryWindow) -> [Double] {
        switch window {
        case .oneMinute:
            return fine.elements
        case .fiveMinutes, .fifteenMinutes, .oneHour:
            var points = coarse.elements
            if bucketCount > 0 {
                points.append(bucketSum / Double(bucketCount))
            }
            let limit = window.maxPoints
            if points.count > limit {
                return Array(points.suffix(limit))
            }
            return points
        }
    }
}
