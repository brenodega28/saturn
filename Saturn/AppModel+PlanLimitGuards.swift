import SaturnCore
import SaturnUI
import Foundation

struct PlanLimitNotice: Hashable {
    let provider: BadgeProvider
    let window: String
    let utilization: Double
    let resetsAt: Date?

    var windowLabel: String {
        switch window {
        case "session": "5-hour"
        case "week": "weekly"
        default: window
        }
    }

    var percent: Int { Int((utilization * 100).rounded()) }

    var summary: String { "\(provider.title) \(windowLabel) limit at \(percent)%" }

    func resumeLabel(timeZone: TimeZone = .current) -> String? {
        guard let resetsAt else { return nil }
        let locale = Locale(identifier: "en_US")
        let day = resetsAt.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).month(.abbreviated).day())
        let time = resetsAt.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour(.twoDigits(amPM: .omitted)).minute())
        return "\(day), \(time)"
    }

    func message(timeZone: TimeZone = .current) -> String {
        guard let label = resumeLabel(timeZone: timeZone) else { return "Paused: \(summary)" }
        return "Paused: \(summary) — resumes \(label)"
    }

    static func tripped(_ limits: PlanLimits?, threshold: Double) -> [PlanLimitNotice] {
        guard let claude = limits?.claude else { return [] }
        let windows: [(String, PlanLimits.Window?)] = [("session", claude.session), ("week", claude.week)]
        return windows.compactMap { name, window in
            guard let window else { return nil }
            let used = window.utilization > 1 ? window.utilization / 100 : window.utilization
            guard used >= threshold else { return nil }
            return PlanLimitNotice(provider: .claude, window: name, utilization: used, resetsAt: window.resetsAt)
        }
    }
}

enum PlanLimitThreshold {
    static let key = "planLimit.threshold"
    static let range = 0.5...0.99
    static let standard = 0.9

    static func clamped(_ value: Double) -> Double { min(max(value, range.lowerBound), range.upperBound) }
}

struct SetPlanLimitThreshold: DaemonCommand {
    static let name = "settings.setPlanLimitThreshold"
    typealias Response = Done
    var threshold: Double
}

extension AppModel {
    var planLimitThreshold: Double {
        let stored = AppDefaults.store.double(forKey: PlanLimitThreshold.key)
        return stored > 0 ? PlanLimitThreshold.clamped(stored) : PlanLimitThreshold.standard
    }

    var planLimitNotices: [PlanLimitNotice] {
        PlanLimitNotice.tripped(planLimits, threshold: planLimitThreshold)
    }

    func setPlanLimitThreshold(_ value: Double) async {
        let threshold = PlanLimitThreshold.clamped(value)
        AppDefaults.store.set(threshold, forKey: PlanLimitThreshold.key)
        await local.command("Couldn’t update the plan limit threshold", SetPlanLimitThreshold(threshold: threshold))
    }
}

extension HoldReason {
    var isPlanLimit: Bool { rawValue == "plan_limit" }
}

struct ResolveHoldCommand: DaemonCommand {
    static let name = "run.resolveHold"
    typealias Response = Done
    var runId: Int64
    var action: String
}

extension DaemonWorkspace {
    func resumePlanLimitHold(_ run: Run, anyway: Bool) {
        guard let id = run.id else { return }
        dispatch(anyway ? "Couldn’t resume the run" : "Couldn’t end the run", key: ActionKey.planLimit(run, resume: anyway), ResolveHoldCommand(runId: id, action: anyway ? "continue" : "fail"))
    }
}

extension DaemonWorkspace {
    func providers(of chat: Chat, in project: Project) -> [BadgeProvider] {
        BadgeProvider.ordered(models: chatWorkers(chat, in: project).map(\.agent.model))
    }
}
