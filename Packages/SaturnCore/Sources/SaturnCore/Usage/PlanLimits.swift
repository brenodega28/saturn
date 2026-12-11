import Foundation
import Synchronization
import Security

public struct PlanLimits: Codable, Sendable, Hashable {
    public struct Window: Codable, Sendable, Hashable {
        public var utilization: Double
        public var resetsAt: Date?

        public init(utilization: Double, resetsAt: Date? = nil) {
            self.utilization = utilization
            self.resetsAt = resetsAt
        }

        init(_ window: PlanUsageWindow) {
            self.init(utilization: window.utilization, resetsAt: window.resetsAt)
        }
    }

    public struct Claude: Codable, Sendable, Hashable {
        public var session: Window?
        public var week: Window?
        public var needsSignIn: Bool
        public var needsKeychainAccess: Bool

        public init(session: Window? = nil, week: Window? = nil, needsSignIn: Bool = false, needsKeychainAccess: Bool = false) {
            self.session = session
            self.week = week
            self.needsSignIn = needsSignIn
            self.needsKeychainAccess = needsKeychainAccess
        }

        public init(_ usage: PlanUsage) {
            self.init(session: usage.session.map(Window.init), week: usage.week.map(Window.init))
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            session = try container.decodeIfPresent(Window.self, forKey: .session)
            week = try container.decodeIfPresent(Window.self, forKey: .week)
            needsSignIn = try container.decode(.needsSignIn, or: false)
            needsKeychainAccess = try container.decode(.needsKeychainAccess, or: false)
        }

        public static let signedOut = Claude(needsSignIn: true)
        public static let keychainLocked = Claude(needsKeychainAccess: true)
    }

    public var claude: Claude?
    public var antigravity: AntigravityLimits?
    public var updatedAt: Date

    public init(claude: Claude? = nil, antigravity: AntigravityLimits? = nil, updatedAt: Date = .now) {
        self.claude = claude
        self.antigravity = antigravity
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        claude = try? container.decodeIfPresent(Claude.self, forKey: .claude)
        antigravity = try? container.decodeIfPresent(AntigravityLimits.self, forKey: .antigravity)
        updatedAt = try container.decode(.updatedAt, or: Date.distantPast)
    }
}

extension PlanLimits.Claude {
    public typealias TokenReader = @Sendable () async throws -> String?

    public static func fetch(
        readToken: TokenReader = { try await KeychainTokenReader.shared.token() },
        fetch: @escaping PlanUsagePoller.Fetch = { try await PlanUsageClient(token: $0).fetch() }
    ) async throws -> PlanLimits.Claude {
        let token: String?
        do {
            token = try await readToken()
        } catch {
            return .keychainLocked
        }
        guard let token else { return .signedOut }
        do {
            return PlanLimits.Claude(try await fetch(token))
        } catch PlanUsageError.unauthorized {
            return .signedOut
        }
    }
}

public struct KeychainTimeoutError: Error, Sendable, Equatable {}

public final class KeychainTokenReader: Sendable {
    public static let shared = KeychainTokenReader()
    public static let timeout: Duration = .seconds(5)

    private struct State {
        var isReading = false
        var result: Result<String?, Error>?
    }

    private let credentials: any PlanUsageCredentialSource
    private let queue = DispatchQueue(label: "saturn.keychain-token")
    private let state = Mutex(State())

    public init(credentials: any PlanUsageCredentialSource = ClaudeCodeKeychainCredentials(allowsInteraction: false)) {
        self.credentials = credentials
    }

    public func token(timeout: Duration = KeychainTokenReader.timeout) async throws -> String? {
        startUnlessReading()
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let result = takeResult() { return try result.get() }
            try await Task.sleep(for: .milliseconds(25))
        }
        if let result = takeResult() { return try result.get() }
        throw KeychainTimeoutError()
    }

    private func startUnlessReading() {
        let starts = state.withLock { state in
            guard !state.isReading else { return false }
            state = State(isReading: true)
            return true
        }
        guard starts else { return }
        let credentials = credentials
        queue.async { [self] in
            let result = Result { try credentials.accessToken() }
            state.withLock { $0 = State(result: result) }
        }
    }

    private func takeResult() -> Result<String?, Error>? {
        state.withLock { state in
            defer { state.result = nil }
            return state.result
        }
    }
}

public struct AntigravityGroup: Sendable, Hashable, Identifiable {
    public var name: String
    public var fiveHour: AntigravityQuota?
    public var weekly: AntigravityQuota?

    public var id: String { name }
}

public enum PlanLimitsDisplay {
    public static func groups(_ quotas: [AntigravityQuota]) -> [AntigravityGroup] {
        var groups: [AntigravityGroup] = []
        for quota in quotas {
            if !groups.contains(where: { $0.name == quota.group }) {
                groups.append(AntigravityGroup(name: quota.group))
            }
            let index = groups.firstIndex { $0.name == quota.group }!
            switch quota.window {
            case .fiveHour: groups[index].fiveHour = quota
            case .weekly: groups[index].weekly = quota
            }
        }
        return groups
    }

    public static func used(_ window: PlanLimits.Window) -> String {
        "\(PlanUsageDisplay.percent(window.utilization))% used"
    }

    public static func left(_ quota: AntigravityQuota) -> String {
        "\(PlanUsageDisplay.percent(quota.remaining))% left"
    }

    public static func resets(_ date: Date?, showsDay: Bool, timeZone: TimeZone = .current, locale: Locale = .current) -> String? {
        guard let date else { return nil }
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone)
        return "resets " + date.formatted(showsDay ? style.weekday(.abbreviated).hour().minute() : style.hour().minute())
    }

    public static func dollars(_ amount: Double) -> String {
        String(format: "$%.0f", amount)
    }
}
