import Foundation

public enum SystemAlert: Identifiable, Hashable, Sendable {
    case claudeMissing
    case claudeBroken(String)
    case rateLimited(resetsAt: Date?)
    case failoverActive(from: AgentProvider, to: AgentProvider, resetsAt: Date?)
    case hostDisconnected(projectID: Int64, host: String, projectName: String, error: String)

    public var id: String {
        switch self {
        case .claudeMissing: "claude-missing"
        case .claudeBroken: "claude-broken"
        case .rateLimited: "rate-limited"
        case .failoverActive(let from, let to, _): "failover-\(from.rawValue)-\(to.rawValue)"
        case .hostDisconnected(let projectID, _, _, _): "host-\(projectID)"
        }
    }

    public var title: String {
        switch self {
        case .claudeMissing: "Claude CLI not found"
        case .claudeBroken: "Claude CLI isn’t working"
        case .rateLimited: "Rate limit reached"
        case .failoverActive(_, let to, _): "Using \(to.displayName)"
        case .hostDisconnected(_, let host, _, _): "\(host) disconnected"
        }
    }

    public var message: String {
        switch self {
        case .claudeMissing: "Saturn needs the claude CLI. Nothing can run until it’s installed."
        case .claudeBroken(let detail): "Saturn’s agents can’t reply: \(detail)"
        case .rateLimited(let resetsAt):
            "Saturn’s agents and crew are paused\(resetsAt.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""). Queued messages send then."
        case .failoverActive(let from, let to, let resetsAt):
            "\(from.displayName) reached its limit\(resetsAt.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""). Saturn is automatically using \(to.displayName)."
        case .hostDisconnected(_, _, let name, _): "\(name)’s chats are paused until it reconnects."
        }
    }

    public var isCaution: Bool {
        if case .failoverActive = self { return true }
        return false
    }

    public func affects(_ project: Project) -> Bool {
        switch self {
        case .hostDisconnected(let projectID, _, _, _): project.id == projectID
        default: true
        }
    }

    public static func detect(
        environment: EnvironmentReport?,
        planUsage: PlanUsage?,
        projects: [Project],
        remoteErrors: [Int64: String],
        autoFailover: Bool = true,
        providerLimits: [String: Date] = [:],
        now: Date = .now
    ) -> [SystemAlert] {
        var alerts: [SystemAlert] = []
        if environment?.isAntigravityReady != true {
            switch environment?.claude {
            case .missing: alerts.append(.claudeMissing)
            case .broken(_, let message): alerts.append(.claudeBroken(message))
            default: break
            }
        }

        let claudePlanLimit: (limited: Bool, resetsAt: Date?) = {
            if let session = planUsage?.session, session.utilization >= 100 {
                return (true, session.resetsAt)
            }
            if let week = planUsage?.week, week.utilization >= 100 {
                return (true, week.resetsAt)
            }
            return (false, nil)
        }()

        let claudeRuntimeReset = providerLimits[AgentProvider.claude.rawValue].flatMap { $0 > now ? $0 : nil }
        let agyRuntimeReset = providerLimits[AgentProvider.antigravity.rawValue].flatMap { $0 > now ? $0 : nil }

        let claudeLimited = claudePlanLimit.limited || claudeRuntimeReset != nil
        let claudeResetsAt = claudePlanLimit.resetsAt ?? claudeRuntimeReset
        let agyLimited = agyRuntimeReset != nil

        let claudeReady = environment?.isClaudeReady ?? false
        let agyReady = environment?.isAntigravityReady ?? false

        if claudeLimited && agyLimited {
            let earliest = [claudeResetsAt, agyRuntimeReset].compactMap(\.self).min()
            alerts.append(.rateLimited(resetsAt: earliest))
        } else if claudeLimited {
            if autoFailover && agyReady {
                alerts.append(.failoverActive(from: .claude, to: .antigravity, resetsAt: claudeResetsAt))
            } else {
                alerts.append(.rateLimited(resetsAt: claudeResetsAt))
            }
        } else if agyLimited {
            if autoFailover && claudeReady {
                alerts.append(.failoverActive(from: .antigravity, to: .claude, resetsAt: agyRuntimeReset))
            } else {
                alerts.append(.rateLimited(resetsAt: agyRuntimeReset))
            }
        }

        for project in projects where project.isRemote {
            guard let id = project.id, let error = remoteErrors[id] else { continue }
            alerts.append(.hostDisconnected(projectID: id, host: project.location, projectName: project.name, error: error))
        }
        return alerts
    }
}
