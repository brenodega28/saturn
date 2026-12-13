import Foundation

public struct RunTurns: Sendable, Hashable {
    public var running: Int
    public var heldQueued: Int

    public init(running: Int = 0, heldQueued: Int = 0) {
        self.running = running
        self.heldQueued = heldQueued
    }
}

extension PipelineStep {
    var usesAgents: Bool { [.plan, .build, .check].contains(kind) }
}

extension RunEngine {
    public func updatePlanLimitGuards(_ guards: [PlanLimitGuard]) {
        planLimitGuards = guards
        releaseClearedPlanLimitHolds()
        holdStalledRuns()
        planLimitReleased?()
    }

    public func releaseExpiredPlanLimitHolds() {
        let now = clock()
        releasePlanLimitHolds { tripped, _ in tripped.resetsAt.map { now >= $0 } ?? false }
        planLimitReleased?()
    }

    public func evaluatePlanLimitHolds() {
        holdStalledRuns()
    }

    public func planLimitDecision(for agent: Agent) -> PlanLimitDecision {
        guard let kind = agent.kind, [.pilot, .builder, .checker].contains(kind), let run = activeRun(of: agent) else { return .allow }
        let provider = AgentProvider.forModel(agent.model)
        guard let blocking = blockingGuard(for: provider, run: run) else { return .allow }
        guard planLimitFailover(provider) else { return .hold }
        announceFailover(run, from: blocking)
        return .failover
    }

    public func resolvePlanLimit(_ run: Run, resumeAnyway: Bool) throws {
        var loaded = try load(run)
        let hold = try requireHold(loaded, .planLimit)
        guard resumeAnyway else {
            try fail(&loaded, message: hold.message, response: "fail")
            return
        }
        let overrides = planLimitGuards.filter { blocks($0, loaded) }
        loaded.state.planLimitOverrides = loaded.state.planLimitOverrides.filter { old in !overrides.contains { $0.provider == old.provider } } + overrides
        try resumeFromPlanLimit(&loaded, response: "continue")
        planLimitReleased?()
    }

    public func resolveHold(_ run: Run, action: HoldAction) throws {
        let hold = try load(run).state.hold
        switch (hold?.reason, action) {
        case (.planLimit?, .continue): try resolvePlanLimit(run, resumeAnyway: true)
        case (.planLimit?, .fail): try resolvePlanLimit(run, resumeAnyway: false)
        case (.gates?, _): try resolveGates(run, proceed: action == .continue)
        case (.loopLimit?, .continue), (.loopLimit?, .fail): try resolveLoopLimit(run, continueOnce: action == .continue)
        case (.stepFailed?, .retry), (.timedOut?, .retry), (.stepFailed?, .fail), (.timedOut?, .fail): try resolveFailure(run, retry: action == .retry)
        default: throw RunEngineError.invalidState("“\(action.rawValue)” doesn’t fit this hold (\(hold?.reason.rawValue ?? "none")).")
        }
    }

    func holdForPlanLimit(_ loaded: inout LoadedRun, stepId: String, runStepId: Int64? = nil) throws -> Bool {
        guard let blocking = planLimitGuards.first(where: { blocks($0, loaded) && !planLimitFailover($0.provider) }) else { return false }
        try hold(
            &loaded, .planLimit, stepId: stepId, runStepId: runStepId, title: PlanLimitNotice.paused(blocking),
            body: "Saturn lets in-flight turns finish, then waits for the window to reset. Resume anyway to keep going now, or fail the run.",
            planLimit: blocking
        )
        return true
    }

    private func blocks(_ guardrail: PlanLimitGuard, _ loaded: LoadedRun) -> Bool {
        providers(of: loaded).contains(guardrail.provider) && !isOverridden(guardrail, in: loaded.state)
    }

    private func blockingGuard(for provider: AgentProvider, run: Run) -> PlanLimitGuard? {
        guard let id = run.id, let state = try? database.engineState(runId: id) else { return nil }
        return planLimitGuards.first { $0.provider == provider && !isOverridden($0, in: state) }
    }

    private func isOverridden(_ guardrail: PlanLimitGuard, in state: RunEngineState) -> Bool {
        state.planLimitOverrides.contains { $0.isSameWindow(as: guardrail) }
    }

    private func providers(of loaded: LoadedRun) -> Set<AgentProvider> {
        var providers = Set((try? database.task(id: loaded.run.taskId))?.agentProviders ?? [])
        for checker in loaded.state.crew?.checkers ?? [] {
            if let model = checker.model { providers.insert(.forModel(model)) }
        }
        if providers.isEmpty { providers.insert(.claude) }
        return providers
    }

    private func activeRun(of agent: Agent) -> Run? {
        if let runId = agent.runId { return runs[runId] }
        guard agent.kind == .pilot, let taskId = agent.taskId else { return nil }
        return runs.values.filter { $0.taskId == taskId }.min { ($0.startedAt, $0.id ?? 0) < ($1.startedAt, $1.id ?? 0) }
    }

    private func announceFailover(_ run: Run, from blocking: PlanLimitGuard) {
        guard let runId = run.id else { return }
        let key = "\(runId)|\(blocking.provider.wireId)|\(blocking.window)|\(blocking.resetsAt?.timeIntervalSince1970 ?? 0)"
        guard announcedFailovers.insert(key).inserted else { return }
        let text = PlanLimitNotice.failedOver(blocking, to: blocking.provider.other)
        try? database.insert(ChatMessage(projectId: run.projectId, taskId: run.taskId, kind: .note, text: text, runId: runId, createdAt: clock()))
    }

    private func holdStalledRuns() {
        for run in runs.values where run.status == .running {
            guard let runId = run.id, var loaded = try? load(runId), loaded.state.hold == nil else { continue }
            let turns = runTurns(runId)
            guard turns.running == 0, turns.heldQueued > 0 else { continue }
            let stepId = loaded.state.cursor?.stepId ?? run.currentStep ?? ""
            _ = try? holdForPlanLimit(&loaded, stepId: stepId)
        }
    }

    private func releaseClearedPlanLimitHolds() {
        releasePlanLimitHolds { _, loaded in
            !planLimitGuards.contains { blocks($0, loaded) && !planLimitFailover($0.provider) }
        }
    }

    private func releasePlanLimitHolds(where isCleared: (PlanLimitGuard, LoadedRun) -> Bool) {
        for (runId, hold) in holds where hold.reason == .planLimit {
            guard var loaded = try? load(runId), let tripped = loaded.state.hold?.planLimit, isCleared(tripped, loaded) else { continue }
            loaded.state.planLimitOverrides.removeAll { override in !planLimitGuards.contains { $0.isSameWindow(as: override) } }
            try? resumeFromPlanLimit(&loaded, response: "auto_resume")
            try? database.insert(ChatMessage(
                projectId: loaded.run.projectId, taskId: loaded.run.taskId, kind: .note,
                text: PlanLimitNotice.resumed(tripped), runId: runId, createdAt: clock()
            ))
        }
    }

    private func resumeFromPlanLimit(_ loaded: inout LoadedRun, response: String) throws {
        let runID = try loaded.id
        try release(&loaded, response: response)
        try commit(loaded)
        guard !isDriving(runID: runID) else { return }
        try interruptInFlightSteps(runID: runID)
        launch(runID)
    }
}
