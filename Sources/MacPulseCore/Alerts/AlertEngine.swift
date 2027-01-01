import AppKit
import Foundation
import Observation
import UserNotifications

public enum AlertKind: String, CaseIterable, Identifiable, Sendable, Equatable, Codable {
    case memoryPressure
    case lowDiskSpace
    case sustainedHighCPU
    case thermalState
    case lowBattery
    case test

    public var id: String { rawValue }
}

public enum AlertSeverity: String, Sendable, Equatable, Codable {
    case warning
    case critical
}

public enum AlertAuthorizationStatus: String, Sendable, Equatable {
    case unknown
    case notDetermined
    case authorized
    case denied
    case unavailable
}

public struct AlertConfig: Equatable, Sendable, Codable {
    public var isEnabled: Bool
    public var cooldownSeconds: TimeInterval
    public var memoryEnabled: Bool
    public var swapThresholdGB: Double
    public var diskEnabled: Bool
    public var diskFreeThresholdGB: Double
    public var diskFreeThresholdPercent: Double
    public var cpuEnabled: Bool
    public var cpuThresholdPercent: Double
    public var cpuSustainedSeconds: TimeInterval
    public var thermalEnabled: Bool
    public var batteryEnabled: Bool
    public var batteryThresholdPercent: Double

    public init(
        isEnabled: Bool = false,
        cooldownSeconds: TimeInterval = 600,
        memoryEnabled: Bool = true,
        swapThresholdGB: Double = 8.0,
        diskEnabled: Bool = true,
        diskFreeThresholdGB: Double = 10.0,
        diskFreeThresholdPercent: Double = 5.0,
        cpuEnabled: Bool = true,
        cpuThresholdPercent: Double = 90.0,
        cpuSustainedSeconds: TimeInterval = 180.0,
        thermalEnabled: Bool = true,
        batteryEnabled: Bool = true,
        batteryThresholdPercent: Double = 15.0
    ) {
        self.isEnabled = isEnabled
        self.cooldownSeconds = max(30, cooldownSeconds)
        self.memoryEnabled = memoryEnabled
        self.swapThresholdGB = max(1, swapThresholdGB)
        self.diskEnabled = diskEnabled
        self.diskFreeThresholdGB = max(1, diskFreeThresholdGB)
        self.diskFreeThresholdPercent = min(50, max(1, diskFreeThresholdPercent))
        self.cpuEnabled = cpuEnabled
        self.cpuThresholdPercent = min(100, max(50, cpuThresholdPercent))
        self.cpuSustainedSeconds = max(10, cpuSustainedSeconds)
        self.thermalEnabled = thermalEnabled
        self.batteryEnabled = batteryEnabled
        self.batteryThresholdPercent = min(50, max(5, batteryThresholdPercent))
    }

    public var hasAnyRuleEnabled: Bool {
        memoryEnabled || diskEnabled || cpuEnabled || thermalEnabled || batteryEnabled
    }
}

public struct AlertMetricsSnapshot: Sendable {
    public let cpuUsage: Double?
    public let memory: MemoryMetrics?
    public let rootVolume: VolumeSnapshot?
    public let powerThermal: PowerThermalMetrics?

    public init(
        cpuUsage: Double? = nil,
        memory: MemoryMetrics? = nil,
        rootVolume: VolumeSnapshot? = nil,
        powerThermal: PowerThermalMetrics? = nil
    ) {
        self.cpuUsage = cpuUsage
        self.memory = memory
        self.rootVolume = rootVolume
        self.powerThermal = powerThermal
    }
}

public struct SystemAlert: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: AlertKind
    public let severity: AlertSeverity
    public let title: String
    public let body: String
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        kind: AlertKind,
        severity: AlertSeverity,
        title: String,
        body: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.severity = severity
        self.title = title
        self.body = body
        self.timestamp = timestamp
    }
}

/// Evaluates system metrics with hysteresis and cooldown to prevent alert fatigue.
public struct AlertEngine: Sendable {
    private struct RuleState: Sendable {
        var isArmed: Bool = true
        var lastTriggeredAt: Date?
    }

    private var states: [AlertKind: RuleState] = [:]
    private var highCPUSince: Date?

    public init() {}

    public mutating func reset() {
        states.removeAll()
        highCPUSince = nil
    }

    public mutating func evaluate(
        snapshot: AlertMetricsSnapshot,
        config: AlertConfig,
        now: Date = Date()
    ) -> [SystemAlert] {
        guard config.isEnabled else {
            highCPUSince = nil
            return []
        }

        var alerts: [SystemAlert] = []

        if config.memoryEnabled, let memory = snapshot.memory {
            if let alert = evaluateMemory(memory, config: config, now: now) {
                alerts.append(alert)
            }
        }

        if config.diskEnabled, let root = snapshot.rootVolume {
            if let alert = evaluateDisk(root, config: config, now: now) {
                alerts.append(alert)
            }
        }

        if config.cpuEnabled, let cpu = snapshot.cpuUsage {
            if let alert = evaluateCPU(cpu, config: config, now: now) {
                alerts.append(alert)
            }
        } else if !config.cpuEnabled {
            highCPUSince = nil
        }

        if config.thermalEnabled, let power = snapshot.powerThermal {
            if let alert = evaluateThermal(power, config: config, now: now) {
                alerts.append(alert)
            }
        }

        if config.batteryEnabled, let power = snapshot.powerThermal {
            if let alert = evaluateBattery(power, config: config, now: now) {
                alerts.append(alert)
            }
        }

        return alerts
    }

    private mutating func canTrigger(_ kind: AlertKind, cooldown: TimeInterval, now: Date) -> Bool {
        let state = states[kind] ?? RuleState()
        guard state.isArmed else { return false }
        if let last = state.lastTriggeredAt, now.timeIntervalSince(last) < cooldown {
            return false
        }
        return true
    }

    private mutating func markTriggered(_ kind: AlertKind, now: Date) {
        var state = states[kind] ?? RuleState()
        state.isArmed = false
        state.lastTriggeredAt = now
        states[kind] = state
    }

    private mutating func markRecovered(_ kind: AlertKind) {
        var state = states[kind] ?? RuleState()
        state.isArmed = true
        states[kind] = state
    }

    private mutating func evaluateMemory(_ memory: MemoryMetrics, config: AlertConfig, now: Date) -> SystemAlert? {
        guard memory.totalBytes > 0 else { return nil }
        let swapGB = Double(memory.swapUsedBytes) / 1_073_741_824.0
        let criticalPressure = memory.pressure == .critical
        let swapExceeded = swapGB >= config.swapThresholdGB

        if criticalPressure || swapExceeded {
            guard canTrigger(.memoryPressure, cooldown: config.cooldownSeconds, now: now) else { return nil }
            markTriggered(.memoryPressure, now: now)
            let body: String
            if criticalPressure {
                body = L10n.tr(
                    "alert.memory.body_pressure",
                    Formatting.memoryBytes(memory.usedBytes),
                    Formatting.memoryBytes(memory.swapUsedBytes)
                )
            } else {
                body = L10n.tr("alert.memory.body_swap", Formatting.memoryBytes(memory.swapUsedBytes))
            }
            return SystemAlert(
                kind: .memoryPressure,
                severity: .critical,
                title: L10n.tr("alert.memory.title"),
                body: body,
                timestamp: now
            )
        } else if memory.pressure == .normal && swapGB < (config.swapThresholdGB * 0.8) {
            markRecovered(.memoryPressure)
        }
        return nil
    }

    private mutating func evaluateDisk(_ root: VolumeSnapshot, config: AlertConfig, now: Date) -> SystemAlert? {
        guard root.totalBytes > 0 else { return nil }
        let freeGB = Double(root.availableBytes) / 1_000_000_000.0
        let freePercent = max(0, 100.0 - root.usagePercent)

        let lowGB = freeGB < config.diskFreeThresholdGB
        let lowPercent = freePercent < config.diskFreeThresholdPercent

        if lowGB || lowPercent {
            guard canTrigger(.lowDiskSpace, cooldown: config.cooldownSeconds, now: now) else { return nil }
            markTriggered(.lowDiskSpace, now: now)
            return SystemAlert(
                kind: .lowDiskSpace,
                severity: .critical,
                title: L10n.tr("alert.disk.title"),
                body: L10n.tr(
                    "alert.disk.body",
                    root.name,
                    Formatting.diskBytes(root.availableBytes),
                    freePercent
                ),
                timestamp: now
            )
        } else if freeGB >= (config.diskFreeThresholdGB * 1.25) && freePercent >= (config.diskFreeThresholdPercent * 1.5) {
            markRecovered(.lowDiskSpace)
        }
        return nil
    }

    private mutating func evaluateCPU(_ cpuUsage: Double, config: AlertConfig, now: Date) -> SystemAlert? {
        guard cpuUsage.isFinite else { return nil }
        if cpuUsage >= config.cpuThresholdPercent {
            if highCPUSince == nil {
                highCPUSince = now
            }
            if let since = highCPUSince, now.timeIntervalSince(since) >= config.cpuSustainedSeconds {
                guard canTrigger(.sustainedHighCPU, cooldown: config.cooldownSeconds, now: now) else { return nil }
                markTriggered(.sustainedHighCPU, now: now)
                let minutes = max(1, Int((config.cpuSustainedSeconds / 60.0).rounded()))
                let thresholdInt = Int(config.cpuThresholdPercent.rounded())
                return SystemAlert(
                    kind: .sustainedHighCPU,
                    severity: .warning,
                    title: L10n.tr("alert.cpu.title", thresholdInt),
                    body: L10n.tr("alert.cpu.body", thresholdInt, minutes, cpuUsage),
                    timestamp: now
                )
            }
        } else {
            // Small debounce below threshold resets sustained timer
            if cpuUsage < max(0, config.cpuThresholdPercent - 5.0) {
                highCPUSince = nil
            }
            // Hysteresis recovery band: 10% below trigger threshold
            if cpuUsage < max(0, config.cpuThresholdPercent - 10.0) {
                markRecovered(.sustainedHighCPU)
            }
        }
        return nil
    }

    private mutating func evaluateThermal(_ power: PowerThermalMetrics, config: AlertConfig, now: Date) -> SystemAlert? {
        switch power.thermalState {
        case .serious, .critical:
            guard canTrigger(.thermalState, cooldown: config.cooldownSeconds, now: now) else { return nil }
            markTriggered(.thermalState, now: now)
            let stateName = power.thermalState.localizedName
            return SystemAlert(
                kind: .thermalState,
                severity: power.thermalState == .critical ? .critical : .warning,
                title: L10n.tr("alert.thermal.title", stateName),
                body: L10n.tr("alert.thermal.body", stateName),
                timestamp: now
            )
        case .nominal, .fair:
            markRecovered(.thermalState)
            return nil
        }
    }

    private mutating func evaluateBattery(_ power: PowerThermalMetrics, config: AlertConfig, now: Date) -> SystemAlert? {
        guard power.hasBattery else { return nil }
        let discharging = !power.isCharging && !power.externalConnected
        if discharging && power.chargePercent <= config.batteryThresholdPercent {
            guard canTrigger(.lowBattery, cooldown: config.cooldownSeconds, now: now) else { return nil }
            markTriggered(.lowBattery, now: now)
            let pct = Int(power.chargePercent.rounded())
            return SystemAlert(
                kind: .lowBattery,
                severity: power.chargePercent <= 10 ? .critical : .warning,
                title: L10n.tr("alert.battery.title", pct),
                body: L10n.tr("alert.battery.body", pct),
                timestamp: now
            )
        } else if !discharging || power.chargePercent >= (config.batteryThresholdPercent + 5.0) {
            markRecovered(.lowBattery)
        }
        return nil
    }
}

public protocol AlertNotificationDelivering: Sendable {
    var isAvailable: Bool { get }
    func authorizationStatus() async -> AlertAuthorizationStatus
    func requestAuthorization() async -> AlertAuthorizationStatus
    func deliver(_ alert: SystemAlert) async
}

public final class UserNotificationDeliverer: AlertNotificationDelivering, @unchecked Sendable {
    public let isAvailable: Bool

    public init(bundle: Bundle = .main) {
        self.isAvailable =
            bundle.bundleURL.pathExtension == "app"
            && bundle.bundleIdentifier != nil
    }

    public func authorizationStatus() async -> AlertAuthorizationStatus {
        guard isAvailable else { return .unavailable }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .unknown
        }
    }

    public func requestAuthorization() async -> AlertAuthorizationStatus {
        guard isAvailable else { return .unavailable }
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            return granted ? .authorized : .denied
        } catch {
            return await authorizationStatus()
        }
    }

    public func deliver(_ alert: SystemAlert) async {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.interruptionLevel = alert.severity == .critical ? .timeSensitive : .active

        let request = UNNotificationRequest(
            identifier: "macpulse.alert.\(alert.kind.rawValue).\(alert.id)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
@Observable
public final class AlertController {
    private enum DefaultsKey {
        static let configData = "macpulse.alerts.config.v1"
    }

    public var config: AlertConfig {
        didSet {
            guard config != oldValue else { return }
            saveConfig()
            onConfigChanged?(config)
            if config.isEnabled && !oldValue.isEnabled {
                requestAuthorizationIfNeeded()
            }
        }
    }

    public private(set) var authorizationStatus: AlertAuthorizationStatus = .unknown
    public private(set) var recentAlerts: [SystemAlert] = []
    public var isAvailableInCurrentBundle: Bool { deliverer.isAvailable }

    @ObservationIgnored public var onConfigChanged: ((AlertConfig) -> Void)?
    @ObservationIgnored private var engine = AlertEngine()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let deliverer: AlertNotificationDelivering

    public init(
        defaults: UserDefaults = .standard,
        deliverer: AlertNotificationDelivering = UserNotificationDeliverer()
    ) {
        self.defaults = defaults
        self.deliverer = deliverer
        if let data = defaults.data(forKey: DefaultsKey.configData),
            let decoded = try? JSONDecoder().decode(AlertConfig.self, from: data)
        {
            self.config = decoded
        } else {
            self.config = AlertConfig()
        }
        if !deliverer.isAvailable {
            self.authorizationStatus = .unavailable
        }
    }

    public func refreshAuthorizationStatus() {
        let deliverer = self.deliverer
        Task { [weak self] in
            let status = await deliverer.authorizationStatus()
            await MainActor.run { [weak self] in
                self?.authorizationStatus = status
            }
        }
    }

    public func requestAuthorizationIfNeeded() {
        let deliverer = self.deliverer
        Task { [weak self] in
            let current = await deliverer.authorizationStatus()
            let finalStatus: AlertAuthorizationStatus
            if current == .notDetermined {
                finalStatus = await deliverer.requestAuthorization()
            } else {
                finalStatus = current
            }
            await MainActor.run { [weak self] in
                self?.authorizationStatus = finalStatus
            }
        }
    }

    @discardableResult
    public func evaluate(snapshot: AlertMetricsSnapshot, now: Date = Date()) -> [SystemAlert] {
        let triggered = engine.evaluate(snapshot: snapshot, config: config, now: now)
        guard !triggered.isEmpty else { return [] }

        for alert in triggered {
            recentAlerts.insert(alert, at: 0)
            if recentAlerts.count > 20 {
                recentAlerts.removeLast(recentAlerts.count - 20)
            }
            let deliverer = self.deliverer
            Task {
                await deliverer.deliver(alert)
            }
        }
        return triggered
    }

    public func sendTestAlert() {
        let alert = SystemAlert(
            kind: .test,
            severity: .warning,
            title: L10n.tr("alert.test.title"),
            body: L10n.tr("alert.test.body")
        )
        recentAlerts.insert(alert, at: 0)
        if recentAlerts.count > 20 {
            recentAlerts.removeLast(recentAlerts.count - 20)
        }
        let deliverer = self.deliverer
        Task { [weak self] in
            let current = await deliverer.authorizationStatus()
            if current == .notDetermined {
                let updated = await deliverer.requestAuthorization()
                await MainActor.run { [weak self] in
                    self?.authorizationStatus = updated
                }
            }
            await deliverer.deliver(alert)
        }
    }

    public func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    public func resetEngineState() {
        engine.reset()
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: DefaultsKey.configData)
        }
    }
}
