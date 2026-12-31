import SwiftUI
import MacPulseCore

struct PopoverTVCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var tvRemote: TVRemoteController
    let onOpenTVDetail: () -> Void

    var body: some View {
        if tvRemote.devices.isEmpty {
            MetricCard(
                title: "Televisor",
                systemImage: "tv.fill",
                accent: .cyan,
                trailingText: "Sin vincular",
                headerOnlyTap: true,
                onTap: onOpenTVDetail
            ) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sin televisor vinculado")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Vincula tu Google TV / Android TV por PIN.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Vincular") {
                        onOpenTVDetail()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        } else {
            themedPopoverView
                .id(tvRemote.theme)
                .transition(reduceMotion ? .identity : .opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: tvRemote.theme)
        }
    }

    @ViewBuilder
    private var themedPopoverView: some View {
        switch tvRemote.theme {
        case .siriTactile, .controlCenter, .bentoMedia, .minimalPro:
            // Fallback temporal a Siri Remote Táctil para .controlCenter, .bentoMedia y .minimalPro hasta Fases 2–4.
            SiriTactilePopoverView(tvRemote: tvRemote, onOpenTVDetail: onOpenTVDetail)
        }
    }
}
