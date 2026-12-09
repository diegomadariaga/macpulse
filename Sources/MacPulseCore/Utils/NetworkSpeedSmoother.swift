import Foundation

/// Suaviza las lecturas instantáneas de velocidad de red para visualización:
/// - Promedio móvil de `windowSize` muestras (por defecto 3 s a 1 Hz)
/// - Umbral de ruido (`< noiseFloorBytesPerSec` se muestra como 0)
/// - Cadencia de publicación configurable (`refreshIntervalTicks`: 1, 2 o 3 s)
public struct NetworkSpeedSmoother: Sendable {
    public let windowSize: Int
    public let noiseFloorBytesPerSec: Double
    public var refreshIntervalTicks: Int {
        didSet {
            refreshIntervalTicks = Self.clampInterval(refreshIntervalTicks)
        }
    }

    private var downloadWindow: RingBuffer<Double>
    private var uploadWindow: RingBuffer<Double>
    private var ticksSincePublish: Int = 0
    private var hasPublishedInitial: Bool = false

    public private(set) var displayedDownloadBytesPerSec: Double = 0
    public private(set) var displayedUploadBytesPerSec: Double = 0

    public init(
        windowSize: Int = 3,
        noiseFloorBytesPerSec: Double = 1024.0,
        refreshIntervalTicks: Int = 2
    ) {
        let safeWindow = max(1, windowSize)
        self.windowSize = safeWindow
        self.noiseFloorBytesPerSec = max(0, noiseFloorBytesPerSec)
        self.refreshIntervalTicks = Self.clampInterval(refreshIntervalTicks)
        self.downloadWindow = RingBuffer<Double>(capacity: safeWindow)
        self.uploadWindow = RingBuffer<Double>(capacity: safeWindow)
    }

    /// Registra una nueva muestra instantánea (1 Hz) y actualiza el valor visible
    /// según la cadencia configurada. Devuelve `true` si el valor visible cambió.
    @discardableResult
    public mutating func record(download: Double, upload: Double, forcePublish: Bool = false) -> Bool {
        downloadWindow.append(max(0, download))
        uploadWindow.append(max(0, upload))
        ticksSincePublish += 1

        if forcePublish || !hasPublishedInitial || ticksSincePublish >= refreshIntervalTicks {
            return publishCurrentAverage()
        }
        return false
    }

    /// Publica de inmediato el promedio actual (útil al cambiar la cadencia en Ajustes).
    @discardableResult
    public mutating func publishCurrentAverage() -> Bool {
        let nextDown = applyNoiseFloor(average(of: downloadWindow.elements))
        let nextUp = applyNoiseFloor(average(of: uploadWindow.elements))
        let changed = nextDown != displayedDownloadBytesPerSec || nextUp != displayedUploadBytesPerSec
        displayedDownloadBytesPerSec = nextDown
        displayedUploadBytesPerSec = nextUp
        ticksSincePublish = 0
        hasPublishedInitial = true
        return changed
    }

    private func average(of values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sum = values.reduce(0, +)
        return sum / Double(values.count)
    }

    private func applyNoiseFloor(_ value: Double) -> Double {
        value < noiseFloorBytesPerSec ? 0 : value
    }

    public static func clampInterval(_ value: Int) -> Int {
        min(3, max(1, value))
    }
}
