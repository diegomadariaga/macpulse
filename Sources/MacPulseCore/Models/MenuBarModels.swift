import Foundation

public enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable, Equatable, Hashable, Codable {
    case network
    case cpu
    case gpu
    case memory
    case disk
    case power
    case battery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .network: return L10n.tr("metric.network")
        case .cpu: return L10n.tr("metric.cpu")
        case .gpu: return L10n.tr("metric.gpu")
        case .memory: return L10n.tr("metric.memory")
        case .disk: return L10n.tr("metric.disk")
        case .power: return L10n.tr("metric.power")
        case .battery: return L10n.tr("metric.battery")
        }
    }

    public var shortLabel: String {
        switch self {
        case .network: return "NET"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "RAM"
        case .disk: return "SSD"
        case .power: return "PWR"
        case .battery: return "BAT"
        }
    }

    public var availableStyles: [MenuBarMetricStyle] {
        switch self {
        case .network:
            return [.text, .sparkline]
        case .disk, .battery:
            return [.text, .bar]
        case .cpu, .gpu, .memory, .power:
            return [.text, .bar, .sparkline]
        }
    }
}

public enum MenuBarMetricStyle: String, CaseIterable, Identifiable, Sendable, Equatable, Hashable, Codable {
    case text
    case bar
    case sparkline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return L10n.tr("style.text")
        case .bar: return L10n.tr("style.bar")
        case .sparkline: return L10n.tr("style.sparkline")
        }
    }
}

public enum NetworkDisplayMode: String, CaseIterable, Identifiable, Sendable, Equatable, Hashable, Codable {
    case both
    case activeOnly
    case hideArrows

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .both: return L10n.tr("netmode.both")
        case .activeOnly: return L10n.tr("netmode.activeOnly")
        case .hideArrows: return L10n.tr("netmode.hideArrows")
        }
    }
}

public enum MenuBarAlertSeverity: UInt8, Sendable, Equatable, Comparable {
    case none = 0
    case warning = 1
    case critical = 2

    public static func < (lhs: MenuBarAlertSeverity, rhs: MenuBarAlertSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct MenuBarConfig: Sendable, Equatable {
    public var showNetwork: Bool
    public var showCPU: Bool
    public var showGPU: Bool
    public var showMemory: Bool
    public var showDisk: Bool
    public var showPower: Bool
    public var showBattery: Bool
    public var order: [MenuBarMetric]
    public var styles: [MenuBarMetric: MenuBarMetricStyle]
    public var fixedNetworkUnit: Bool
    public var networkDisplayMode: NetworkDisplayMode
    public var enableAlertColors: Bool

    public var hasAnyEnabled: Bool {
        showNetwork || showCPU || showGPU || showMemory || showDisk || showPower || showBattery
    }

    public var normalizedOrder: [MenuBarMetric] {
        Self.normalizeOrder(order)
    }

    public var enabledOrderedMetrics: [MenuBarMetric] {
        normalizedOrder.filter { isEnabled($0) }
    }

    public func isEnabled(_ metric: MenuBarMetric) -> Bool {
        switch metric {
        case .network: return showNetwork
        case .cpu: return showCPU
        case .gpu: return showGPU
        case .memory: return showMemory
        case .disk: return showDisk
        case .power: return showPower
        case .battery: return showBattery
        }
    }

    public mutating func setEnabled(_ metric: MenuBarMetric, _ enabled: Bool) {
        switch metric {
        case .network: showNetwork = enabled
        case .cpu: showCPU = enabled
        case .gpu: showGPU = enabled
        case .memory: showMemory = enabled
        case .disk: showDisk = enabled
        case .power: showPower = enabled
        case .battery: showBattery = enabled
        }
    }

    public func style(for metric: MenuBarMetric) -> MenuBarMetricStyle {
        let candidate = styles[metric] ?? .text
        if metric.availableStyles.contains(candidate) {
            return candidate
        }
        return .text
    }

    public mutating func setStyle(_ style: MenuBarMetricStyle, for metric: MenuBarMetric) {
        let valid = metric.availableStyles.contains(style) ? style : .text
        styles[metric] = valid
    }

    public mutating func moveMetric(_ metric: MenuBarMetric, before target: MenuBarMetric) {
        guard metric != target else { return }
        var list = normalizedOrder
        guard let fromIdx = list.firstIndex(of: metric),
            let toIdx = list.firstIndex(of: target)
        else { return }
        let moved = list.remove(at: fromIdx)
        list.insert(moved, at: toIdx)
        order = list
    }

    public mutating func moveMetric(_ metric: MenuBarMetric, offset: Int) {
        var list = normalizedOrder
        guard let fromIdx = list.firstIndex(of: metric) else { return }
        let targetIdx = max(0, min(list.count - 1, fromIdx + offset))
        guard fromIdx != targetIdx else { return }
        let moved = list.remove(at: fromIdx)
        list.insert(moved, at: targetIdx)
        order = list
    }

    public static func normalizeOrder(_ raw: [MenuBarMetric]) -> [MenuBarMetric] {
        var result: [MenuBarMetric] = []
        result.reserveCapacity(MenuBarMetric.allCases.count)
        var seen: Set<MenuBarMetric> = []
        for metric in raw where seen.insert(metric).inserted {
            result.append(metric)
        }
        for metric in MenuBarMetric.allCases where seen.insert(metric).inserted {
            result.append(metric)
        }
        return result
    }

    public init(
        showNetwork: Bool = true,
        showCPU: Bool = false,
        showGPU: Bool = false,
        showMemory: Bool = false,
        showDisk: Bool = false,
        showPower: Bool = false,
        showBattery: Bool = false,
        order: [MenuBarMetric] = MenuBarMetric.allCases,
        styles: [MenuBarMetric: MenuBarMetricStyle] = [:],
        fixedNetworkUnit: Bool = false,
        networkDisplayMode: NetworkDisplayMode = .both,
        enableAlertColors: Bool = false
    ) {
        self.showNetwork = showNetwork
        self.showCPU = showCPU
        self.showGPU = showGPU
        self.showMemory = showMemory
        self.showDisk = showDisk
        self.showPower = showPower
        self.showBattery = showBattery
        self.order = Self.normalizeOrder(order)
        var sanitizedStyles: [MenuBarMetric: MenuBarMetricStyle] = [:]
        for (metric, style) in styles {
            if style != .text && metric.availableStyles.contains(style) {
                sanitizedStyles[metric] = style
            }
        }
        self.styles = sanitizedStyles
        self.fixedNetworkUnit = fixedNetworkUnit
        self.networkDisplayMode = networkDisplayMode
        self.enableAlertColors = enableAlertColors
    }
}
