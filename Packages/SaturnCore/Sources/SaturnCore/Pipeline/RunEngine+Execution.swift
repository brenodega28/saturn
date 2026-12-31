import Foundation

extension RunEngine {
    func drive(_ runID: Int64) async {
        defer { driver.releaseHeldTurns(runId: runID) }
        while !Task.isCancelled {
            do {
                guard try await advance(runID) else { return }
            } catch {
                guard !Task.isCancelled, var loaded = try? load(runID), loaded.run.status == .running else { return }
                try? fail(&loaded, message: error.localizedDescription)
                return
            }
        }
    }

    private func advance(_ runID: Int64) async throws -> Bool {
        var loaded = try load(runID)
        guard loaded.run.status == .running, loaded.state.hold == nil, var cursor = loaded.state.cursor else { return false }
        if loaded.pipeline.step(cursor.stepId) == nil, let mapped = Self.legacyStep(cursor.stepId, in: loaded.pipeline) {
            cursor.stepId = mapped
            loaded.state.cursor = cursor
        }
        guard let step = loaded.pipeline.step(cursor.stepId) else { throw RunEngineError.unknownStep(cursor.stepId) }
        if step.usesAgents, try holdForPlanLimit(&loaded, stepId: step.id) { return false }
        switch step.kind {
        case .plan, .build, .checks, .gates, .check:
            return try await executeWork(&loaded, step: step, cursor: cursor)
        case .approve:
            if autoMerges(loaded.run) { return try autoApprove(&loaded, step: step, cursor: cursor) }
            let runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .waitingOnYou)
            var body = "Approve “\(loaded.run.title)” or send it back with changes."
            if !loaded.state.reviewNotes.isEmpty {
                body += "\n\nReviewer comments that weren’t addressed:\n" + loaded.state.reviewNotes.map { "• \($0)" }.joined(separator: "\n")
            }
            try hold(&loaded, .approval, stepId: step.id, runStepId: runStep.id, title: step.displayTitle, body: body)
            return false
        case .merge:
            return try await finish(&loaded, step: step, cursor: cursor)
        }
    }

    private func autoApprove(_ loaded: inout LoadedRun, step: PipelineStep, cursor: RunCursor) throws -> Bool {
        var runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .running)
        let verdict = Verdict(outcome: StepOutcome.approved, summary: Self.autoApprovedNote)
        let output = StepOutput(verdict: verdict, summary: verdict.summary)
        runStep.outcome = StepOutcome.approved
        runStep.output = encode(output)
        runStep.status = .succeeded
        runStep.endedAt = clock()
        loaded.state.reviewNotes = []
        return try route(&loaded, from: step, outcome: StepOutcome.approved, output: output, steps: [runStep])
    }

    static let autoApprovedNote = "Auto-approved (Vibe mode)"

    func autoMerges(_ run: Run) -> Bool {
        ((try? database.task(id: run.taskId)) ?? nil)?.autoMerge == true
    }

    static func legacyStep(_ stepId: String, in pipeline: DeliveryPipeline) -> String? {
        if DeliveryPipeline.isMerge(stepId) { return pipeline.mergeStep?.id }
        return (pipeline.checks.first ?? pipeline.first(.approve))?.id
    }

    private func executeWork(_ loaded: inout LoadedRun, step: PipelineStep, cursor: RunCursor) async throws -> Bool {
        let runID = try loaded.id
        let (task, project) = try taskAndProject(of: loaded.run)
        if step.kind == .build {
            try await waitForReviewCapacity(runID: runID, project: project)
            loaded = try load(runID)
            guard loaded.run.status == .running else { return false }
        }
        let inputs = try makeInputs(loaded, step: step, task: task)
        let runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .running, input: encode(inputs))
        guard let runStepID = runStep.id else { throw RunEngineError.runNotFound }
        let context = StepContext(
            run: loaded.run, task: task, project: project, step: step, kind: step.agent, iteration: cursor.iteration,
            attempt: cursor.attempt, runStepID: runStepID, start: cursor.start, inputs: inputs
        )
        let driver = self.driver
        let result: Result<StepResult, any Error>
        if step.kind == .build {
            guard let plan = inputs.plan else {
                return try handleFailure(runID: runID, stepId: step.id, runStepID: runStepID, error: RunEngineError.noApprovedPlan)
            }
            let spawn = SpawnContext(step: context, plan: plan)
            result = await race(stepId: step.id, timeoutMinutes: nil) { try await driver.runSpawnStep(spawn) }
        } else if step.kind == .checks {
            result = await race(stepId: step.id, timeoutMinutes: nil) { try await driver.runCheckStep(context) }
        } else if step.kind == .gates {
            result = await race(stepId: step.id, timeoutMinutes: nil) { try await driver.runGateStep(context) }
        } else {
            result = await race(stepId: step.id, timeoutMinutes: nil) { try await driver.runAgentStep(context) }
        }
        guard !Task.isCancelled, try isStillRunning(runStepID) else { return false }
        switch result {
        case .failure(let error):
            return try handleFailure(runID: runID, stepId: step.id, runStepID: runStepID, error: error)
        case .success(let value):
            return try completeWork(runID: runID, step: step, runStepID: runStepID, result: value)
        }
    }

    private func completeWork(runID: Int64, step: PipelineStep, runStepID: Int64, result: StepResult) throws -> Bool {
        var loaded = try load(runID)
        guard var runStep = try database.runStep(id: runStepID) else { throw RunEngineError.runNotFound }
        runStep.costUSD = result.costUSD
        runStep.outcome = result.outcome
        runStep.output = encode(result.output)
        loaded.run.costUSD += result.costUSD
        if step.kind == .gates, let gates = result.output.gates, !gates.passed {
            runStep.status = .waitingOnYou
            try hold(
                &loaded, .gates, stepId: step.id, runStepId: runStepID, outcome: result.outcome,
                title: "“\(loaded.run.title)” needs your decision on \(gates.blocking.count) gate finding\(gates.blocking.count == 1 ? "" : "s")",
                body: gates.plainSummary, steps: [runStep]
            )
            return false
        }
        runStep.status = .succeeded
        runStep.endedAt = clock()
        loaded.run.lastError = nil
        loaded.state.infraRetries[step.id] = nil
        if step.kind == .build, try changedNothing(since: step.id, runID: runID, runStepID: runStepID, heads: result.output.branchHeads) {
            try hold(
                &loaded, .loopLimit, stepId: step.id, runStepId: runStepID, outcome: result.outcome,
                title: "“\(step.displayTitle)” changed nothing since the last round",
                body: "No branch has a new commit, so the next step would check the same code again. Continue once more, or fail the run.",
                steps: [runStep]
            )
            return false
        }
        return try route(&loaded, from: step, outcome: result.outcome, output: result.output, steps: [runStep])
    }

    private func changedNothing(since stepId: String, runID: Int64, runStepID: Int64, heads: [String: String]) throws -> Bool {
        guard !heads.isEmpty else { return false }
        let previous = try database.runSteps(runId: runID)
            .last { $0.stepId == stepId && $0.status == .succeeded && $0.id != runStepID }
        return previous.map { decodeOutput($0.output).branchHeads == heads } ?? false
    }

    private func finish(_ loaded: inout LoadedRun, step: PipelineStep, cursor: RunCursor) async throws -> Bool {
        let runID = try loaded.id
        let runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .running)
        guard let runStepID = runStep.id else { throw RunEngineError.runNotFound }
        let driver = self.driver
        let run = loaded.run
        let size = await driver.diffInfo(run)
        let result = await race(stepId: step.id, timeoutMinutes: nil) { try await driver.finish(run) }
        guard !Task.isCancelled, try isStillRunning(runStepID) else { return false }
        switch result {
        case .failure(let error):
            return try handleFailure(runID: runID, stepId: step.id, runStepID: runStepID, error: error)
        case .success(let finished):
            var done = try load(runID)
            guard var row = try database.runStep(id: runStepID) else { throw RunEngineError.runNotFound }
            let now = clock()
            row.output = encode(StepOutput(summary: finished.summary))
            if !finished.queuedToMerge {
                row.status = .succeeded
                row.outcome = StepOutcome.done
                row.endedAt = now
                done.run.endedAt = now
            }
            done.run.deliveryBranch = finished.deliveryBranch ?? done.run.deliveryBranch
            done.run.baseBranch = finished.baseBranch ?? done.run.baseBranch
            if finished.mergedIntoBase { done.run.mergedAt = now }
            done.run.status = finished.queuedToMerge ? .queuedToMerge : .succeeded
            done.run.linesChanged = size.lines
            done.run.filesChanged = size.paths.count
            done.run.currentStep = step.id
            done.run.lastError = nil
            done.state.cursor = nil
            done.state.feedback = nil
            try commit(done, steps: [row])
            loaded = done
            if finished.queuedToMerge { queuedToMerge?(done.run) }
            if finished.mergedIntoBase { merged?(done.run) }
            return false
        }
    }

    func route(_ loaded: inout LoadedRun, from step: PipelineStep, outcome: String, output: StepOutput, steps: [RunStep]) throws -> Bool {
        let runID = try loaded.id
        let pipeline = loaded.pipeline
        let sendsBack = !StepOutcome.isPassing(outcome)
        guard let target = sendsBack ? pipeline.first(.build) : pipeline.forward(from: step) else {
            let error = RunEngineError.unroutedOutcome(step: step.id, outcome: outcome)
            try hold(
                &loaded, .stepFailed, stepId: step.id, runStepId: steps.last?.id, outcome: outcome,
                title: "“\(step.displayTitle)” has no route for “\(outcome)”",
                body: error.localizedDescription, steps: steps
            )
            return false
        }
        let key = Self.loopKey(for: step, outcome: outcome)
        let used = loaded.state.loopCounts[key] ?? 0
        if sendsBack, step.kind == .check, used + 1 >= Pipeline.maxRounds + (loaded.state.extraLoops[key] ?? 0) {
            try hold(
                &loaded, .loopLimit, stepId: step.id, runStepId: steps.last?.id, outcome: outcome,
                title: "“\(step.displayTitle)” failed \(used + 1) rounds",
                body: "The checkers sent the work back to the builders \(used) time\(used == 1 ? "" : "s"), and the limit is \(Pipeline.maxRounds) rounds. Continue once more, or fail the run.",
                steps: steps
            )
            return false
        }
        if sendsBack { loaded.state.loopCounts[key] = used + 1 }
        loaded.state.feedback = sendsBack
            ? Feedback(fromStep: step.id, outcome: outcome, summary: output.verdict?.summary ?? output.summary ?? "", issues: output.verdict?.issues ?? [])
            : nil
        let iteration = target.kind == .merge ? 1 : try nextIteration(of: target.id, runID: runID)
        loaded.state.cursor = RunCursor(stepId: target.id, iteration: iteration)
        loaded.run.currentStep = target.id
        loaded.run.status = loaded.state.hold == nil ? .running : .waitingOnYou
        try commit(loaded, steps: steps)
        #if DEBUG
        traceRouted(loaded, from: step, to: target.id, outcome: outcome, loopCount: used + 1, maxLoops: sendsBack ? Pipeline.maxRounds : nil, iteration: iteration)
        #endif
        return true
    }

    static func loopKey(for step: PipelineStep, outcome: String) -> String {
        step.kind == .check ? Pipeline.roundsKey : RunEngineState.loopKey(from: step.id, outcome: outcome)
    }

    public static func isFailedFinish(_ hold: RunHold?) -> Bool {
        guard let hold else { return false }
        return DeliveryPipeline.isMerge(hold.stepId) && (hold.reason == .stepFailed || hold.reason == .timedOut)
    }

    public func resolveFailedFinish(_ run: Run, approved: Bool, note: String? = nil) throws {
        var loaded = try load(run)
        guard Self.isFailedFinish(loaded.state.hold) else { throw RunEngineError.notWaiting(.stepFailed) }
        if approved {
            try retryStep(run)
            return
        }
        let runID = try loaded.id
        guard let approval = try database.runSteps(runId: runID).last(where: { $0.outcome == StepOutcome.approved }),
              let step = loaded.pipeline.step(approval.stepId) else {
            throw RunEngineError.invalidState("There is no approval to send the work back from.")
        }
        let verdict = Verdict(outcome: StepOutcome.changesRequested, summary: note ?? "Changes requested")
        try release(&loaded, response: note ?? StepOutcome.changesRequested, decision: StepOutcome.changesRequested)
        driver.settleFinish(runId: runID)
        if try route(&loaded, from: step, outcome: StepOutcome.changesRequested, output: StepOutput(verdict: verdict, summary: verdict.summary), steps: []) {
            launch(runID)
        }
    }

    func handleFailure(runID: Int64, stepId: String, runStepID: Int64, error: any Error) throws -> Bool {
        var loaded = try load(runID)
        let message = error.localizedDescription
        var steps: [RunStep] = []
        if var row = try database.runStep(id: runStepID) {
            row.status = .failed
            row.output = encode(StepOutput(summary: message))
            row.endedAt = clock()
            steps = [row]
        }
        loaded.run.lastError = message
        #if DEBUG
        traceStepFailed(loaded, stepId: stepId, runStepId: runStepID, error: error)
        #endif
        if Self.isInfrastructure(error), let step = loaded.pipeline.step(stepId), Self.retriesInfrastructure(step) {
            let used = loaded.state.infraRetries[stepId] ?? 0
            if used < RunEngineState.infraRetryLimit, var cursor = loaded.state.cursor, cursor.stepId == stepId {
                loaded.state.infraRetries[stepId] = used + 1
                cursor.attempt += 1
                cursor.start = .retry(previousRunStepID: runStepID)
                loaded.state.cursor = cursor
                if var row = steps.first {
                    row.output = encode(StepOutput(summary: "\(message)\n\n\(Self.autoRetryNote(used + 1))"))
                    steps = [row]
                }
                #if DEBUG
                traceFailureAction(loaded, stepId: stepId, action: "auto_retry")
                #endif
                try commit(loaded, steps: steps)
                return true
            }
        }
        let title = RunTimeline.title(ofStep: stepId, in: loaded.pipeline)
        if case .timedOut? = error as? RunEngineError {
            #if DEBUG
            traceFailureAction(loaded, stepId: stepId, action: "ask_after_timeout")
            #endif
            try hold(&loaded, .timedOut, stepId: stepId, runStepId: runStepID, title: "“\(title)” timed out", body: "\(message) Retry the step, or fail the run.", steps: steps, error: error)
            return false
        }
        #if DEBUG
        traceFailureAction(loaded, stepId: stepId, action: "ask")
        #endif
        let retried = (loaded.state.infraRetries[stepId] ?? 0) >= RunEngineState.infraRetryLimit && Self.isInfrastructure(error)
        let body = "\(message)\(retried ? " Saturn already retried this step \(RunEngineState.infraRetryLimit) times." : "") Retry the step, or fail the run."
        try hold(&loaded, .stepFailed, stepId: stepId, runStepId: runStepID, title: "“\(title)” failed", body: body, steps: steps, error: error)
        return false
    }

    static func isInfrastructure(_ error: any Error) -> Bool {
        if let driverError = error as? RunDriverError { return driverError.isInfrastructure }
        return error is WorktreeError
    }

    static func retriesInfrastructure(_ step: PipelineStep) -> Bool {
        [.plan, .check, .checks].contains(step.kind)
    }

    static func autoRetryNote(_ attempt: Int) -> String {
        "Saturn is retrying this step automatically (\(attempt) of \(RunEngineState.infraRetryLimit))."
    }

    func hold(
        _ loaded: inout LoadedRun, _ reason: HoldReason, stepId: String, runStepId: Int64? = nil, outcome: String? = nil,
        title: String, body: String, steps: [RunStep] = [], error: (any Error)? = nil, planLimit: PlanLimitGuard? = nil
    ) throws {
        let handler = handler(for: reason, stepId: stepId, run: loaded)
        let body = handler == .user && pilotTriedTwice(reason, stepId: stepId, run: loaded)
            ? body + "\n\nThe task’s Pilot already tried to fix this step twice."
            : body
        let hold = RunHold(
            reason: reason, stepId: stepId, runStepId: runStepId, outcome: outcome, message: title, body: body, handledBy: handler, planLimit: planLimit
        )
        loaded.state.hold = hold
        if handler == .pilot { loaded.state.pilotAttempts[stepId, default: 0] += 1 }
        loaded.run.status = .waitingOnYou
        let item = handler == .user ? ChatRequest(projectId: loaded.run.projectId, runId: loaded.run.id, kind: reason.requestKind, title: title, body: body, createdAt: clock()) : nil
        try commit(loaded, steps: steps, request: item)
        loaded.state = try database.engineState(runId: try loaded.id)
        #if DEBUG
        traceHold(loaded, title: title, body: body)
        #endif
        if handler == .pilot {
            pilotShouldHandle?(loaded.run, hold, pilotBrief(loaded, hold: hold, error: error))
        }
    }

    func handler(for reason: HoldReason, stepId: String, run loaded: LoadedRun) -> HoldHandler {
        let autoMerge = autoMerges(loaded.run)
        if autoMerge, reason == .loopLimit, loaded.pipeline.step(stepId)?.kind == .check { return .user }
        guard reason.pilotCanFix || (autoMerge && reason == .gates), hasPilot(loaded.run), (loaded.state.pilotAttempts[stepId] ?? 0) < RunEngineState.pilotAttemptLimit else { return .user }
        return .pilot
    }

    private func pilotTriedTwice(_ reason: HoldReason, stepId: String, run loaded: LoadedRun) -> Bool {
        reason.pilotCanFix && (loaded.state.pilotAttempts[stepId] ?? 0) >= RunEngineState.pilotAttemptLimit
    }

    func hasPilot(_ run: Run) -> Bool {
        pilotShouldHandle != nil && (try? database.chatOwner(taskId: run.taskId)) != nil
    }

    private func gateReport(of hold: RunHold) -> GateReport? {
        guard let id = hold.runStepId, let step = try? database.runStep(id: id) else { return nil }
        return decodeOutput(step.output).gates
    }

    func pilotBrief(_ loaded: LoadedRun, hold: RunHold, error: (any Error)?) -> String {
        let run = loaded.run
        let runID = run.id ?? 0
        let step = RunTimeline.title(ofStep: hold.stepId, in: loaded.pipeline)
        var parts = [
            "Saturn note (not written by the user): run \(runID) “\(run.title)” stopped at “\(step)” because \(Self.cause(of: hold.reason)). Saturn sent it to you instead of the user.",
            "## What happened\n\(hold.message)\n\(hold.body ?? "")",
        ]
        if hold.reason == .gates, let gates = gateReport(of: hold) {
            parts.append("## Gate findings\n\(gates.details)")
        }
        switch error as? RunDriverError {
        case .mergeConflict(let branch, let files)?:
            parts.append("## Merge conflict\nBranch: \(branch)\nBase: \(run.baseBranch ?? "the base branch")\nConflicting files:\n" + files.map { "- \($0)" }.joined(separator: "\n"))
        case .unsafeMerge(let reason)?:
            parts.append("## Unsafe merge\nBranch: \(run.deliveryBranch ?? "the delivery branch")\nBase: \(run.baseBranch ?? "the base branch")\n\(reason)")
        default:
            break
        }
        if let verdict = latestVerdict(runID: runID) {
            var lines = ["## Latest verdict (\(verdict.outcome))", verdict.summary]
            lines += verdict.issues.map { issue in
                let place = [issue.agent, issue.file].compactMap(\.self)
                return "- \(issue.description)" + (place.isEmpty ? "" : " (\(place.joined(separator: ", ")))")
            }
            parts.append(lines.filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        let actions = hold.reason.pilotActions.map { "`\($0.rawValue)`" }.joined(separator: " or ")
        parts.append("""
            ## What to do
            - Fix the problem: tell the builders what to change with `\(HandoffTool.messageAgent.qualifiedName)`, start new agents with `\(HandoffTool.spawnAgent.qualifiedName)`, or change the code yourself after `\(HandoffTool.openWorktree.qualifiedName)`.
            - Then call `\(HandoffTool.resolveRunHold.qualifiedName)` with run_id \(runID) and action \(actions).
            - If your first fix doesn’t hold, try a different one. Only when you can’t fix it, call `\(HandoffTool.askHuman.qualifiedName)` with what you tried and exactly what you need; Saturn then shows the user this decision with your question.
            """)
        return parts.joined(separator: "\n\n")
    }

    private func latestVerdict(runID: Int64) -> Verdict? {
        ((try? database.runSteps(runId: runID)) ?? []).reversed().lazy.compactMap { self.decodeOutput($0.output).verdict }.first
    }

    static func cause(of reason: HoldReason) -> String {
        switch reason {
        case .stepFailed: "the step failed"
        case .timedOut: "the step timed out"
        case .loopLimit: "it reached its loop limit"
        case .planLimit: "a plan limit is nearly used up"
        case .approval, .gates: "it needs a decision"
        }
    }

    private func beginStep(_ loaded: inout LoadedRun, stepId: String, cursor: RunCursor, status: RunStepStatus, input: String? = nil) throws -> RunStep {
        let row = try database.insert(RunStep(
            runId: try loaded.id, stepId: stepId, iteration: cursor.iteration, status: status, input: input, startedAt: clock()
        ))
        loaded.run.currentStep = stepId
        try commit(loaded)
        #if DEBUG
        traceStepStarted(loaded, row: row, cursor: cursor)
        #endif
        return row
    }

    private func isStillRunning(_ runStepID: Int64) throws -> Bool {
        try database.runStep(id: runStepID)?.status == .running
    }

    private func taskAndProject(of run: Run) throws -> (Chat, Project) {
        guard let task = try database.task(id: run.taskId), let project = try database.project(id: run.projectId) else {
            throw RunEngineError.invalidState("The run’s task or project was deleted.")
        }
        return (task, project)
    }

    private func makeInputs(_ loaded: LoadedRun, step: PipelineStep, task: Chat) throws -> StepInputs {
        let previous = try database.runSteps(runId: try loaded.id)
            .filter { $0.status == .succeeded }
            .map { PreviousOutput(stepId: $0.stepId, iteration: $0.iteration, outcome: $0.outcome, output: decodeOutput($0.output)) }
        return StepInputs(
            taskTitle: loaded.run.title.isEmpty ? task.title : loaded.run.title, taskBody: loaded.run.brief ?? task.body,
            labels: task.labels, instructions: step.instructions,
            plan: previous.last { $0.output.plan != nil }?.output.plan,
            latestVerdict: previous.last { $0.output.verdict != nil }?.output.verdict,
            feedback: loaded.state.feedback, previousOutputs: previous
        )
    }

    func changesWaitingOnYou(projectID: Int64, excluding runID: Int64) -> Int {
        runs.values.filter { run in
            guard run.projectId == projectID, run.id != runID, let hold = holds[run.id ?? -1] else { return false }
            return hold.reason == .approval && !hold.isPilotFixing
        }.count
    }

    private func waitForReviewCapacity(runID: Int64, project: Project) async throws {
        guard let projectID = project.id else { return }
        while let cap = (try? database.project(id: projectID))??.settings.reviewCapacity, cap > 0,
              changesWaitingOnYou(projectID: projectID, excluding: runID) >= cap {
            driver.releaseHeldTurns(runId: runID)
            waitingForCapacity.insert(runID)
            defer { waitingForCapacity.remove(runID) }
            try await Task.sleep(for: capacityPollInterval)
            try Task.checkCancellation()
        }
    }

    func race<Value: Sendable>(stepId: String, timeoutMinutes: Int?, _ operation: @escaping @MainActor () async throws -> Value) async -> Result<Value, any Error> {
        let race = StepRace<Value>()
        let limit = timeoutMinutes.flatMap { $0 > 0 ? minute * $0 : nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                race.continuation = continuation
                race.work = Task { @MainActor in
                    do {
                        race.settle(.success(try await operation()))
                    } catch {
                        race.settle(.failure(error))
                    }
                }
                if let limit, let minutes = timeoutMinutes {
                    race.timer = Task { @MainActor in
                        try? await Task.sleep(for: limit)
                        guard !Task.isCancelled else { return }
                        race.work?.cancel()
                        race.settle(.failure(RunEngineError.timedOut(step: stepId, minutes: minutes)))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                race.work?.cancel()
                race.settle(.failure(CancellationError()))
            }
        }
    }
}

@MainActor
final class StepRace<Value: Sendable> {
    var continuation: CheckedContinuation<Result<Value, any Error>, Never>?
    var work: Task<Void, Never>?
    var timer: Task<Void, Never>?

    func settle(_ result: Result<Value, any Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timer?.cancel()
        continuation.resume(returning: result)
    }
}
