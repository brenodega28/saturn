import Foundation
import Testing
@testable import SaturnCore

struct ScriptedFailure: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

@MainActor
final class ScriptedRunDriver: RunDriver {
    enum Reply {
        case result(StepResult)
        case failure(String)
        case error(any Error)
        case hang
        case gated(ReplyGate)
    }

    var replies: [String: [Reply]] = [:]
    var finishReplies: [Result<FinishResult, ScriptedFailure>] = []
    var mergeReplies: [Result<String, ScriptedFailure>] = []
    var pushReplies: [Result<String, ScriptedFailure>] = []
    var diff = DiffInfo()
    private(set) var agentCalls: [StepContext] = []
    private(set) var spawnCalls: [SpawnContext] = []
    private(set) var checkCalls: [StepContext] = []
    private(set) var gateCalls: [StepContext] = []
    private(set) var calls: [(stepId: String, start: StepStart)] = []
    private(set) var finishCalls: [Int64] = []
    private(set) var diffRequests = 0
    private(set) var cancelledRuns: [Int64] = []
    private(set) var mergeCalls: [MergeMethod] = []
    private(set) var pushCalls: [Int64] = []

    func script(_ stepId: String, _ replies: Reply...) {
        self.replies[stepId, default: []] += replies
    }

    var calledSteps: [String] {
        (agentCalls.map { ($0.runStepID, $0.step.id) } + spawnCalls.map { ($0.step.runStepID, $0.step.step.id) })
            .sorted { $0.0 < $1.0 }.map(\.1)
    }

    func runAgentStep(_ context: StepContext) async throws -> StepResult {
        agentCalls.append(context)
        calls.append((context.step.id, context.start))
        return try await reply(for: context.step.id)
    }

    func runSpawnStep(_ context: SpawnContext) async throws -> StepResult {
        spawnCalls.append(context)
        calls.append((context.step.step.id, context.step.start))
        return try await reply(for: context.step.step.id)
    }

    func runCheckStep(_ context: StepContext) async throws -> StepResult {
        checkCalls.append(context)
        calls.append((context.step.id, context.start))
        if let queue = replies[context.step.id], !queue.isEmpty {
            return try await reply(for: context.step.id)
        }
        return StepResult(outcome: StepOutcome.passed, output: StepOutput(summary: "Checks passed."))
    }

    func runGateStep(_ context: StepContext) async throws -> StepResult {
        gateCalls.append(context)
        calls.append((context.step.id, context.start))
        if let queue = replies[context.step.id], !queue.isEmpty {
            return try await reply(for: context.step.id)
        }
        return StepResult(outcome: StepOutcome.passed, output: StepOutput(summary: "Gates passed.", gates: GateReport()))
    }

    func diffInfo(_ run: Run) async -> DiffInfo {
        diffRequests += 1
        return diff
    }

    func finish(_ run: Run) async throws -> FinishResult {
        finishCalls.append(run.id ?? 0)
        guard !finishReplies.isEmpty else {
            return FinishResult(summary: "Merged crew/delivery-run-\(run.id ?? 0) into main.", baseBranch: "main", mergedIntoBase: true)
        }
        return try finishReplies.removeFirst().get()
    }

    func cancel(_ run: Run) async {
        if let id = run.id { cancelledRuns.append(id) }
    }

    func mergeDelivery(_ run: Run, method: MergeMethod) async throws -> String {
        mergeCalls.append(method)
        guard !mergeReplies.isEmpty else { return "Merged \(run.deliveryBranch ?? "") into \(run.baseBranch ?? "")." }
        return try mergeReplies.removeFirst().get()
    }

    func pushBase(_ run: Run) async throws -> String {
        pushCalls.append(run.id ?? 0)
        guard !pushReplies.isEmpty else { return "Pushed \(run.baseBranch ?? "") to origin · abc1234" }
        return try pushReplies.removeFirst().get()
    }

    private func reply(for stepId: String) async throws -> StepResult {
        guard var queue = replies[stepId], !queue.isEmpty else { throw ScriptedFailure(message: "No scripted reply for \(stepId)") }
        let next = queue.removeFirst()
        replies[stepId] = queue
        switch next {
        case .result(let result):
            return result
        case .failure(let message):
            throw ScriptedFailure(message: message)
        case .error(let error):
            throw error
        case .hang:
            while true { try await Task.sleep(for: .seconds(3600)) }
        case .gated(let gate):
            return await gate.wait()
        }
    }
}

@MainActor
final class ReplyGate {
    private var result: StepResult?
    private var waiter: CheckedContinuation<StepResult, Never>?

    func wait() async -> StepResult {
        if let result { return result }
        return await withCheckedContinuation { waiter = $0 }
    }

    func open(_ result: StepResult) {
        self.result = result
        waiter?.resume(returning: result)
        waiter = nil
    }
}

@MainActor
struct WorkflowHarness {
    let database: AppDatabase
    let driver: ScriptedRunDriver
    let engine: RunEngine
    let project: Project
    let repository: URL

    static func make(minute: Duration = .seconds(60)) throws -> WorkflowHarness {
        let repository = FileManager.default.temporaryDirectory.appending(path: "saturn-workflow-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        try LegacyWorkflows.install(repository: repository)
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: repository)
        let driver = ScriptedRunDriver()
        let engine = RunEngine(database: database, driver: driver, minute: minute)
        return WorkflowHarness(database: database, driver: driver, engine: engine, project: project, repository: repository)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: repository)
    }

    func makeTask(title: String = "Refunds v2", labels: [String] = []) throws -> Chat {
        let projectId = try #require(project.id)
        return try database.insert(Chat(
            projectId: projectId, title: title, body: "Let support agents refund orders.", source: .chat,
            status: .incoming, labels: labels, createdAt: .now, updatedAt: .now
        ))
    }

    func start(_ crew: PipelineCrew = WorkflowHarness.crew, labels: [String] = []) async throws -> Int64 {
        let id = try startWithoutWaiting(crew, labels: labels)
        await engine.waitUntilIdle(runID: id)
        return id
    }

    func startWithoutWaiting(_ crew: PipelineCrew = WorkflowHarness.crew, labels: [String] = []) throws -> Int64 {
        try #require(try engine.start(task: try makeTask(labels: labels), project: project, crew: crew).id)
    }

    func startBuilding(_ crew: PipelineCrew = WorkflowHarness.crew) async throws -> Int64 {
        driver.script(DeliveryPipeline.planID, .result(.plan(Self.plan)))
        return try await start(crew)
    }

    func run(_ id: Int64) throws -> Run {
        try #require(try database.run(id: id))
    }

    func task(of id: Int64) throws -> Chat {
        try #require(try database.task(id: try run(id).taskId))
    }

    func steps(_ id: Int64) throws -> [RunStep] {
        try database.runSteps(runId: id)
    }

    func hold(_ id: Int64) throws -> RunHold? {
        try database.engineState(runId: id).hold
    }

    func settle(_ id: Int64) async {
        await engine.waitUntilIdle(runID: id)
    }

    static let reviewer = PipelineChecker(name: "reviewer", role: "code-reviewer")
    static let qa = PipelineChecker(name: "qa", role: "qa-tester")
    static let crew = PipelineCrew(checkers: [reviewer, qa])
    static let buildersOnly = PipelineCrew()
    static let reviewOnly = PipelineCrew(checkers: [reviewer])
    static let review = reviewer.stepID
    static let test = qa.stepID

    static let plan = Plan(summary: "Add a refund endpoint and a button.", tasks: [
        PlanTask(id: "api", title: "Refund API"),
        PlanTask(id: "ui", title: "Refund button"),
    ])

    static func verdict(_ outcome: String, _ summary: String = "", issues: [ReviewIssue] = [], cost: Double = 0) -> ScriptedRunDriver.Reply {
        .result(.verdict(Verdict(outcome: outcome, summary: summary, issues: issues), costUSD: cost))
    }

    static func done(_ summary: String = "Built it", heads: [String: String] = [:], cost: Double = 0) -> ScriptedRunDriver.Reply {
        .result(.done(summary, branchHeads: heads, costUSD: cost))
    }
}
