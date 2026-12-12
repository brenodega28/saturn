import Foundation

public struct DryRunScript: Sendable, Hashable {
    public var taskTitle: String
    public var taskBody: String
    public var diff: DiffInfo
    public var outcomes: [String: [String]]

    public init(
        taskTitle: String = "Sample task", taskBody: String = "A dry run with every agent stubbed.",
        diff: DiffInfo = DiffInfo(paths: ["src/app.swift"], lines: 40), outcomes: [String: [String]] = [:]
    ) {
        self.taskTitle = taskTitle
        self.taskBody = taskBody
        self.diff = diff
        self.outcomes = outcomes
    }

    public func outcome(for step: PipelineStep, iteration: Int) -> String {
        let scripted = outcomes[step.id] ?? []
        if scripted.indices.contains(iteration - 1) { return scripted[iteration - 1] }
        return Self.happyOutcome(for: step)
    }

    public static func options(for step: PipelineStep) -> [String] {
        switch step.kind {
        case .checks, .gates: [StepOutcome.passed]
        case .check where step.tests: [StepOutcome.passed, StepOutcome.failed]
        case .check, .approve: [StepOutcome.approved, StepOutcome.changesRequested]
        case .plan, .build, .merge: [StepOutcome.done]
        }
    }

    public static func happyOutcome(for step: PipelineStep) -> String {
        options(for: step).first ?? StepOutcome.done
    }
}

@MainActor
public final class DryRunDriver: WorkflowDriver {
    public let script: DryRunScript
    public private(set) var calledSteps: [String] = []
    public private(set) var finished = false

    public init(script: DryRunScript) {
        self.script = script
    }

    public func runAgentStep(_ context: StepContext) async throws -> StepResult {
        calledSteps.append(context.step.id)
        let title = context.step.displayTitle
        if context.step.kind == .plan {
            let plan = Self.samplePlan
            return StepResult(outcome: StepOutcome.done, output: StepOutput(plan: plan, summary: plan.summary))
        }
        let outcome = script.outcome(for: context.step, iteration: context.iteration)
        return .verdict(Verdict(outcome: outcome, summary: "Dry run: “\(title)” answered \(outcome)."))
    }

    public func runSpawnStep(_ context: SpawnContext) async throws -> StepResult {
        calledSteps.append(context.step.step.id)
        let results = context.plan.tasks.map { TaskResult(planTaskId: $0.id, agentName: "Stub \($0.agent.name)", summary: "Dry run: built “\($0.title)”.") }
        return StepResult(outcome: StepOutcome.done, output: StepOutput(summary: "Dry run: \(results.count) stubbed agents finished.", taskResults: results))
    }

    public func runCheckStep(_ context: StepContext) async throws -> StepResult {
        calledSteps.append(context.step.id)
        let outcome = script.outcome(for: context.step, iteration: context.iteration)
        return StepResult(outcome: outcome, output: StepOutput(summary: "Dry run: checks stubbed as \(outcome)."))
    }

    public func runGateStep(_ context: StepContext) async throws -> StepResult {
        calledSteps.append(context.step.id)
        let outcome = script.outcome(for: context.step, iteration: context.iteration)
        return StepResult(outcome: outcome, output: StepOutput(summary: "Dry run: gates stubbed as passing.", gates: GateReport()))
    }

    public func diffInfo(_ run: Run) async -> DiffInfo {
        script.diff
    }

    public func finish(_ run: Run) async throws -> FinishResult {
        finished = true
        return FinishResult(summary: "Dry run: would queue the work to merge.")
    }

    public func cancel(_ run: Run) async {}

    public func mergeDelivery(_ run: Run, method: MergeMethod) async throws -> String {
        "Dry run: would \(Self.describe(method)) \(run.deliveryBranch ?? "the delivery branch") into \(run.baseBranch ?? "the base branch")."
    }

    public func pushBase(_ run: Run) async throws -> String {
        "Dry run: would push \(run.baseBranch ?? "the base branch") to origin."
    }

    static let samplePlan = Plan(summary: "Dry run plan", tasks: (1...2).map {
        PlanTask(id: "sample-\($0)", title: "Sample task \($0)", agent: .builder)
    })

    public static func describe(_ method: MergeMethod) -> String {
        switch method {
        case .mergeCommit: "merge"
        case .squash: "squash and merge"
        case .rebase: "rebase and merge"
        }
    }
}

public struct DryRunStep: Sendable, Hashable, Identifiable {
    public var id: Int
    public var stepId: String
    public var iteration: Int
    public var status: RunStepStatus
    public var outcome: String?
    public var summary: String?

    public init(id: Int, stepId: String, iteration: Int, status: RunStepStatus, outcome: String?, summary: String?) {
        self.id = id
        self.stepId = stepId
        self.iteration = iteration
        self.status = status
        self.outcome = outcome
        self.summary = summary
    }
}

public struct DryRunTransition: Sendable, Hashable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

public struct DryRunReport: Sendable, Hashable {
    public var steps: [DryRunStep]
    public var status: RunStatus
    public var error: String?
    public var notes: [String]

    public init(steps: [DryRunStep], status: RunStatus, error: String? = nil, notes: [String] = []) {
        self.steps = steps
        self.status = status
        self.error = error
        self.notes = notes
    }

    public var path: [String] {
        var path: [String] = []
        for step in steps where path.last != step.stepId {
            path.append(step.stepId)
        }
        return path
    }

    public var visitedNodes: Set<String> { Set(path) }

    public var transitions: Set<DryRunTransition> {
        let path = path
        return Set(zip(path, path.dropFirst()).map { DryRunTransition(from: $0, to: $1) })
    }

    public func visits(of nodeID: String) -> Int {
        steps.filter { $0.stepId == nodeID }.map(\.iteration).max() ?? 0
    }
}

@MainActor
public enum DryRun {
    public static func run(crew: PipelineCrew = PipelineCrew(), script: DryRunScript, maxDecisions: Int = 100) async throws -> DryRunReport {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: FileManager.default.temporaryDirectory.appending(path: "saturn-dry-run", directoryHint: .isDirectory))
        guard let projectId = project.id else { throw RunEngineError.invalidState("The dry run couldn’t create a project.") }
        let task = try database.insert(Chat(
            projectId: projectId, title: script.taskTitle, body: script.taskBody, source: .chat, status: .incoming, createdAt: .now, updatedAt: .now
        ))
        let engine = RunEngine(database: database, driver: DryRunDriver(script: script))
        let pipeline = DeliveryPipeline(crew: crew)
        let started = try engine.start(task: task, project: project, crew: crew)
        guard let runID = started.id else { throw RunEngineError.runNotFound }
        var notes: [String] = []
        var decisions = 0
        while true {
            await engine.waitUntilIdle(runID: runID)
            guard let run = try database.run(id: runID), run.isActive else { break }
            guard let hold = try database.engineState(runId: runID).hold else {
                if engine.isDriving(runID: runID) { continue }
                break
            }
            decisions += 1
            if decisions > maxDecisions {
                notes.append("Stopped after \(maxDecisions) decisions.")
                try await engine.cancel(run)
                break
            }
            try resolve(hold, run: run, pipeline: pipeline, script: script, engine: engine, database: database, notes: &notes)
        }
        guard let finished = try database.run(id: runID) else { throw RunEngineError.runNotFound }
        let steps = try database.runSteps(runId: runID).enumerated().map { index, row in
            DryRunStep(
                id: index, stepId: row.stepId, iteration: row.iteration, status: row.status, outcome: row.outcome,
                summary: row.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.summary
            )
        }
        return DryRunReport(steps: steps, status: finished.status, error: finished.lastError, notes: notes)
    }

    private static func resolve(
        _ hold: RunHold, run: Run, pipeline: DeliveryPipeline, script: DryRunScript, engine: RunEngine,
        database: AppDatabase, notes: inout [String]
    ) throws {
        let title = RunTimeline.title(ofStep: hold.stepId, in: pipeline)
        switch hold.reason {
        case .approval:
            let iteration = try hold.runStepId.flatMap { try database.runStep(id: $0) }?.iteration ?? 1
            let outcome = pipeline.step(hold.stepId).map { script.outcome(for: $0, iteration: iteration) } ?? StepOutcome.approved
            let approved = outcome == StepOutcome.approved
            notes.append("“\(title)” \(approved ? "approved" : "sent back with changes") by the script.")
            try engine.resolveApproval(run, approved: approved, note: "Dry run")
        case .loopLimit:
            notes.append("“\(title)” hit the round limit; the run stops here.")
            try engine.resolveLoopLimit(run, continueOnce: false)
        case .gates:
            notes.append("Gate findings on “\(title)” accepted automatically.")
            try engine.resolveGates(run, proceed: true, note: "Dry run")
        case .stepFailed, .timedOut:
            notes.append(hold.message)
            try engine.resolveFailure(run, retry: false)
        }
    }
}
