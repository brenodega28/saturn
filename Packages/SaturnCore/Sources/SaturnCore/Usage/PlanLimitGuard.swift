import Foundation

extension AgentProvider {
    public static func forModel(_ id: String) -> AgentProvider {
        id.hasPrefix(AntigravityModels.idPrefix) ? .antigravity : .claude
    }

    public var wireId: String {
        switch self {
        case .claude: "claude"
        case .antigravity: "antigravity"
        }
    }

    public init?(wireId: String) {
        switch wireId {
        case "claude", AgentProvider.claude.rawValue: self = .claude
        case "antigravity": self = .antigravity
        default: return nil
        }
    }
}

public enum PlanLimitDecision: Sendable, Hashable {
    case allow
    case hold
    case failover
}

public struct PlanLimitGuard: Codable, Sendable, Hashable {
    public static let defaultThreshold = 0.9
    public static let thresholdRange: ClosedRange<Double> = 0.5...0.99
    public static let busyUtilization = 0.75

    public var provider: AgentProvider
    public var window: String
    public var utilization: Double
    public var resetsAt: Date?

    public init(provider: AgentProvider, window: String, utilization: Double, resetsAt: Date? = nil) {
        self.provider = provider
        self.window = window
        self.utilization = utilization
        self.resetsAt = resetsAt
    }

    enum CodingKeys: String, CodingKey {
        case provider, window, utilization, resetsAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .provider)
        guard let provider = AgentProvider(wireId: raw) else {
            throw DecodingError.dataCorruptedError(forKey: .provider, in: container, debugDescription: "Unknown provider \(raw)")
        }
        self.provider = provider
        window = try container.decode(String.self, forKey: .window)
        utilization = try container.decode(Double.self, forKey: .utilization)
        resetsAt = try container.decodeIfPresent(Date.self, forKey: .resetsAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider.wireId, forKey: .provider)
        try container.encode(window, forKey: .window)
        try container.encode(utilization, forKey: .utilization)
        try container.encodeIfPresent(resetsAt, forKey: .resetsAt)
    }

    public static func clampThreshold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultThreshold }
        return min(max(value, thresholdRange.lowerBound), thresholdRange.upperBound)
    }

    public static func tripped(limits: PlanLimits, threshold: Double) -> [PlanLimitGuard] {
        readings(limits).filter { $0.utilization >= threshold }
    }

    public static func readings(_ limits: PlanLimits) -> [PlanLimitGuard] {
        claudeReadings(limits.claude) + antigravityReadings(limits.antigravity)
    }

    public static func maxUtilization(_ limits: PlanLimits?) -> Double {
        limits.map { readings($0).map(\.utilization).max() ?? 0 } ?? 0
    }

    public func isCleared(now: Date, threshold: Double) -> Bool {
        if let resetsAt, now >= resetsAt { return true }
        return utilization < threshold
    }

    public func isSameWindow(as other: PlanLimitGuard) -> Bool {
        guard provider == other.provider, window == other.window else { return false }
        switch (resetsAt, other.resetsAt) {
        case let (mine?, theirs?): return abs(mine.timeIntervalSince(theirs)) < Self.resetJitter
        case (nil, nil): return true
        default: return false
        }
    }

    static let resetJitter: TimeInterval = 300

    private static func claudeReadings(_ claude: PlanLimits.Claude?) -> [PlanLimitGuard] {
        guard let claude else { return [] }
        return [("session", claude.session), ("week", claude.week)].compactMap { name, window in
            guard let window, window.utilization.isFinite else { return nil }
            return PlanLimitGuard(provider: .claude, window: name, utilization: window.utilization / 100, resetsAt: window.resetsAt)
        }
    }

    private static func antigravityReadings(_ limits: AntigravityLimits?) -> [PlanLimitGuard] {
        guard let quotas = limits?.quotas else { return [] }
        var groups: [String] = []
        var worst: [String: PlanLimitGuard] = [:]
        for quota in quotas where quota.remaining.isFinite {
            let reading = PlanLimitGuard(
                provider: .antigravity, window: quota.group,
                utilization: 1 - quota.remaining / 100, resetsAt: quota.resetsAt
            )
            guard let current = worst[quota.group] else {
                groups.append(quota.group)
                worst[quota.group] = reading
                continue
            }
            if reading.utilization > current.utilization { worst[quota.group] = reading }
        }
        return groups.compactMap { worst[$0] }
    }
}

public enum PlanLimitNotice {
    public static func paused(_ limit: PlanLimitGuard, timeZone: TimeZone = .current, locale: Locale = Locale(identifier: "en_US_POSIX")) -> String {
        "Paused: \(limit.provider.title) \(windowName(limit)) at \(Int((limit.utilization * 100).rounded()))% — \(resumes(limit, timeZone: timeZone, locale: locale))"
    }

    public static func resumed(_ limit: PlanLimitGuard) -> String {
        "Resumed: \(limit.provider.title) \(windowName(limit)) is back under the limit."
    }

    public static func failedOver(_ limit: PlanLimitGuard, to provider: AgentProvider) -> String {
        "\(limit.provider.title) \(windowName(limit)) at \(Int((limit.utilization * 100).rounded()))% — switched the remaining steps to \(provider.title)."
    }

    static func windowName(_ limit: PlanLimitGuard) -> String {
        switch (limit.provider, limit.window) {
        case (.claude, "session"): "session limit"
        case (.claude, "week"): "weekly limit"
        case (.claude, let window): "\(window) limit"
        case (.antigravity, let group): "\(group) quota"
        }
    }

    static func resumes(_ limit: PlanLimitGuard, timeZone: TimeZone, locale: Locale) -> String {
        guard let resetsAt = limit.resetsAt else { return "resumes when the window resets" }
        let base = Date.FormatStyle(locale: locale, timeZone: timeZone)
        let day = resetsAt.formatted(base.month(.abbreviated).day())
        let time = resetsAt.formatted(base.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return "resumes \(day), \(time)"
    }
}
