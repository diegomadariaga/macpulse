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
    private static let barWidth: CGFloat = 5
    private static let barGap: CGFloat = 3
    private static let sparklineWidth: CGFloat = 24
    private static let sparklineHeight: CGFloat = 18

    private static let networkColumnWidth: CGFloat = {
        let samples: [NSString] = ["99.9 MB/s", "999 KB/s", "9.99 GB/s", "99.9 Mbps", "999 Kbps", "9.99 Gbps"]
        let maxSpeedW = samples.map { $0.size(withAttributes: baseSpeedAttrs).width }.max() ?? 50
        return max(60, ceil(arrowWidth + 2 + maxSpeedW))
    }()

    private static let networkNoArrowColumnWidth: CGFloat = {
        let samples: [NSString] = ["99.9 MB/s", "999 KB/s", "9.99 GB/s", "99.9 Mbps", "999 Kbps", "9.99 Gbps"]
        let maxSpeedW = samples.map { $0.size(withAttributes: baseSpeedAttrs).width }.max() ?? 50
        return max(52, ceil(maxSpeedW + 2))
    }()

    private static let metricColumnWidth: CGFloat = {
        let valueW = ("100%" as NSString).size(withAttributes: baseValueAttrs).width
        let labelW = ("SSD" as NSString).size(withAttributes: baseLabelAttrs).width
        return max(31, ceil(max(valueW, labelW)) + 3)
    }()

    private static let powerColumnWidth: CGFloat = {
        let valueW = ("99.9W" as NSString).size(withAttributes: baseValueAttrs).width
        let labelW = ("PWR" as NSString).size(withAttributes: baseLabelAttrs).width
        return max(34, ceil(max(valueW, labelW)) + 3)
    }()

    private static let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
    private static let arrowFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)
    private static let labelFont = NSFont.systemFont(ofSize: 7.0, weight: .bold)
    private static let microLabelFont = NSFont.systemFont(ofSize: 6.0, weight: .bold)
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

    private static let baseSpeedAttrs: [NSAttributedString.Key: Any] = [
        .font: speedFont,
        .foregroundColor: NSColor.black,
        .paragraphStyle: rightAlign
    ]

    private static let baseLabelAttrs: [NSAttributedString.Key: Any] = [
        .font: labelFont,
        .foregroundColor: NSColor.black.withAlphaComponent(0.68),
        .paragraphStyle: centerAlign
    ]

    private static let baseValueAttrs: [NSAttributedString.Key: Any] = [
        .font: valueFont,
        .foregroundColor: NSColor.black,
        .paragraphStyle: centerAlign
    ]

    private static let downArrow: NSString = "↓"
    private static let upArrow: NSString = "↑"

    private struct Column: Equatable {
        enum Kind: Equatable {
            case networkDual(down: String, up: String, showArrows: Bool)
            case networkSingle(arrow: String?, speed: String)
            case metricText(label: String, value: String)
            case metricBar(label: String, value: String, fraction: Int) // 0...100
            case sparkline(label: String, samples: [UInt8], secondarySamples: [UInt8]?) // quantized 0...100
        }
        let kind: Kind
        let width: CGFloat
        let severity: MenuBarAlertSeverity
    }

    private static var lastColumns: [Column]?
    private static var lastScale: CGFloat = 0
    private static var lastIsDark: Bool = false

    static func renderIfNeeded(appState: AppState, backingScale: CGFloat, isDarkAppearance: Bool = false) -> RenderResult {
        let config = appState.menuBarConfig
        let ordered = config.enabledOrderedMetrics
        guard !ordered.isEmpty else {
            if lastColumns?.isEmpty == true {
                return .unchanged
            }
            lastColumns = []
            lastScale = backingScale
            return .fallbackIcon
        }

        var columns: [Column] = []
        columns.reserveCapacity(ordered.count)

        for metric in ordered {
            let style = config.style(for: metric)
            let severity: MenuBarAlertSeverity = config.enableAlertColors ? appState.alertSeverity(for: metric) : .none
            if let column = makeColumn(metric: metric, style: style, severity: severity, appState: appState) {
                columns.append(column)
            }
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
        let hasAnyAlert = columns.contains { $0.severity != .none }
        let effectiveDark = hasAnyAlert ? isDarkAppearance : false

        if lastColumns == columns && lastScale == scale && lastIsDark == effectiveDark {
            return .unchanged
        }

        let columnsWidth =
            columns.reduce(CGFloat(0)) { $0 + $1.width }
            + CGFloat(max(0, columns.count - 1)) * columnSpacing
        let totalWidth = ceil(columnsWidth + horizontalPadding * 2)
        let size = NSSize(width: totalWidth, height: height)

        guard let image = rasterize(columns: columns, size: size, scale: scale, hasAnyAlert: hasAnyAlert, isDarkAppearance: effectiveDark)
        else {
            return .unchanged
        }

        lastColumns = columns
        lastScale = scale
        lastIsDark = effectiveDark
        return .rendered(image: image, width: totalWidth)
    }

    private static func makeColumn(
        metric: MenuBarMetric,
        style: MenuBarMetricStyle,
        severity: MenuBarAlertSeverity,
        appState: AppState
    ) -> Column? {
        let config = appState.menuBarConfig

        switch metric {
        case .network:
            if style == .sparkline {
                let downVals = Array(appState.networkDownloadHistory.elements.suffix(24))
                let upVals = Array(appState.networkUploadHistory.elements.suffix(24))
                let peak = max(downVals.max() ?? 0, upVals.max() ?? 0, 64 * 1024)
                let qDown = quantize(downVals, maxValue: peak)
                let qUp = quantize(upVals, maxValue: peak)
                return Column(
                    kind: .sparkline(label: "NET", samples: qDown, secondarySamples: qUp),
                    width: sparklineWidth,
                    severity: severity
                )
            }
            let fixed = config.fixedNetworkUnit
            let down = Formatting.compactSpeed(appState.network.downloadBytesPerSec, unit: appState.networkSpeedUnit, fixedUnit: fixed)
            let up = Formatting.compactSpeed(appState.network.uploadBytesPerSec, unit: appState.networkSpeedUnit, fixedUnit: fixed)
            switch config.networkDisplayMode {
            case .both:
                return Column(
                    kind: .networkDual(down: down, up: up, showArrows: true),
                    width: networkColumnWidth,
                    severity: severity
                )
            case .hideArrows:
                return Column(
                    kind: .networkDual(down: down, up: up, showArrows: false),
                    width: networkNoArrowColumnWidth,
                    severity: severity
                )
            case .activeOnly:
                let downActive = appState.network.downloadBytesPerSec >= 1
                let upActive = appState.network.uploadBytesPerSec >= 1
                if downActive && upActive {
                    return Column(
                        kind: .networkDual(down: down, up: up, showArrows: true),
                        width: networkColumnWidth,
                        severity: severity
                    )
                } else if upActive {
                    return Column(
                        kind: .networkSingle(arrow: "↑", speed: up),
                        width: networkColumnWidth,
                        severity: severity
                    )
                } else {
                    return Column(
                        kind: .networkSingle(arrow: "↓", speed: down),
                        width: networkColumnWidth,
                        severity: severity
                    )
                }
            }

        case .cpu:
            let pct = appState.cpu.totalUsage
            let valueText = Formatting.percent(pct)
            switch style {
            case .text:
                return Column(kind: .metricText(label: "CPU", value: valueText), width: metricColumnWidth, severity: severity)
            case .bar:
                return Column(
                    kind: .metricBar(label: "CPU", value: valueText, fraction: clampPercent(pct)),
                    width: barWidth + barGap + metricColumnWidth,
                    severity: severity
                )
            case .sparkline:
                let vals = Array(appState.cpuHistory.elements.suffix(24))
                return Column(
                    kind: .sparkline(label: "CPU", samples: quantize(vals, maxValue: 100), secondarySamples: nil),
                    width: sparklineWidth,
                    severity: severity
                )
            }

        case .gpu:
            let pct = appState.gpu.deviceUtilization
            let valueText = Formatting.percent(pct)
            switch style {
            case .text:
                return Column(kind: .metricText(label: "GPU", value: valueText), width: metricColumnWidth, severity: severity)
            case .bar:
                return Column(
                    kind: .metricBar(label: "GPU", value: valueText, fraction: clampPercent(pct)),
                    width: barWidth + barGap + metricColumnWidth,
                    severity: severity
                )
            case .sparkline:
                let vals = Array(appState.gpuHistory.elements.suffix(24))
                return Column(
                    kind: .sparkline(label: "GPU", samples: quantize(vals, maxValue: 100), secondarySamples: nil),
                    width: sparklineWidth,
                    severity: severity
                )
            }

        case .memory:
            let pct = appState.memory.usagePercent
            let valueText = Formatting.percent(pct)
            switch style {
            case .text:
                return Column(kind: .metricText(label: "RAM", value: valueText), width: metricColumnWidth, severity: severity)
            case .bar:
                return Column(
                    kind: .metricBar(label: "RAM", value: valueText, fraction: clampPercent(pct)),
                    width: barWidth + barGap + metricColumnWidth,
                    severity: severity
                )
            case .sparkline:
                let vals = Array(appState.memoryHistory.elements.suffix(24))
                return Column(
                    kind: .sparkline(label: "RAM", samples: quantize(vals, maxValue: 100), secondarySamples: nil),
                    width: sparklineWidth,
                    severity: severity
                )
            }

        case .disk:
            let root = appState.storage.rootVolume
            let pct = root?.usagePercent ?? 0
            let valueText = root.map { Formatting.percent($0.usagePercent) } ?? "—"
            switch style {
            case .bar:
                return Column(
                    kind: .metricBar(label: "SSD", value: valueText, fraction: clampPercent(pct)),
                    width: barWidth + barGap + metricColumnWidth,
                    severity: severity
                )
            case .text, .sparkline:
                return Column(kind: .metricText(label: "SSD", value: valueText), width: metricColumnWidth, severity: severity)
            }

        case .power:
            let watts = appState.effectiveSystemPowerWatts
            let valueText = watts.map { Formatting.compactWatts($0) } ?? "—"
            switch style {
            case .text:
                return Column(kind: .metricText(label: "PWR", value: valueText), width: powerColumnWidth, severity: severity)
            case .bar:
                let ceiling = max(35.0, (appState.powerWattsHistory.elements.max() ?? 35.0))
                let frac = watts.map { clampPercent(($0 / ceiling) * 100.0) } ?? 0
                return Column(
                    kind: .metricBar(label: "PWR", value: valueText, fraction: frac),
                    width: barWidth + barGap + powerColumnWidth,
                    severity: severity
                )
            case .sparkline:
                let vals = Array(appState.powerWattsHistory.elements.suffix(24))
                let peak = max(15.0, (vals.max() ?? 0) * 1.15)
                return Column(
                    kind: .sparkline(label: "W", samples: quantize(vals, maxValue: peak), secondarySamples: nil),
                    width: sparklineWidth,
                    severity: severity
                )
            }

        case .battery:
            let hasBat = appState.powerThermal.hasBattery
            let pct = hasBat ? appState.powerThermal.chargePercent : 100
            let valueText = hasBat ? Formatting.percent(pct) : "AC"
            switch style {
            case .bar:
                return Column(
                    kind: .metricBar(label: "BAT", value: valueText, fraction: clampPercent(pct)),
                    width: barWidth + barGap + metricColumnWidth,
                    severity: severity
                )
            case .text, .sparkline:
                return Column(kind: .metricText(label: "BAT", value: valueText), width: metricColumnWidth, severity: severity)
            }
        }
    }

    private static func clampPercent(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(100, max(0, value)).rounded(.toNearestOrEven))
    }

    private static func quantize(_ values: [Double], maxValue: Double) -> [UInt8] {
        let ceiling = max(0.001, maxValue)
        return values.map { val in
            let norm = val.isFinite ? min(1.0, max(0.0, val / ceiling)) : 0.0
            return UInt8((norm * 100.0).rounded())
        }
    }

    private static func foregroundColor(for severity: MenuBarAlertSeverity, hasAnyAlert: Bool, isDark: Bool) -> NSColor {
        guard hasAnyAlert else { return .black }
        switch severity {
        case .none:
            return isDark ? .white : .black
        case .warning:
            return .systemOrange
        case .critical:
            return .systemRed
        }
    }

    /// Rasteriza una única vez a NSBitmapImageRep para que los replicantes de NSStatusItem
    /// solo copien píxeles en vez de re-ejecutar CoreText en cada redibujo.
    private static func rasterize(
        columns: [Column],
        size: NSSize,
        scale: CGFloat,
        hasAnyAlert: Bool,
        isDarkAppearance: Bool
    ) -> NSImage? {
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
            let color = foregroundColor(for: column.severity, hasAnyAlert: hasAnyAlert, isDark: isDarkAppearance)
            let labelAlpha: CGFloat = column.severity == .none ? 0.68 : 0.85

            let arrowAttrs: [NSAttributedString.Key: Any] = [
                .font: arrowFont,
                .foregroundColor: color.withAlphaComponent(0.78),
                .paragraphStyle: leftAlign
            ]
            let speedAttrs: [NSAttributedString.Key: Any] = [
                .font: speedFont,
                .foregroundColor: color,
                .paragraphStyle: rightAlign
            ]
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: labelFont,
                .foregroundColor: color.withAlphaComponent(labelAlpha),
                .paragraphStyle: centerAlign
            ]
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: valueFont,
                .foregroundColor: color,
                .paragraphStyle: centerAlign
            ]

            switch column.kind {
            case let .networkDual(down, up, showArrows):
                if showArrows {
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
                } else {
                    (down as NSString).draw(
                        in: NSRect(x: x, y: 11.0, width: column.width, height: 10.5),
                        withAttributes: speedAttrs
                    )
                    (up as NSString).draw(
                        in: NSRect(x: x, y: 0.75, width: column.width, height: 10.5),
                        withAttributes: speedAttrs
                    )
                }

            case let .networkSingle(arrow, speed):
                let yOffset: CGFloat = 5.5
                if let arrow {
                    (arrow as NSString).draw(
                        in: NSRect(x: x, y: yOffset, width: arrowWidth, height: 11.0),
                        withAttributes: arrowAttrs
                    )
                    (speed as NSString).draw(
                        in: NSRect(x: x + arrowWidth, y: yOffset, width: column.width - arrowWidth, height: 11.0),
                        withAttributes: speedAttrs
                    )
                } else {
                    (speed as NSString).draw(
                        in: NSRect(x: x, y: yOffset, width: column.width, height: 11.0),
                        withAttributes: speedAttrs
                    )
                }

            case let .metricText(label, value):
                (label as NSString).draw(
                    in: NSRect(x: x, y: 11.5, width: column.width, height: 9.5),
                    withAttributes: labelAttrs
                )
                (value as NSString).draw(
                    in: NSRect(x: x, y: 0.5, width: column.width, height: 10.5),
                    withAttributes: valueAttrs
                )

            case let .metricBar(label, value, fraction):
                let barRect = NSRect(x: x, y: 3.0, width: barWidth, height: 16.0)
                let trackPath = NSBezierPath(roundedRect: barRect, xRadius: 2.0, yRadius: 2.0)
                color.withAlphaComponent(0.22).setFill()
                trackPath.fill()

                let clampedFrac = CGFloat(min(100, max(0, fraction))) / 100.0
                if clampedFrac > 0.01 {
                    let fillHeight = max(2.0, barRect.height * clampedFrac)
                    let fillRect = NSRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: fillHeight)
                    NSGraphicsContext.saveGraphicsState()
                    trackPath.addClip()
                    color.setFill()
                    NSBezierPath(rect: fillRect).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }

                let textX = x + barWidth + barGap
                let textW = column.width - barWidth - barGap
                (label as NSString).draw(
                    in: NSRect(x: textX, y: 11.5, width: textW, height: 9.5),
                    withAttributes: labelAttrs
                )
                (value as NSString).draw(
                    in: NSRect(x: textX, y: 0.5, width: textW, height: 10.5),
                    withAttributes: valueAttrs
                )

            case let .sparkline(label, samples, secondarySamples):
                drawMiniSparkline(
                    in: NSRect(x: x, y: (height - sparklineHeight) / 2.0, width: sparklineWidth, height: sparklineHeight),
                    label: label,
                    samples: samples,
                    secondarySamples: secondarySamples,
                    color: color
                )
            }

            x += column.width + columnSpacing
        }

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = !hasAnyAlert
        return image
    }

    private static func drawMiniSparkline(
        in rect: NSRect,
        label: String,
        samples: [UInt8],
        secondarySamples: [UInt8]?,
        color: NSColor
    ) {
        let borderPath = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.0, yRadius: 3.0)
        color.withAlphaComponent(0.10).setFill()
        borderPath.fill()
        color.withAlphaComponent(0.35).setStroke()
        borderPath.lineWidth = 0.75
        borderPath.stroke()

        let plotRect = rect.insetBy(dx: 1.5, dy: 1.5)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: plotRect, xRadius: 2.0, yRadius: 2.0).addClip()

        if let secondary = secondarySamples, secondary.count >= 2 {
            strokeSeries(samples: secondary, in: plotRect, color: color.withAlphaComponent(0.45), fillAlpha: 0.08, lineWidth: 1.0)
        }
        if samples.count >= 2 {
            strokeSeries(samples: samples, in: plotRect, color: color, fillAlpha: 0.25, lineWidth: 1.25)
        } else if let only = samples.first {
            let y = plotRect.minY + (CGFloat(only) / 100.0) * plotRect.height
            let flat = NSBezierPath()
            flat.move(to: NSPoint(x: plotRect.minX, y: y))
            flat.line(to: NSPoint(x: plotRect.maxX, y: y))
            color.withAlphaComponent(0.7).setStroke()
            flat.lineWidth = 1.0
            flat.stroke()
        }

        NSGraphicsContext.restoreGraphicsState()

        let microAttrs: [NSAttributedString.Key: Any] = [
            .font: microLabelFont,
            .foregroundColor: color.withAlphaComponent(0.72),
            .paragraphStyle: leftAlign
        ]
        (label as NSString).draw(
            in: NSRect(x: rect.minX + 2.0, y: rect.maxY - 8.0, width: rect.width - 3.0, height: 7.5),
            withAttributes: microAttrs
        )
    }

    private static func strokeSeries(
        samples: [UInt8],
        in plotRect: NSRect,
        color: NSColor,
        fillAlpha: CGFloat,
        lineWidth: CGFloat
    ) {
        let count = samples.count
        guard count >= 2 else { return }
        let stepX = plotRect.width / CGFloat(count - 1)
        let strokePath = NSBezierPath()
        let fillPath = NSBezierPath()

        for (idx, val) in samples.enumerated() {
            let px = plotRect.minX + CGFloat(idx) * stepX
            let py = plotRect.minY + (CGFloat(min(100, val)) / 100.0) * max(1, plotRect.height - 1)
            let pt = NSPoint(x: px, y: py)
            if idx == 0 {
                strokePath.move(to: pt)
                fillPath.move(to: NSPoint(x: px, y: plotRect.minY))
                fillPath.line(to: pt)
            } else {
                strokePath.line(to: pt)
                fillPath.line(to: pt)
            }
        }

        fillPath.line(to: NSPoint(x: plotRect.maxX, y: plotRect.minY))
        fillPath.close()

        color.withAlphaComponent(fillAlpha).setFill()
        fillPath.fill()

        color.setStroke()
        strokePath.lineWidth = lineWidth
        strokePath.lineJoinStyle = .round
        strokePath.lineCapStyle = .round
        strokePath.stroke()
    }
}
