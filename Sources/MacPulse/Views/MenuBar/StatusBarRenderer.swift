import AppKit
import MacPulseCore

@MainActor
enum StatusBarRenderer {
    enum RenderResult {
        case unchanged
        case fallbackIcon
        case rendered(image: NSImage, width: CGFloat)
    }

    private static let height: CGFloat = 22
    private static let horizontalPadding: CGFloat = 1
    private static let columnSpacing: CGFloat = 5
    private static let arrowWidth: CGFloat = 8
    private static let networkColumnWidth: CGFloat = {
        let samples: [NSString] = ["99.9 MB/s", "999 KB/s", "9.99 GB/s", "99.9 Mbps", "999 Kbps", "9.99 Gbps"]
        let maxSpeedW = samples.map { $0.size(withAttributes: speedAttrs).width }.max() ?? 50
        return max(60, ceil(arrowWidth + 2 + maxSpeedW))
    }()
    private static let metricColumnWidth: CGFloat = {
        let valueW = ("100%" as NSString).size(withAttributes: valueAttrs).width
        let labelW = ("SSD" as NSString).size(withAttributes: labelAttrs).width
        return max(31, ceil(max(valueW, labelW)) + 3)
    }()
    private static let powerColumnWidth: CGFloat = {
        let valueW = ("99.9W" as NSString).size(withAttributes: valueAttrs).width
        let labelW = ("PWR" as NSString).size(withAttributes: labelAttrs).width
        return max(34, ceil(max(valueW, labelW)) + 3)
    }()

    // Pre-construir fuentes, estilos y diccionarios de atributos una sola vez
    private static let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
    private static let arrowFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)
    private static let labelFont = NSFont.systemFont(ofSize: 7.0, weight: .bold)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)

    private static let rightAlign: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byClipping
        return style
    }()

    private static let centerAlign: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byClipping
        return style
    }()

    private static let leftAlign: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = .byClipping
        return style
    }()

    private static let arrowAttrs: [NSAttributedString.Key: Any] = [
        .font: arrowFont,
        .foregroundColor: NSColor.black.withAlphaComponent(0.75),
        .paragraphStyle: leftAlign
    ]

    private static let speedAttrs: [NSAttributedString.Key: Any] = [
        .font: speedFont,
        .foregroundColor: NSColor.black,
        .paragraphStyle: rightAlign
    ]

    private static let labelAttrs: [NSAttributedString.Key: Any] = [
        .font: labelFont,
        .foregroundColor: NSColor.black.withAlphaComponent(0.68),
        .paragraphStyle: centerAlign
    ]

    private static let valueAttrs: [NSAttributedString.Key: Any] = [
        .font: valueFont,
        .foregroundColor: NSColor.black,
        .paragraphStyle: centerAlign
    ]

    private static let downArrow: NSString = "↓"
    private static let upArrow: NSString = "↑"

    private struct Column: Equatable {
        enum Kind: Equatable {
            case network(down: String, up: String)
            case metric(label: String, value: String)
        }
        let kind: Kind
        let width: CGFloat
    }

    private static var lastColumns: [Column]?
    private static var lastScale: CGFloat = 0

    static func renderIfNeeded(appState: AppState, backingScale: CGFloat) -> RenderResult {
        let config = appState.menuBarConfig
        guard config.hasAnyEnabled else {
            if lastColumns?.isEmpty == true {
                return .unchanged
            }
            lastColumns = []
            lastScale = backingScale
            return .fallbackIcon
        }

        var columns: [Column] = []
        columns.reserveCapacity(7)

        if config.showNetwork {
            columns.append(
                Column(
                    kind: .network(
                        down: Formatting.compactSpeed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit),
                        up: Formatting.compactSpeed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit)
                    ),
                    width: networkColumnWidth
                ))
        }
        if config.showCPU {
            columns.append(
                Column(
                    kind: .metric(label: "CPU", value: Formatting.percent(appState.cpu.totalUsage)),
                    width: metricColumnWidth
                ))
        }
        if config.showGPU {
            columns.append(
                Column(
                    kind: .metric(label: "GPU", value: Formatting.percent(appState.gpu.deviceUtilization)),
                    width: metricColumnWidth
                ))
        }
        if config.showMemory {
            columns.append(
                Column(
                    kind: .metric(label: "RAM", value: Formatting.percent(appState.memory.usagePercent)),
                    width: metricColumnWidth
                ))
        }
        if config.showDisk {
            let diskPct = appState.storage.rootVolume.map { Formatting.percent($0.usagePercent) } ?? "—"
            columns.append(
                Column(
                    kind: .metric(label: "SSD", value: diskPct),
                    width: metricColumnWidth
                ))
        }
        if config.showPower {
            let wattsText = appState.effectiveSystemPowerWatts.map { Formatting.compactWatts($0) } ?? "—"
            columns.append(
                Column(
                    kind: .metric(label: "PWR", value: wattsText),
                    width: powerColumnWidth
                ))
        }
        if config.showBattery {
            let batText = appState.powerThermal.hasBattery ? Formatting.percent(appState.powerThermal.chargePercent) : "AC"
            columns.append(
                Column(
                    kind: .metric(label: "BAT", value: batText),
                    width: metricColumnWidth
                ))
        }

        guard !columns.isEmpty else {
            if lastColumns?.isEmpty == true {
                return .unchanged
            }
            lastColumns = []
            lastScale = backingScale
            return .fallbackIcon
        }

        let scale = max(1.0, backingScale)
        if lastColumns == columns && lastScale == scale {
            return .unchanged
        }

        let columnsWidth =
            columns.reduce(CGFloat(0)) { $0 + $1.width }
            + CGFloat(max(0, columns.count - 1)) * columnSpacing
        let totalWidth = ceil(columnsWidth + horizontalPadding * 2)
        let size = NSSize(width: totalWidth, height: height)

        guard let image = rasterize(columns: columns, size: size, scale: scale) else {
            return .unchanged
        }

        lastColumns = columns
        lastScale = scale
        return .rendered(image: image, width: totalWidth)
    }

    /// Rasteriza una única vez a NSBitmapImageRep para que los replicantes de NSStatusItem
    /// solo copien píxeles en vez de re-ejecutar CoreText en cada redibujo.
    private static func rasterize(columns: [Column], size: NSSize, scale: CGFloat) -> NSImage? {
        let pixelWidth = max(1, Int(ceil(size.width * scale)))
        let pixelHeight = max(1, Int(ceil(size.height * scale)))

        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        else {
            return nil
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.current = context
        context.shouldAntialias = true

        var x = horizontalPadding
        for column in columns {
            switch column.kind {
            case let .network(down, up):
                downArrow.draw(
                    in: NSRect(x: x, y: 11.0, width: arrowWidth, height: 10.5),
                    withAttributes: arrowAttrs
                )
                (down as NSString).draw(
                    in: NSRect(x: x + arrowWidth, y: 11.0, width: column.width - arrowWidth, height: 10.5),
                    withAttributes: speedAttrs
                )

                upArrow.draw(
                    in: NSRect(x: x, y: 0.75, width: arrowWidth, height: 10.5),
                    withAttributes: arrowAttrs
                )
                (up as NSString).draw(
                    in: NSRect(x: x + arrowWidth, y: 0.75, width: column.width - arrowWidth, height: 10.5),
                    withAttributes: speedAttrs
                )

            case let .metric(label, value):
                (label as NSString).draw(
                    in: NSRect(x: x, y: 11.5, width: column.width, height: 9.5),
                    withAttributes: labelAttrs
                )
                (value as NSString).draw(
                    in: NSRect(x: x, y: 0.5, width: column.width, height: 10.5),
                    withAttributes: valueAttrs
                )
            }

            x += column.width + columnSpacing
        }

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}
