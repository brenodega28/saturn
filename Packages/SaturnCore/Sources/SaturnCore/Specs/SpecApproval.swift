import Foundation

public enum SpecApproval {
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
        ModelCatalog.agentProvider(for: chat.chatModel ?? fallback ?? AgentModel.opus.rawValue)
    }

    public static func checkerSteps(in pipeline: DeliveryPipeline) -> [String] {
        pipeline.checks.map(\.id)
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
            let known = checkerSteps.isEmpty ? "This run has no checker steps." : "Its checker steps are: \(checkerSteps.joined(separator: ", "))."
            problems.append("checkers names steps that don’t run a checker in this run: \(unknown.joined(separator: ", ")). \(known)")
        }
        return problems
    }

    public static func specProblems(_ workers: [SpecWorker], provider: AgentProvider) -> [String] {
        let allowed = ModelCatalog.crewModels(for: provider)
        let offPair = workers.filter { [.builder, .checker].contains($0.kind) }.compactMap { worker in
            worker.model.flatMap { allowed.contains($0) ? nil : "\(worker.name) (\($0))" }
        }
        guard !offPair.isEmpty else { return [] }
        return ["Builders and checkers take a model from \(ModelCatalog.crewModelList(for: provider)) (this chat runs on \(provider.title)). Not allowed: \(offPair.joined(separator: ", ")). \(rule)"]
    }
}

public struct SpecCrew: Sendable, Hashable {
    public var builders: [SpecWorker]
    public var checkers: [String: SpecWorker]

    public init(workers: [SpecWorker], checkerSteps: [String]) {
        builders = workers.filter { $0.kind == .builder }
        var remainingSteps = checkerSteps
        var unmatched: [SpecWorker] = []
        var checkers: [String: SpecWorker] = [:]
        for worker in workers where worker.kind == .checker {
            if let step = Self.step(for: worker, in: remainingSteps), let index = remainingSteps.firstIndex(of: step) {
                checkers[step] = worker
                remainingSteps.remove(at: index)
            } else {
                unmatched.append(worker)
            }
        }
        for (step, worker) in zip(remainingSteps, unmatched) { checkers[step] = worker }
        self.checkers = checkers
    }

    static func step(for worker: SpecWorker, in steps: [String]) -> String? {
        let named = DeliveryPipeline.checkID(worker.name)
        return steps.contains(named) ? named : preferredStep(for: worker.role)
    }

    static func preferredStep(for role: String) -> String? {
        let role = role.lowercased()
        if role.hasSuffix("reviewer") { return "review" }
        if role.hasPrefix("qa") { return "qa" }
        return nil
    }

    var builderModels: [String] { Self.unique(builders.compactMap(\.model)) }

    func checkerModels(forStep step: String) -> [String] {
        if let model = checkers[step]?.model { return [model] }
        return Self.unique(checkers.values.compactMap(\.model).sorted())
    }

    public func filling(_ plan: Plan) -> Plan {
        var filled = plan
        for (index, worker) in zip(filled.tasks.indices, builders) where filled.tasks[index].model == nil {
            filled.tasks[index].model = worker.model
            filled.tasks[index].modelReason = worker.modelReason
        }
        for (step, worker) in checkers.sorted(by: { $0.key < $1.key }) {
            guard let model = worker.model else { continue }
            if let index = filled.checkers.firstIndex(where: { $0.step == step }) {
                if filled.checkers[index].model == nil {
                    filled.checkers[index].model = model
                    filled.checkers[index].modelReason = worker.modelReason
                }
            } else {
                filled.checkers.append(PlanChecker(step: step, model: model, modelReason: worker.modelReason))
            }
        }
        return filled
    }

    public func offSpecProblems(in plan: Plan) -> [String] {
        let builderModels = builderModels
        var offSpec: [String] = []
        if !builderModels.isEmpty {
            offSpec += plan.tasks.compactMap { task in task.model.flatMap { builderModels.contains($0) ? nil : "\(task.title) (\($0))" } }
        }
        offSpec += plan.checkers.compactMap { checker in
            let allowed = checkerModels(forStep: checker.step)
            return checker.model.flatMap { allowed.isEmpty || allowed.contains($0) ? nil : "checker step \(checker.step) (\($0))" }
        }
        guard !offSpec.isEmpty else { return [] }
        return ["Use only the models approved in the spec (\(approvedList)). Not allowed: \(offSpec.joined(separator: ", ")). Leave model out and Saturn fills in the approved one."]
    }

    var approvedList: String {
        var parts: [String] = []
        if !builderModels.isEmpty { parts.append("builders: \(builderModels.joined(separator: ", "))") }
        for worker in checkers.sorted(by: { $0.key < $1.key }).map(\.value) {
            if let model = worker.model { parts.append("\(worker.name): \(model)") }
        }
        return parts.isEmpty ? "none" : parts.joined(separator: "; ")
    }

    private static func unique(_ models: [String]) -> [String] {
        var seen: Set<String> = []
        return models.filter { seen.insert($0).inserted }
    }
}
