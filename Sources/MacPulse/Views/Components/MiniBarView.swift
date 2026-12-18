import SwiftUI

struct MiniBarView: View, Equatable {
    let fraction: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let clamped = fraction.isFinite ? min(1.0, max(0.0, fraction)) : 0.0
            let trackRadius = min(size.width, size.height) / 2
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: trackRadius)
            context.fill(track, with: .color(Color.primary.opacity(0.08)))

            guard clamped > 0 else { return }
            context.clip(to: track)
            let fillWidth = min(size.width, max(2, size.width * CGFloat(clamped)))
            let fillRect = CGRect(x: 0, y: 0, width: fillWidth, height: size.height)
            let fillRadius = min(trackRadius, fillWidth / 2)
            context.fill(Path(roundedRect: fillRect, cornerRadius: fillRadius), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}
