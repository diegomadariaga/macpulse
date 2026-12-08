import AppKit
import MacPulseCore

@MainActor
enum StatusBarRenderer {
    private static let height: CGFloat = 22
    private static let horizontalPadding: CGFloat = 1
    private static let columnSpacing: CGFloat = 5
    private static let networkColumnWidth: CGFloat = 56
    private static let metricColumnWidth: CGFloat = 28

    private struct Column {
        enum Kind {
            case network(down: String, up: String)
            case metric(label: String, value: String)
        }
        let kind: Kind
        let width: CGFloat
    }

    static func render(appState: AppState) -> (image: NSImage, width: CGFloat)? {
        let config = appState.menuBarConfig
        guard config.hasAnyEnabled else { return nil }

        var columns: [Column] = []
        if config.showNetwork {
            columns.append(Column(
                kind: .network(
                    down: Formatting.compactSpeed(appState.network.downloadBytesPerSec),
                    up: Formatting.compactSpeed(appState.network.uploadBytesPerSec)
                ),
                width: networkColumnWidth
            ))
        }
        if config.showCPU {
            columns.append(Column(
                kind: .metric(label: "CPU", value: Formatting.percent(appState.cpu.totalUsage)),
                width: metricColumnWidth
            ))
        }
        if config.showGPU {
            columns.append(Column(
                kind: .metric(label: "GPU", value: Formatting.percent(appState.gpu.deviceUtilization)),
                width: metricColumnWidth
            ))
        }
        if config.showMemory {
            columns.append(Column(
                kind: .metric(label: "RAM", value: Formatting.percent(appState.memory.usagePercent)),
                width: metricColumnWidth
            ))
        }
        if config.showDisk {
            let diskPct = appState.storage.rootVolume.map { Formatting.percent($0.usagePercent) } ?? "—"
            columns.append(Column(
                kind: .metric(label: "SSD", value: diskPct),
                width: metricColumnWidth
            ))
        }

        guard !columns.isEmpty else { return nil }

        let columnsWidth = columns.reduce(CGFloat(0)) { $0 + $1.width }
            + CGFloat(max(0, columns.count - 1)) * columnSpacing
        let totalWidth = ceil(columnsWidth + horizontalPadding * 2)
        let size = NSSize(width: totalWidth, height: height)

        let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
        let arrowFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        let labelFont = NSFont.systemFont(ofSize: 7.0, weight: .bold)
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)

        let rightAlign = NSMutableParagraphStyle()
        rightAlign.alignment = .right
        rightAlign.lineBreakMode = .byClipping

        let centerAlign = NSMutableParagraphStyle()
        centerAlign.alignment = .center
        centerAlign.lineBreakMode = .byClipping

        let leftAlign = NSMutableParagraphStyle()
        leftAlign.alignment = .left
        leftAlign.lineBreakMode = .byClipping

        let arrowAttrs: [NSAttributedString.Key: Any] = [
            .font: arrowFont,
            .foregroundColor: NSColor.black.withAlphaComponent(0.75),
            .paragraphStyle: leftAlign
        ]
        let speedAttrs: [NSAttributedString.Key: Any] = [
            .font: speedFont,
            .foregroundColor: NSColor.black,
            .paragraphStyle: rightAlign
        ]
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: labelFont,
            .foregroundColor: NSColor.black.withAlphaComponent(0.68),
            .paragraphStyle: centerAlign
        ]
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: valueFont,
            .foregroundColor: NSColor.black,
            .paragraphStyle: centerAlign
        ]

        let image = NSImage(size: size, flipped: false) { _ in
            var x = horizontalPadding

            for column in columns {
                switch column.kind {
                case let .network(down, up):
                    // Flechas fijas alineadas verticalmente + números compactos a la derecha
                    NSString(string: "↓").draw(
                        in: NSRect(x: x, y: 11.0, width: 8, height: 10),
                        withAttributes: arrowAttrs
                    )
                    NSString(string: down).draw(
                        in: NSRect(x: x + 7, y: 11.0, width: column.width - 7, height: 10),
                        withAttributes: speedAttrs
                    )

                    NSString(string: "↑").draw(
                        in: NSRect(x: x, y: 1.0, width: 8, height: 10),
                        withAttributes: arrowAttrs
                    )
                    NSString(string: up).draw(
                        in: NSRect(x: x + 7, y: 1.0, width: column.width - 7, height: 10),
                        withAttributes: speedAttrs
                    )

                case let .metric(label, value):
                    NSString(string: label).draw(
                        in: NSRect(x: x, y: 11.5, width: column.width, height: 9.5),
                        withAttributes: labelAttrs
                    )
                    NSString(string: value).draw(
                        in: NSRect(x: x, y: 0.5, width: column.width, height: 10.5),
                        withAttributes: valueAttrs
                    )
                }

                x += column.width + columnSpacing
            }

            return true
        }

        image.isTemplate = true
        return (image, totalWidth)
    }
}
