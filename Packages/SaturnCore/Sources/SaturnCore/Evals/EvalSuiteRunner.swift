import Foundation

public struct EvalRunnerTiming: Sendable {
    public var pollInterval: Duration
    public var idleGrace: Duration

    public init(pollInterval: Duration = .milliseconds(500), idleGrace: Duration = .seconds(5)) {
        self.pollInterval = pollInterval
        self.idleGrace = idleGrace
    }
}

@MainActor
public final class EvalSuiteRunner {
    public typealias Judge = @MainActor (_ prompt: String, _ model: String) async -> String?

    public nonisolated static let defaultJudgeModel = "sonnet"
    public nonisolated static let judgeCallCostUSD = 0.02
    public nonisolated static let maxRepeats = 20

    let database: AppDatabase
    let chatSession: ChatSession
    let engine: RunEngine
    let runtime: AgentRuntime
    let paths: AppPaths
    let gitClient: @MainActor () -> GitClient?
    let judge: Judge
    let onProgress: @MainActor (EvalProgress) -> Void
    public var timing: EvalRunnerTiming
    private var tasks: [String: Task<Void, Never>] = [:]
    private var live: [String: EvalSuiteRun] = [:]
    private var repoPaths: [String: String] = [:]

    public init(
        database: AppDatabase, chatSession: ChatSession, engine: RunEngine, runtime: AgentRuntime, paths: AppPaths,
        timing: EvalRunnerTiming = EvalRunnerTiming(), git: @escaping @MainActor () -> GitClient?,
        judge: @escaping Judge, onProgress: @escaping @MainActor (EvalProgress) -> Void
    ) {
        self.database = database
        self.chatSession = chatSession
        self.engine = engine
        self.runtime = runtime
        self.paths = paths
        self.timing = timing
        self.gitClient = git
        self.judge = judge
        self.onProgress = onProgress
    }

    public nonisolated static func estimate(_ cases: [EvalCase], repeats: Int, labels: [EvalJudgeLabel]) -> EvalEstimate {
        let rounds = Double(max(repeats, 1))
        let rubricCases = cases.filter { $0.kind == .rubric }
        let rubricsUsed = Set(rubricCases.compactMap(\.rubric))
        let agreementCalls = rubricCases.isEmpty ? 0 : labels.filter { rubricsUsed.contains($0.rubric) }.count
        let judgeCalls = Double(rubricCases.count) * rounds + Double(agreementCalls)
        let baseline = cases.reduce(0) { $0 + $1.baselineCostUSD } * rounds
        let minutes = cases.reduce(0) { $0 + $1.timeoutMinutes } * rounds
        return EvalEstimate(estimatedUSD: baseline + judgeCalls * judgeCallCostUSD, estimatedMinutes: minutes)
    }

    public func run(id: String) throws -> EvalSuiteRun? {
        if let run = live[id] { return run }
        return try database.evalRun(id: id)
    }

    public func isActive(_ runID: String) -> Bool { tasks[runID] != nil }

    public func start(
        suite: EvalSuite, caseIDs: [String], repeats: Int, models: [String: String], judgeModel: String?, now: Date = .now
    ) throws -> String {
        guard (1...Self.maxRepeats).contains(repeats) else {
            throw EvalSuiteError.invalidField(file: "eval.suite.run", field: "repeats", reason: "must be between 1 and \(Self.maxRepeats)")
        }
        guard gitClient() != nil else { throw EvalSuiteError.unreadable(file: "git", reason: "git isn’t available, so no case can be cloned.") }
        var seen = Set<String>()
        let cases = try suite.cases(caseIDs.filter { seen.insert($0).inserted })
        let runID = Self.newRunID(now)
        let model = judgeModel?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? Self.defaultJudgeModel
        let run = EvalSuiteRun(
            runID: runID, state: .running, startedAt: now, endedAt: nil, configTag: nil, judgeModel: model, repeats: repeats,
            cases: cases.map { item in
                EvalCaseResult(caseID: item.id, kind: item.kind, title: item.title, attempts: (1...repeats).map { EvalAttempt(attempt: $0, status: .queued) })
            },
            totals: EvalTotals()
        )
        let repoPath = suite.root.deletingLastPathComponent().standardizedFileURL.path
        live[runID] = run
        repoPaths[runID] = repoPath
        try database.saveEvalRun(run, repoPath: repoPath)
        tasks[runID] = Task { [weak self] in
            await self?.execute(runID: runID, suite: suite, cases: cases, models: models)
        }
        return runID
    }

    public func cancel(runID: String) throws {
        guard let task = tasks[runID] else {
            guard try database.evalRun(id: runID) != nil else { throw EvalSuiteError.unknownRun(runID) }
            return
        }
        task.cancel()
    }

    public func wait(runID: String) async {
        await tasks[runID]?.value
    }

    public func recoverInterrupted(now: Date = .now) {
        for var run in (try? database.evalRuns()) ?? [] where run.state == .running && tasks[run.runID] == nil {
            for caseIndex in run.cases.indices {
                for attemptIndex in run.cases[caseIndex].attempts.indices where [.queued, .running].contains(run.cases[caseIndex].attempts[attemptIndex].status) {
                    run.cases[caseIndex].attempts[attemptIndex].status = .cancelled
                    run.cases[caseIndex].attempts[attemptIndex].failure = .cancelled
                    run.cases[caseIndex].attempts[attemptIndex].detail = "The daemon stopped while this attempt ran."
                }
            }
            run.state = .failed
            run.endedAt = now
            run.totals = EvalGrading.totals(run.cases, judgeAgreement: run.totals.judgeAgreement, extraCostUSD: 0)
            let repoPath = (try? database.evalRunRepoPath(id: run.runID)).flatMap { $0 } ?? ""
            try? database.saveEvalRun(run, repoPath: repoPath)
        }
    }

    static func newRunID(_ now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "eval-\(formatter.string(from: now))-\(UUID().uuidString.prefix(6).lowercased())"
    }

    private func execute(runID: String, suite: EvalSuite, cases: [EvalCase], models: [String: String]) async {
        var agreementCost = 0.0
        for (caseIndex, item) in cases.enumerated() {
            for attemptIndex in item.attemptRange(of: live[runID]) {
                if Task.isCancelled {
                    update(runID, caseIndex, attemptIndex) { $0.status = .cancelled; $0.failure = .cancelled }
                    continue
                }
                update(runID, caseIndex, attemptIndex) { $0.status = .running }
                let attempt = await runAttempt(item, number: attemptIndex + 1, runID: runID, suite: suite, models: models)
                update(runID, caseIndex, attemptIndex) { $0 = attempt }
            }
        }
        var agreement: Double?
        if !Task.isCancelled, let run = live[runID] {
            let rubricsUsed = Set(cases.filter { $0.kind == .rubric }.compactMap(\.rubric))
            let labels = suite.labels.filter { rubricsUsed.contains($0.rubric) }
            if !labels.isEmpty {
                var judged: [[EvalCriterionScore]] = []
                for label in labels {
                    guard let rubric = suite.rubrics[label.rubric] else { judged.append([]); continue }
                    let reply = await judge(EvalGrading.judgePrompt(rubric: rubric, request: "A labelled example.", sample: label.sample), run.judgeModel)
                    agreementCost += Self.judgeCallCostUSD
                    judged.append(reply.flatMap { EvalGrading.parseJudgement($0, rubric: rubric) } ?? [])
                }
                agreement = EvalGrading.agreement(judged: judged, labels: labels)
            }
        }
        guard var run = live[runID] else { return }
        run.state = Task.isCancelled ? .cancelled : .finished
        run.endedAt = .now
        run.totals = EvalGrading.totals(run.cases, judgeAgreement: agreement, extraCostUSD: agreementCost)
        live[runID] = run
        try? database.saveEvalRun(run, repoPath: repoPaths[runID] ?? "")
        try? FileManager.default.removeItem(at: paths.evalRunDirectory(runID))
        live[runID] = nil
        repoPaths[runID] = nil
        tasks[runID] = nil
    }

    private func update(_ runID: String, _ caseIndex: Int, _ attemptIndex: Int, _ change: (inout EvalAttempt) -> Void) {
        guard var run = live[runID] else { return }
        let before = run.cases[caseIndex].attempts[attemptIndex]
        change(&run.cases[caseIndex].attempts[attemptIndex])
        let after = run.cases[caseIndex].attempts[attemptIndex]
        run.totals = EvalGrading.totals(run.cases, judgeAgreement: nil)
        live[runID] = run
        try? database.saveEvalRun(run, repoPath: repoPaths[runID] ?? "")
        guard before.status != after.status || before.costUSD != after.costUSD else { return }
        onProgress(EvalProgress(runID: runID, caseID: run.cases[caseIndex].caseID, attempt: after.attempt, status: after.status, costUSD: after.costUSD))
    }

    func setConfigTag(_ runID: String, _ tag: EvalConfigTag?) {
        guard let tag, live[runID]?.configTag == nil else { return }
        live[runID]?.configTag = tag
    }

    private func runAttempt(_ item: EvalCase, number: Int, runID: String, suite: EvalSuite, models: [String: String]) async -> EvalAttempt {
        let started = ContinuousClock.now
        let deadline = started.advanced(by: .seconds(item.timeoutMinutes * 60))
        var attempt = EvalAttempt(attempt: number, status: .running)
        var context = EvalAttemptContext(item: item, suite: suite, deadline: deadline, runID: runID, number: number)
        do {
            try await prepare(&context, models: models)
            try await drive(&context, into: &attempt)
        } catch let stop as EvalStop {
            attempt.status = .failed
            attempt.passed = false
            attempt.failure = stop.failure
            attempt.detail = stop.detail
        } catch is CancellationError {
            attempt.status = .cancelled
            attempt.failure = .cancelled
            attempt.detail = "The suite run was cancelled."
        } catch {
            attempt.status = .failed
            attempt.failure = .pipelineFailed
            attempt.detail = error.localizedDescription
        }
        if attempt.status == .running {
            attempt.status = attempt.passed ? .passed : .failed
        }
        if let project = context.project, let projectID = project.id {
            attempt.costUSD += database.evalSpend(projectId: projectID)
            setConfigTag(runID, database.evalConfigTag(projectId: projectID))
        }
        attempt.minutes = Self.minutes(since: started)
        let finished = context
        await Task { await self.cleanUp(finished) }.value
        return attempt
    }

    static func minutes(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return (seconds / 60 * 100).rounded() / 100
    }

    private func prepare(_ context: inout EvalAttemptContext, models: [String: String]) async throws {
        guard let git = gitClient() else { throw EvalStop(failure: .setupFailed, detail: "git isn’t available.") }
        let item = context.item
        let directory = paths.evalAttemptDirectory(runID: context.runID, caseID: item.id, attempt: context.number)
        let scratch = EvalScratch(git: git, directory: directory)
        context.scratch = scratch
        try await scratch.clone(from: context.suite.root.deletingLastPathComponent(), at: item.repoCommit)
        try await scratch.commitModels(models)
        if let planted = item.plantedPatch {
            try await scratch.commitPatch(context.suite.file(planted, inCase: item.id), message: "Planted change")
        }
        context.setupHead = try await scratch.head()
        try Task.checkCancellation()
        let now = Date.now
        do {
            let project = try await database.writer.write { db in
                var project = Project(
                    name: "eval \(item.id)", path: directory.standardizedFileURL.path, isOpen: false, createdAt: now, lastOpenedAt: now, kind: .eval
                )
                try project.insert(db)
                return project
            }
            context.project = project
            guard let projectId = project.id else { throw EvalStop(failure: .setupFailed, detail: "The eval project wasn’t saved.") }
            let chat = try database.insert(Chat(
                projectId: projectId, title: item.title, body: item.request, source: .chat, status: .incoming,
                autoMerge: true, kind: .task, createdAt: now, updatedAt: now
            ))
            context.chat = chat
            try await chatSession.send(item.request, to: chat, in: project)
        } catch let stop as EvalStop {
            throw stop
        } catch {
            throw EvalStop(failure: .setupFailed, detail: "Couldn’t start the eval chat: \(error.localizedDescription)")
        }
    }

    private func drive(_ context: inout EvalAttemptContext, into attempt: inout EvalAttempt) async throws {
        let item = context.item
        var idleSince: ContinuousClock.Instant?
        var startedRun = false
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < context.deadline else {
                throw EvalStop(failure: .timeout, detail: "The case didn’t finish within \(item.timeoutMinutes.formatted()) minutes.")
            }
            guard let project = context.project, let projectId = project.id, let chat = context.chat, let taskId = chat.id else {
                throw EvalStop(failure: .setupFailed, detail: "The eval chat is missing.")
            }
            let questions = try database.openChatRequests(projectId: projectId)
            if item.kind == .rubric, context.rubric?.target == .commanderQuestions,
               let asked = questions.first(where: { $0.kind == .question }) {
                try await gradeRubric(&context, sample: Self.questionSample(asked), into: &attempt)
                return
            }
            try answer(questions, for: item)
            let runs = try database.runs(taskId: taskId)
            if let run = runs.last {
                if try await handle(run, context: &context, into: &attempt) { return }
                idleSince = nil
            } else {
                let owner = try database.chatOwner(taskId: taskId)
                let idle = owner.map { [.idle, .stopped, .failed].contains($0.status) } ?? false
                idleSince = idle ? (idleSince ?? .now) : nil
                let settled = idleSince.map { ContinuousClock.now - $0 >= timing.idleGrace } ?? false
                let draft = try SpecStore(paths: paths, database: database).draft(projectId: projectId, taskId: taskId)
                if item.kind == .rubric {
                    if settled { try await gradeRubric(&context, sample: rubricSample(draft: draft, projectId: projectId, target: context.rubric?.target), into: &attempt); return }
                } else if settled, owner?.status == .failed {
                    throw EvalStop(failure: .pipelineFailed, detail: owner?.lastError ?? "The chat owner failed before a run started.")
                } else if settled, !startedRun {
                    startedRun = true
                    if let draft, draft.status == .draft {
                        _ = try await chatSession.approveSpec(taskId: taskId, in: project)
                    } else {
                        _ = try await chatSession.startRun(on: chat, title: item.title, brief: item.request, in: project)
                    }
                    idleSince = nil
                }
            }
            try await Task.sleep(for: timing.pollInterval)
        }
    }

    private func answer(_ requests: [ChatRequest], for item: EvalCase) throws {
        for request in requests {
            switch request.kind {
            case .question:
                let asked = request.questions?.map(\.question) ?? []
                let prompts = asked.isEmpty ? [request.body.nilIfBlank ?? request.title] : asked
                var replies: [String] = []
                for prompt in prompts {
                    guard let reply = item.answer(for: prompt) ?? (asked.isEmpty ? nil : item.answer(for: request.body)) else {
                        throw EvalStop(failure: .unansweredQuestion, detail: prompt)
                    }
                    replies.append(prompts.count > 1 ? "\(prompt) \(reply)" : reply)
                }
                let reply = replies.joined(separator: "\n")
                guard let id = request.id else { continue }
                try database.resolveChatRequest(id: id, response: reply)
                if let agentID = request.agentId, let agent = try database.agent(id: agentID) {
                    runtime.session(for: agent)?.send(reply)
                }
            case .permission:
                throw EvalStop(failure: .unansweredQuestion, detail: "Permission asked: \(request.title)")
            default:
                continue
            }
        }
    }

    private func handle(_ run: Run, context: inout EvalAttemptContext, into attempt: inout EvalAttempt) async throws -> Bool {
        let item = context.item
        switch run.status {
        case .succeeded:
            try await grade(&context, run: run, into: &attempt)
            return true
        case .failed, .cancelled:
            if item.kind == .plantedBug {
                try gradePins(context, into: &attempt)
                attempt.detail = [attempt.detail, run.lastError].compactMap(\.self).joined(separator: " ").nilIfBlank
                return true
            }
            throw EvalStop(failure: .pipelineFailed, detail: run.lastError ?? "The run \(run.status.rawValue).")
        default:
            break
        }
        guard let runID = run.id, let hold = engine.holds[runID], hold.handledBy == .user else { return false }
        switch hold.reason {
        case .approval: try engine.resolveApproval(run, approved: true, note: "Approved by the eval suite.")
        case .gates: try engine.resolveGates(run, proceed: true, note: "Approved by the eval suite.")
        default:
            if item.kind == .plantedBug {
                try gradePins(context, into: &attempt)
                return true
            }
            throw EvalStop(failure: .pipelineFailed, detail: "The run stopped: \(hold.message)")
        }
        return false
    }

    private func grade(_ context: inout EvalAttemptContext, run: Run, into attempt: inout EvalAttempt) async throws {
        switch context.item.kind {
        case .replay: try await gradeReplay(context, into: &attempt)
        case .plantedBug: try gradePins(context, into: &attempt)
        case .rubric:
            let projectId = context.project?.id ?? 0
            let draft = try SpecStore(paths: paths, database: database).draft(projectId: projectId, taskId: context.chat?.id ?? 0)
            try await gradeRubric(&context, sample: rubricSample(draft: draft, projectId: projectId, target: context.rubric?.target), into: &attempt)
        }
    }

    private func gradeReplay(_ context: EvalAttemptContext, into attempt: inout EvalAttempt) async throws {
        guard let scratch = context.scratch, let base = context.setupHead else { throw EvalStop(failure: .setupFailed, detail: "The scratch clone is missing.") }
        let item = context.item
        let changed = try await scratch.changedFiles(since: base)
        var hiddenFiles: [String] = []
        if let hidden = item.hiddenTests {
            let patch = context.suite.file(hidden, inCase: item.id)
            hiddenFiles = EvalGrading.patchedFiles((try? String(contentsOf: patch, encoding: .utf8)) ?? "")
            try await scratch.applyHiddenTests(patch)
        }
        let environment = ProcessInfo.processInfo.environment.merging(runtime.processEnvironment) { _, new in new }
        for check in item.checks {
            try Task.checkCancellation()
            let outcome = try await EvalShell.run(check, in: scratch.directory, environment: environment, until: context.deadline)
            try Task.checkCancellation()
            if outcome.timedOut { throw EvalStop(failure: .timeout, detail: "Timed out running: \(check)") }
            guard outcome.exitCode == 0 else {
                throw EvalStop(failure: item.hiddenTests == nil ? .checkFailed : .hiddenTestsFailed, detail: "\(check) exited \(outcome.exitCode).\n\(outcome.output)")
            }
        }
        let allowed = item.expectedPaths.map { $0 + EvalGrading.alwaysAllowedPaths } ?? EvalGrading.expectedPaths(hiddenTestFiles: hiddenFiles)
        let outside = EvalGrading.filesOutside(changed, allowed: allowed)
        guard outside.isEmpty else {
            throw EvalStop(failure: .diffOutsideExpectedPaths, detail: outside.joined(separator: ", "))
        }
        attempt.passed = true
        attempt.detail = changed.isEmpty ? "The run changed no files." : "Changed \(changed.count) file\(changed.count == 1 ? "" : "s")."
    }

    private func gradePins(_ context: EvalAttemptContext, into attempt: inout EvalAttempt) throws {
        guard let taskId = context.chat?.id else { return }
        let found = try database.runs(taskId: taskId).compactMap(\.id).flatMap { try database.pins(runId: $0) }
            .map { EvalFoundPin(file: $0.file, startLine: $0.startLine, endLine: $0.endLine) }
        let score = EvalGrading.pinScore(found: found, expected: context.item.expectedPins ?? [])
        attempt.recall = score.recall
        attempt.precision = score.precision
        attempt.passed = score.recall >= EvalGrading.plantedBugPassRecall
        attempt.detail = "\(found.count) pin\(found.count == 1 ? "" : "s") found."
    }

    private func gradeRubric(_ context: inout EvalAttemptContext, sample: String, into attempt: inout EvalAttempt) async throws {
        guard let rubric = context.rubric else { throw EvalStop(failure: .setupFailed, detail: "The case has no rubric.") }
        let model = live[context.runID]?.judgeModel ?? Self.defaultJudgeModel
        let reply = await judge(EvalGrading.judgePrompt(rubric: rubric, request: context.item.request, sample: sample), model)
        attempt.costUSD += Self.judgeCallCostUSD
        guard let reply, let criteria = EvalGrading.parseJudgement(reply, rubric: rubric) else {
            throw EvalStop(failure: .judgeFailed, detail: reply.map { String($0.prefix(500)) } ?? "The judge didn’t reply.")
        }
        attempt.criteria = criteria
        attempt.score = EvalGrading.normalizedScore(criteria)
        attempt.passed = (attempt.score ?? 0) >= EvalGrading.rubricPassScore
    }

    private func rubricSample(draft: SpecDocument?, projectId: Int64, target: EvalRubricTarget?) -> String {
        if target == .commanderQuestions {
            let spec = draft.map { "\n\nIt drafted this spec instead:\n\n\($0.markdown)" } ?? ""
            return "The Commander asked no questions." + spec
        }
        if let draft { return draft.markdown }
        return "The Commander drafted no spec."
    }

    static func questionSample(_ request: ChatRequest) -> String {
        let asked = request.questions?.map { question -> String in
            question.options.isEmpty ? "- \(question.question)" : "- \(question.question) (options: \(question.options.joined(separator: ", ")))"
        } ?? []
        return ([request.body] + asked).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func cleanUp(_ context: EvalAttemptContext) async {
        if let project = context.project, let projectId = project.id {
            if let taskId = context.chat?.id {
                for run in (try? database.runs(taskId: taskId)) ?? [] where run.isActive {
                    try? await engine.cancel(run)
                }
            }
            if let git = gitClient() {
                for agent in (try? database.agents(inProject: projectId)) ?? [] {
                    guard let session = runtime.session(for: agent) else { continue }
                    try? await runtime.delete(session, in: project, git: git, deleteBranch: true)
                }
            }
            try? database.forgetProject(id: projectId)
        }
        if let directory = context.scratch?.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

struct EvalAttemptContext {
    let item: EvalCase
    let suite: EvalSuite
    let deadline: ContinuousClock.Instant
    let runID: String
    let number: Int
    var scratch: EvalScratch?
    var setupHead: String?
    var project: Project?
    var chat: Chat?

    init(item: EvalCase, suite: EvalSuite, deadline: ContinuousClock.Instant, runID: String, number: Int) {
        self.runID = runID
        self.number = number
        self.item = item
        self.suite = suite
        self.deadline = deadline
    }

    var rubric: EvalRubric? { item.rubric.flatMap { suite.rubrics[$0] } }

}

extension EvalCase {
    func attemptRange(of run: EvalSuiteRun?) -> Range<Int> {
        0..<(run?.cases.first(where: { $0.caseID == id })?.attempts.count ?? 0)
    }
}
