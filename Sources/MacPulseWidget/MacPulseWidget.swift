import SwiftUI
import WidgetKit
import MacPulseCore

struct MacPulseWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: SystemWidgetSnapshot
}

struct MacPulseTimelineProvider: TimelineProvider {
    private let store = SystemSnapshotStore()

    func placeholder(in context: Context) -> MacPulseWidgetEntry {
        MacPulseWidgetEntry(date: Date(), snapshot: Self.sampleSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (MacPulseWidgetEntry) -> Void) {
        let snapshot = currentSnapshot()
        completion(MacPulseWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacPulseWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = currentSnapshot()
        let entry = MacPulseWidgetEntry(date: now, snapshot: snapshot)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func currentSnapshot() -> SystemWidgetSnapshot {
        if let cached = store.load(), abs(cached.updatedAt.timeIntervalSinceNow) < 120 {
            return cached
        }
        let live = SystemWidgetSnapshot.collectLiveSnapshot()
        store.save(live)
        return live
    }

    private static let sampleSnapshot = SystemWidgetSnapshot(
        updatedAt: Date(),
        cpuUsagePercent: 18,
        gpuUsagePercent: 9,
        memoryUsedBytes: 10_737_418_240,
        memoryTotalBytes: 17_179_869_184,
        memoryUsagePercent: 62.5,
        memoryPressureRaw: MemoryPressureLevel.normal.rawValue,
        diskName: "Macintosh HD",
        diskAvailableBytes: 215_000_000_000,
        diskTotalBytes: 500_000_000_000,
        diskUsagePercent: 57,
        hasBattery: true,
        batteryPercent: 86,
        isCharging: false,
        systemPowerWatts: 8.4,
        thermalStateRaw: ThermalPressureLevel.nominal.rawValue,
        networkDownloadBytesPerSec: 1_250_000,
        networkUploadBytesPerSec: 210_000,
        primaryInterfaceDisplayName: "Wi-Fi",
        localIPAddress: "192.168.1.42",
        healthLevel: .optimal
    )
}

struct MacPulseWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacPulseWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var healthColor: Color {
        switch entry.snapshot.healthLevel {
        case .optimal: return .green
        case .moderate: return .orange
        case .critical: return .red
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tint)
                Text("MacPulse")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Circle()
                    .fill(healthColor)
                    .frame(width: 7, height: 7)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(Formatting.diskBytes(entry.snapshot.diskAvailableBytes))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(L10n.tr("widget.disk")) \(L10n.tr("widget.free"))")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("widget.ram"))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(Formatting.percent(entry.snapshot.memoryUsagePercent))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(entry.snapshot.hasBattery ? L10n.tr("widget.battery") : "CPU")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(
                        entry.snapshot.hasBattery
                            ? Formatting.percent(entry.snapshot.batteryPercent)
                            : Formatting.percent(entry.snapshot.cpuUsagePercent)
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                }
            }
        }
        .padding(2)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.tint)
                    Text("MacPulse")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(healthColor)
                        .frame(width: 7, height: 7)
                    Text(entry.snapshot.healthLevel.localizedName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(healthColor)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(healthColor.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 10) {
                WidgetMetricTile(
                    icon: "internaldrive.fill",
                    tint: .orange,
                    label: L10n.tr("widget.disk"),
                    primary: Formatting.diskBytes(entry.snapshot.diskAvailableBytes),
                    secondary: L10n.tr("widget.free")
                )
                WidgetMetricTile(
                    icon: "memorychip.fill",
                    tint: .teal,
                    label: L10n.tr("widget.ram"),
                    primary: Formatting.percent(entry.snapshot.memoryUsagePercent),
                    secondary: Formatting.memoryBytes(entry.snapshot.memoryUsedBytes)
                )
                WidgetMetricTile(
                    icon: entry.snapshot.hasBattery ? (entry.snapshot.isCharging ? "bolt.fill" : "battery.75") : "cpu.fill",
                    tint: entry.snapshot.hasBattery ? .green : .indigo,
                    label: entry.snapshot.hasBattery ? L10n.tr("widget.battery") : "CPU",
                    primary: entry.snapshot.hasBattery
                        ? Formatting.percent(entry.snapshot.batteryPercent)
                        : Formatting.percent(entry.snapshot.cpuUsagePercent),
                    secondary: entry.snapshot.systemPowerWatts.map { Formatting.compactWatts($0) }
                        ?? entry.snapshot.thermalStateRaw
                )
            }
        }
        .padding(2)
    }
}

private struct WidgetMetricTile: View {
    let icon: String
    let tint: Color
    let label: String
    let primary: String
    let secondary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(primary)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(secondary)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct MacPulseStatusWidget: Widget {
    let kind: String = "com.diegomadariaga.macpulse.statusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MacPulseTimelineProvider()) { entry in
            MacPulseWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(L10n.tr("widget.title"))
        .description(L10n.tr("widget.description"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct MacPulseWidgetBundle: WidgetBundle {
    var body: some Widget {
        MacPulseStatusWidget()
    }
}
