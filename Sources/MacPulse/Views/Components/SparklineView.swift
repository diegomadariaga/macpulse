import SwiftUI
import MacPulseCore

struct SparklineSeries {
    let values: RingBuffer<Double>
    let color: Color
    let fillOpacity: Double

    init(values: RingBuffer<Double>, color: Color, fillOpacity: Double = 0.16) {
        self.values = values
        self.color = color
        self.fillOpacity = fillOpacity
    }
}

struct SparklineView: View {
    let series: [SparklineSeries]
    var maxValue: Double? = nil
    var minCeiling: Double = 1.0
    var showGrid: Bool = false

    var body: some View {
        Canvas { context, size in
            guard size.width > 2, size.height > 2 else { return }

            if showGrid {
                let gridColor = Color.secondary.opacity(0.14)
                for frac in [0.25, 0.5, 0.75] {
                    let y = size.height * frac
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                }
            }

            let computedMax: Double
            if let fixedMax = maxValue {
                computedMax = max(fixedMax, 0.001)
            } else {
                var peak: Double = 0
                for item in series {
                    for value in item.values where value > peak {
                        peak = value
                    }
                }
                computedMax = max(peak * 1.15, minCeiling)
            }

            for item in series {
                let vals = item.values
                guard vals.count >= 2 else { continue }

                let stepX = size.width / CGFloat(max(1, vals.count - 1))
                var strokePath = Path()
                var fillPath = Path()

                for (index, rawVal) in vals.enumerated() {
                    let clamped = min(computedMax, max(0, rawVal))
                    let x = CGFloat(index) * stepX
                    let y = size.height - (CGFloat(clamped / computedMax) * (size.height - 2)) - 1
                    let point = CGPoint(x: x, y: y)

                    if index == 0 {
                        strokePath.move(to: point)
                        fillPath.move(to: CGPoint(x: x, y: size.height))
                        fillPath.addLine(to: point)
                    } else {
                        strokePath.addLine(to: point)
                        fillPath.addLine(to: point)
                    }
                }

                fillPath.addLine(to: CGPoint(x: CGFloat(vals.count - 1) * stepX, y: size.height))
                fillPath.closeSubpath()

                let gradient = Gradient(colors: [
                    item.color.opacity(item.fillOpacity),
                    item.color.opacity(0.01)
                ])
                context.fill(
                    fillPath,
                    with: .linearGradient(
                        gradient,
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )
                context.stroke(
                    strokePath,
                    with: .color(item.color),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }
}
