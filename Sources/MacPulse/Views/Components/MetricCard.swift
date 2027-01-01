import SwiftUI
import MacPulseCore

struct MetricCard<Content: View>: View {
    let title: String
    let systemImage: String
    let accent: Color
    let trailingText: String?
    let onTap: (() -> Void)?
    let headerOnlyTap: Bool
    @ViewBuilder let content: Content
    @State private var isHovered = false

    init(
        title: String,
        systemImage: String,
        accent: Color = .accentColor,
        trailingText: String? = nil,
        headerOnlyTap: Bool = false,
        onTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.trailingText = trailingText
        self.headerOnlyTap = headerOnlyTap
        self.onTap = onTap
        self.content = content()
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 6)
            if let trailingText {
                Text(trailingText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
            }
            if onTap != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    var body: some View {
        let card = VStack(alignment: .leading, spacing: 8) {
            if headerOnlyTap && onTap != nil {
                Button {
                    onTap?()
                } label: {
                    headerRow
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
            } else {
                headerRow
            }

            content
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(isHovered && onTap != nil ? 0.03 : 0))
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(isHovered && onTap != nil ? 0.18 : 0.08), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

        if !headerOnlyTap, let onTap {
            Button(action: onTap) {
                card
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .onHover { isHovered = $0 }
        } else {
            card
        }
    }
}

struct PressureBadge: View {
    let pressure: MemoryPressureLevel

    private var color: Color {
        switch pressure {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(L10n.resolvedLanguage == .english ? "Pressure" : "Presión"): \(pressure.localizedName)")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.12), in: Capsule())
    }
}

struct ThermalBadge: View {
    let state: ThermalPressureLevel

    private var color: Color {
        switch state {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(L10n.resolvedLanguage == .english ? "Thermal" : "Térmico"): \(state.localizedName)")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(color.opacity(0.12), in: Capsule())
    }
}
