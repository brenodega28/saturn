import Foundation

public enum PlanCheck: Sendable, Equatable {
    case proceed
    case hold(excess: String?)
}

public enum SpecApproval {
    public static func check(_ plan: Plan, workers: [SpecWorker]?, approvesPlans: Bool, approvesModels: Bool = false) -> PlanCheck {
        let overage = workers.flatMap { Self.excess(plan: plan, workers: $0) }
        if approvesModels { return .hold(excess: overage) }
        guard workers != nil else { return approvesPlans ? .hold(excess: nil) : .proceed }
        return overage.map { .hold(excess: $0) } ?? .proceed
    }

    public static func workers(runId: Int64, paths: AppPaths) -> [SpecWorker]? {
        guard let spec = SpecStore(paths: paths).runSpec(runId: runId)?.document, covers(spec) else { return nil }
        return spec.workers
    }

    public static func covers(_ document: SpecDocument) -> Bool {
        !document.workers.isEmpty && (document.status == .approved || document.status == .inProgress)
    }

    public static func excess(plan: Plan, workers: [SpecWorker]) -> String? {
        let approved = Dictionary(grouping: workers, by: \.kind).mapValues(\.count)
        let planned = Dictionary(grouping: plan.tasks, by: \.agent).mapValues(\.count)
        var problems: [String] = []
        for kind in AgentKind.allCases {
            guard let count = planned[kind], let limit = approved[kind], count > limit else { continue }
            problems.append("\(count) \(noun(kind, count)) planned, \(limit) approved")
        }
        let newRoles = AgentKind.allCases.filter { planned[$0] != nil && approved[$0] == nil }
        if !newRoles.isEmpty {
            problems.append("new role\(newRoles.count == 1 ? "" : "s"): " + newRoles.map(\.rawValue).joined(separator: ", "))
        }
        return problems.isEmpty ? nil : "Exceeds the approved spec: " + problems.joined(separator: "; ")
    }

    private static func noun(_ kind: AgentKind, _ count: Int) -> String {
        kind.rawValue + (count == 1 ? "" : "s")
    }
}

public enum PlanModels {
    public static let rule = "Propose the cheaper model (sonnet / Carbon) for small, well-scoped work: UI tweaks, docs, about 10 files or fewer. Propose the mid model (opus / Neon) for engine, protocol or migration work. Give each worker a one-line reason."

    public static func provider(of chat: Chat, fallback: String? = nil) -> AgentProvider {
        ModelCatalog.agentProvider(for: chat.leadModel ?? fallback ?? AgentModel.opus.rawValue)
    }

    public static func needsApproval(_ plan: Plan, chat: Chat?) -> Bool {
        chat?.kind == .task && plan.proposesModels
    }

    public static func checkerSteps(in workflow: WorkflowDefinition, config: ProjectConfig) -> [String] {
        workflow.steps.filter { $0.type == .agent && (config.resolve($0)?.kind ?? $0.agent) == .checker }.map(\.id)
    }

    public static func problems(in plan: Plan, provider: AgentProvider, checkerSteps: [String]) -> [String] {
        let allowed = ModelCatalog.crewModels(for: provider)
        let pair = "\(ModelCatalog.crewModelList(for: provider)) (this task runs on \(provider.title))"
        var problems: [String] = []
        let missing = plan.tasks.filter { $0.model == nil }.map(\.title)
            + checkerSteps.filter { plan.checkerModel(forStep: $0) == nil }.map { "checker step \($0)" }
        if !missing.isEmpty {
            problems.append("Each worker needs a model: \(pair). Missing for: \(missing.joined(separator: ", ")).")
        }
        let offPair = plan.tasks.compactMap { task in task.model.flatMap { allowed.contains($0) ? nil : "\(task.title) (\($0))" } }
            + plan.checkers.compactMap { checker in checker.model.flatMap { allowed.contains($0) ? nil : "checker step \(checker.step) (\($0))" } }
        if !offPair.isEmpty {
            problems.append("Use only \(pair). Not allowed: \(offPair.joined(separator: ", ")).")
        }
        let unknown = plan.checkers.map(\.step).filter { !checkerSteps.contains($0) }
        if !unknown.isEmpty {
            let known = checkerSteps.isEmpty ? "This workflow runs no checker steps." : "Its checker steps are: \(checkerSteps.joined(separator: ", "))."
            problems.append("checkers names steps that don’t run a checker in this workflow: \(unknown.joined(separator: ", ")). \(known)")
        }
        return problems
    }

    public static func overrideProblems(_ models: [String: String], plan: Plan, provider: AgentProvider) -> [String] {
        let allowed = ModelCatalog.crewModels(for: provider)
        let workers = Set(plan.tasks.map(\.id) + plan.checkers.map(\.step))
        var problems: [String] = []
        for (worker, model) in models.sorted(by: { $0.key < $1.key }) {
            if !workers.contains(worker) { problems.append("No worker “\(worker)” in this plan.") }
            if !allowed.contains(model) {
                problems.append("“\(model)” isn’t allowed for \(worker): use \(ModelCatalog.crewModelList(for: provider)) (this task runs on \(provider.title)).")
            }
        }
        return problems
    }
}

public struct PlanWorker: Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: AgentKind
    public var title: String
    public var model: String?
    public var reason: String?
}

extension Plan {
    public var workers: [PlanWorker] {
        tasks.map { PlanWorker(id: $0.id, kind: .builder, title: $0.title, model: $0.model, reason: $0.modelReason) }
            + checkers.map { PlanWorker(id: $0.step, kind: .checker, title: "Step “\($0.step)”", model: $0.model, reason: $0.modelReason) }
    }

    public var crewChoices: [String] {
        guard let model = workers.lazy.compactMap(\.model).first else { return [] }
        return ModelCatalog.crewModels(for: ModelCatalog.agentProvider(for: model))
    }

    public mutating func setModel(_ model: String, forWorker id: String) {
        self = applying(models: [id: model])
    }
}
