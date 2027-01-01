import SwiftUI
import MacPulseCore

struct SparklineSeries {
    let values: [Double]
    let color: Color
    let fillOpacity: Double
    let label: String?

    init(values: RingBuffer<Double>, color: Color, fillOpacity: Double = 0.16, label: String? = nil) {
        self.values = values.elements
        self.color = color
        self.fillOpacity = fillOpacity
        self.label = label
    }

    init(values: [Double], color: Color, fillOpacity: Double = 0.16, label: String? = nil) {
        self.values = values
        self.color = color
        self.fillOpacity = fillOpacity
        self.label = label
    }
}

struct SparklineView: View {
    let series: [SparklineSeries]
    var maxValue: Double? = nil
    var minCeiling: Double = 1.0
    var showGrid: Bool = false
    var interactive: Bool = false
    var sampleIntervalSeconds: Double = 1.0
    var valueFormatter: ((Double) -> String)? = nil
    var showPeakLabel: Bool = false

    @State private var hoverLocation: CGPoint?

    private var maxSampleCount: Int {
        series.map(\.values.count).max() ?? 0
    }

    private var peakValue: Double? {
        var peak: Double?
        for item in series {
            for val in item.values where val.isFinite {
                if let current = peak {
                    if val > current { peak = val }
                } else {
                    peak = val
                }
            }
        }
        return peak
    }

    private var computedCeiling: Double {
        if let fixedMax = maxValue {
            return max(fixedMax, 0.001)
        }
        let peak = peakValue ?? 0
        return max(peak * 1.15, minCeiling)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let hoveredIndex = resolvedHoverIndex(in: size)

            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    guard canvasSize.width > 2, canvasSize.height > 2 else { return }

                    if showGrid {
                        let gridColor = Color.secondary.opacity(0.14)
                        for frac in [0.25, 0.5, 0.75] {
                            let y = canvasSize.height * frac
                            var line = Path()
                            line.move(to: CGPoint(x: 0, y: y))
                            line.addLine(to: CGPoint(x: canvasSize.width, y: y))
                            context.stroke(line, with: .color(gridColor), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                        }
                    }

                    let ceiling = computedCeiling

                    for item in series {
                        let vals = item.values
                        guard vals.count >= 2 else { continue }

                        let stepX = canvasSize.width / CGFloat(max(1, vals.count - 1))
                        var strokePath = Path()
                        var fillPath = Path()

                        for (index, rawVal) in vals.enumerated() {
                            let clamped = min(ceiling, max(0, rawVal))
                            let x = CGFloat(index) * stepX
                            let y = canvasSize.height - (CGFloat(clamped / ceiling) * (canvasSize.height - 2)) - 1
                            let point = CGPoint(x: x, y: y)

                            if index == 0 {
                                strokePath.move(to: point)
                                fillPath.move(to: CGPoint(x: x, y: canvasSize.height))
                                fillPath.addLine(to: point)
                            } else {
                                strokePath.addLine(to: point)
                                fillPath.addLine(to: point)
                            }
                        }

                        fillPath.addLine(to: CGPoint(x: CGFloat(vals.count - 1) * stepX, y: canvasSize.height))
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
                                endPoint: CGPoint(x: 0, y: canvasSize.height)
                            )
                        )
                        context.stroke(
                            strokePath,
                            with: .color(item.color),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                        )
                    }

                    if interactive, let idx = hoveredIndex, maxSampleCount >= 2 {
                        let stepX = canvasSize.width / CGFloat(max(1, maxSampleCount - 1))
                        let crosshairX = CGFloat(idx) * stepX

                        var vLine = Path()
                        vLine.move(to: CGPoint(x: crosshairX, y: 0))
                        vLine.addLine(to: CGPoint(x: crosshairX, y: canvasSize.height))
                        context.stroke(
                            vLine,
                            with: .color(Color.primary.opacity(0.35)),
                            style: StrokeStyle(lineWidth: 1.0, dash: [3, 2])
                        )

                        for item in series {
                            let vals = item.values
                            guard vals.count >= 2 else { continue }
                            let localIdx = mapIndex(idx, fromCount: maxSampleCount, toCount: vals.count)
                            let rawVal = vals[localIdx]
                            let clamped = min(ceiling, max(0, rawVal))
                            let itemStepX = canvasSize.width / CGFloat(max(1, vals.count - 1))
                            let px = CGFloat(localIdx) * itemStepX
                            let py = canvasSize.height - (CGFloat(clamped / ceiling) * (canvasSize.height - 2)) - 1

                            let outerRect = CGRect(x: px - 4.0, y: py - 4.0, width: 8.0, height: 8.0)
                            context.fill(Path(ellipseIn: outerRect), with: .color(Color(nsColor: .windowBackgroundColor)))
                            let innerRect = CGRect(x: px - 2.8, y: py - 2.8, width: 5.6, height: 5.6)
                            context.fill(Path(ellipseIn: innerRect), with: .color(item.color))
                        }
                    }
                }

                if showPeakLabel, let peak = peakValue, let formatter = valueFormatter, hoveredIndex == nil, maxSampleCount >= 2 {
                    HStack {
                        Spacer()
                        Text("Máx: \(formatter(peak))")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(4)
                    .allowsHitTesting(false)
                }

                if interactive, let idx = hoveredIndex, maxSampleCount >= 2 {
                    hoverTooltip(at: idx, in: size)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard interactive else { return }
                switch phase {
                case .active(let location):
                    hoverLocation = location
                case .ended:
                    hoverLocation = nil
                }
            }
        }
    }

    private func resolvedHoverIndex(in size: CGSize) -> Int? {
        guard interactive, let loc = hoverLocation, size.width > 2, maxSampleCount >= 2 else {
            return nil
        }
        let ratio = min(1.0, max(0.0, loc.x / size.width))
        let idx = Int((ratio * CGFloat(maxSampleCount - 1)).rounded())
        return min(maxSampleCount - 1, max(0, idx))
    }

    private func mapIndex(_ index: Int, fromCount: Int, toCount: Int) -> Int {
        guard fromCount > 1, toCount > 1 else { return 0 }
        if fromCount == toCount { return min(toCount - 1, max(0, index)) }
        let ratio = Double(index) / Double(fromCount - 1)
        return min(toCount - 1, max(0, Int((ratio * Double(toCount - 1)).rounded())))
    }

    @ViewBuilder
    private func hoverTooltip(at idx: Int, in size: CGSize) -> some View {
        let secondsAgo = Double(max(0, maxSampleCount - 1 - idx)) * sampleIntervalSeconds
        let stepX = size.width / CGFloat(max(1, maxSampleCount - 1))
        let crosshairX = CGFloat(idx) * stepX
        let placeOnLeft = crosshairX > size.width * 0.58

        VStack(alignment: .leading, spacing: 2) {
            Text(Formatting.relativeTimeAgo(seconds: secondsAgo))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            ForEach(Array(series.enumerated()), id: \.offset) { _, item in
                if !item.values.isEmpty {
                    let localIdx = mapIndex(idx, fromCount: maxSampleCount, toCount: item.values.count)
                    let val = item.values[localIdx]
                    let formatted = valueFormatter?(val) ?? String(format: "%.1f", val)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.color)
                            .frame(width: 6, height: 6)
                        if let label = item.label {
                            Text(label)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Text(formatted)
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: placeOnLeft ? .leading : .trailing)
        .padding(.horizontal, 6)
    }
}
