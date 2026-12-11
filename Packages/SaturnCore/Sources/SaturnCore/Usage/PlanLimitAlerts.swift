import Foundation

public struct PlanLimitAlert: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var provider: String
    public var window: String
    public var threshold: Int
    public var utilization: Double
    public var resetsAt: Date?
    public var at: Date

    public init(provider: String, window: String, threshold: Int, utilization: Double, resetsAt: Date?, at: Date) {
        self.id = PlanLimitAlerts.id(provider: provider, window: window, threshold: threshold, resetsAt: resetsAt)
        self.provider = provider
        self.window = window
        self.threshold = threshold
        self.utilization = utilization
        self.resetsAt = resetsAt
        self.at = at
    }
}

@MainActor
public final class PlanLimitAlerts {
    nonisolated public static let thresholds = [25, 50, 75]
    public static let retention: TimeInterval = 24 * 60 * 60
    static let firedRetention: TimeInterval = 8 * 24 * 60 * 60

    struct Fired: Codable, Hashable {
        var thresholds: Set<Int>
        var seenAt: Date
    }

    struct Snapshot: Codable {
        var fired: [String: Fired] = [:]
        var alerts: [PlanLimitAlert] = []
    }

    struct Reading {
        var provider: String
        var window: String
        var utilization: Double
        var resetsAt: Date?
    }

    public private(set) var alerts: [PlanLimitAlert]
    private var fired: [String: Fired]
    private let url: URL?

    public init(url: URL?) {
        self.url = url
        let snapshot = url.flatMap(Self.load) ?? Snapshot()
        fired = snapshot.fired
        alerts = snapshot.alerts
    }

    @discardableResult
    public func record(_ limits: PlanLimits, now: Date = .now) -> [PlanLimitAlert] {
        var emitted: [PlanLimitAlert] = []
        for reading in Self.readings(limits) {
            let key = Self.periodKey(provider: reading.provider, window: reading.window, resetsAt: reading.resetsAt)
            var entry = fired[key] ?? Fired(thresholds: [], seenAt: now)
            entry.seenAt = now
            if let top = Self.thresholds.filter({ Double($0) <= reading.utilization }).max(), !entry.thresholds.contains(top) {
                entry.thresholds.formUnion(Self.thresholds.filter { $0 <= top })
                emitted.append(PlanLimitAlert(
                    provider: reading.provider, window: reading.window, threshold: top,
                    utilization: reading.utilization, resetsAt: reading.resetsAt, at: now
                ))
            }
            fired[key] = entry
        }
        let before = alerts
        alerts = (alerts + emitted).filter { now.timeIntervalSince($0.at) < Self.retention }
        let firedBefore = fired.count
        fired = fired.filter { now.timeIntervalSince($0.value.seenAt) < Self.firedRetention }
        if !emitted.isEmpty || alerts != before || fired.count != firedBefore { save() }
        return emitted
    }

    static func readings(_ limits: PlanLimits) -> [Reading] {
        var readings: [Reading] = []
        if let claude = limits.claude {
            for (name, window) in [("session", claude.session), ("week", claude.week)] {
                guard let window else { continue }
                readings.append(Reading(provider: "claude", window: name, utilization: window.utilization, resetsAt: window.resetsAt))
            }
        }
        if let quotas = limits.antigravity?.quotas {
            for (name, kind) in [("session", AntigravityWindow.fiveHour), ("week", .weekly)] {
                guard let fullest = quotas.filter({ $0.window == kind }).max(by: { $0.remaining > $1.remaining }) else { continue }
                readings.append(Reading(provider: "antigravity", window: name, utilization: 100 - fullest.remaining, resetsAt: fullest.resetsAt))
            }
        }
        return readings.filter { $0.utilization.isFinite }
    }

    nonisolated static func periodKey(provider: String, window: String, resetsAt: Date?) -> String {
        "\(provider)-\(window)-\(epoch(resetsAt))"
    }

    nonisolated static func id(provider: String, window: String, threshold: Int, resetsAt: Date?) -> String {
        "\(provider)-\(window)-\(threshold)-\(epoch(resetsAt))"
    }

    nonisolated private static func epoch(_ date: Date?) -> String {
        guard let date else { return "none" }
        let minutes = (date.timeIntervalSince1970 / 60).rounded()
        return String(Int(minutes * 60))
    }

    private static func load(_ url: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CommandCoding.decoder.decode(Snapshot.self, from: data)
    }

    private func save() {
        guard let url, let data = try? CommandCoding.encoder.encode(Snapshot(fired: fired, alerts: alerts)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

public enum PlanLimitAlertNotice {
    public static func title(_ alert: PlanLimitAlert) -> String {
        let provider = alert.provider == "antigravity" ? "Antigravity" : "Claude"
        let window = alert.window == "week" ? "weekly" : "session"
        return "\(provider) \(window) limit at \(alert.threshold)%"
    }

    public static func body(_ alert: PlanLimitAlert, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let used = "\(PlanUsageDisplay.percent(alert.utilization))% used"
        guard let resets = PlanLimitsDisplay.resets(alert.resetsAt, showsDay: alert.window == "week", timeZone: timeZone, locale: locale) else { return used }
        return "\(used) · \(resets)"
    }
}

public struct SeenPlanAlerts: Codable, Sendable, Hashable {
    public static let retention: TimeInterval = 3 * 24 * 60 * 60
    public var seenAt: [String: Date]

    public init(seenAt: [String: Date] = [:]) {
        self.seenAt = seenAt
    }

    public mutating func take(_ alerts: [PlanLimitAlert], now: Date = .now) -> [PlanLimitAlert] {
        seenAt = seenAt.filter { now.timeIntervalSince($0.value) < Self.retention }
        let unseen = alerts.filter { seenAt[$0.id] == nil }
        for alert in unseen { seenAt[alert.id] = now }
        return unseen
    }
}
