import Foundation

extension RunEngine {
    func drive(_ runID: Int64) async {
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
        guard loaded.run.status == .running, loaded.state.hold == nil, let cursor = loaded.state.cursor else { return false }
        if cursor.stepId == WorkflowDefinition.endStepID {
            return try await finish(&loaded, cursor: cursor)
        }
        guard let step = loaded.workflow.step(cursor.stepId) else { throw RunEngineError.unknownStep(cursor.stepId) }
        switch step.type {
        case .agent, .spawn, .check, .gates:
            return try await executeWork(&loaded, step: step, cursor: cursor)
        case .condition:
            return try await executeCondition(&loaded, step: step, cursor: cursor)
        case .approval:
            let runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .waitingOnYou)
            var body = step.message ?? (step.instructions.isEmpty ? "Approve “\(loaded.run.title)” or send it back with changes." : step.instructions)
            if !loaded.state.reviewNotes.isEmpty {
                body += "\n\nReviewer comments that weren’t addressed:\n" + loaded.state.reviewNotes.map { "• \($0)" }.joined(separator: "\n")
            }
            try hold(&loaded, .approval, stepId: step.id, runStepId: runStep.id, title: step.displayTitle, body: body)
            return false
        case .notify:
            return try executeNotify(&loaded, step: step, cursor: cursor)
        }
    }

    private func executeWork(_ loaded: inout LoadedRun, step: WorkflowStep, cursor: RunCursor) async throws -> Bool {
        let runID = try loaded.id
        let (task, project) = try taskAndProject(of: loaded.run)
        if buildsCode(step, project: project) {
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
        if step.type == .spawn {
            guard let plan = inputs.plan else {
                return try handleFailure(runID: runID, stepId: step.id, onFailure: step.onFailure, runStepID: runStepID, error: RunEngineError.noApprovedPlan)
            }
            let spawn = SpawnContext(step: context, plan: plan, maxAgents: step.maxAgents)
            result = await race(stepId: step.id, timeoutMinutes: step.timeoutMinutes) { try await driver.runSpawnStep(spawn) }
        } else if step.type == .check {
            result = await race(stepId: step.id, timeoutMinutes: step.timeoutMinutes) { try await driver.runCheckStep(context) }
        } else if step.type == .gates {
            result = await race(stepId: step.id, timeoutMinutes: step.timeoutMinutes) { try await driver.runGateStep(context) }
        } else {
            result = await race(stepId: step.id, timeoutMinutes: step.timeoutMinutes) { try await driver.runAgentStep(context) }
        }
        guard !Task.isCancelled, try isStillRunning(runStepID) else { return false }
        switch result {
        case .failure(let error):
            return try handleFailure(runID: runID, stepId: step.id, onFailure: step.onFailure, runStepID: runStepID, error: error)
        case .success(let value):
            return try completeWork(runID: runID, step: step, runStepID: runStepID, result: value)
        }
    }

    private func completeWork(runID: Int64, step: WorkflowStep, runStepID: Int64, result: StepResult) throws -> Bool {
        var loaded = try load(runID)
        guard var runStep = try database.runStep(id: runStepID) else { throw RunEngineError.runNotFound }
        runStep.costUSD = result.costUSD
        runStep.outcome = result.outcome
        runStep.output = encode(result.output)
        loaded.run.costUSD += result.costUSD
        if step.type == .agent, let plan = result.output.plan, case .hold(let excess) = planCheck(plan, run: loaded.run) {
            runStep.status = .waitingOnYou
            try hold(
                &loaded, .planApproval, stepId: step.id, runStepId: runStepID, outcome: result.outcome,
                title: "Approve the plan for “\(loaded.run.title)”",
                body: [excess, Self.describe(plan)].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n\n"), steps: [runStep]
            )
            return false
        }
        if step.type == .gates, let gates = result.output.gates, !gates.passed {
            runStep.status = .waitingOnYou
            try hold(
                &loaded, .gates, stepId: step.id, runStepId: runStepID, outcome: result.outcome,
                title: "“\(loaded.run.title)” needs your decision on \(gates.blocking.count) gate finding\(gates.blocking.count == 1 ? "" : "s")",
                body: gates.details + "\n\nContinue to accept them, or send the work back with these findings.", steps: [runStep]
            )
            return false
        }
        runStep.status = .succeeded
        runStep.endedAt = clock()
        loaded.run.lastError = nil
        if try changedNothing(since: step.id, runID: runID, runStepID: runStepID, heads: result.output.branchHeads) {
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

    private func executeCondition(_ loaded: inout LoadedRun, step: WorkflowStep, cursor: RunCursor) async throws -> Bool {
        let runID = try loaded.id
        let (task, _) = try taskAndProject(of: loaded.run)
        let runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .running, input: encode(step.condition))
        guard let runStepID = runStep.id else { throw RunEngineError.runNotFound }
        var diff: DiffInfo?
        if step.condition?.needsDiff == true {
            diff = await driver.diffInfo(loaded.run)
            guard !Task.isCancelled, try isStillRunning(runStepID) else { return false }
        }
        let outcomes = try database.runSteps(runId: runID)
            .filter { $0.status == .succeeded }
            .reduce(into: [String: String]()) { result, row in
                if let outcome = row.outcome { result[row.stepId] = outcome }
            }
        let matched = step.condition?.evaluate(ConditionFacts(labels: task.labels, diff: diff, outcomes: outcomes)) ?? false
        #if DEBUG
        traceCondition(loaded, step: step, runStepId: runStepID, facts: ConditionFacts(labels: task.labels, diff: diff, outcomes: outcomes), matched: matched)
        #endif
        let outcome = matched ? StepOutcome.yes : StepOutcome.no
        let output = StepOutput(summary: diff.map { "\($0.paths.count) files, \($0.lines) lines changed" })
        var loadedAfter = try load(runID)
        guard var finished = try database.runStep(id: runStepID) else { throw RunEngineError.runNotFound }
        finished.status = .succeeded
        finished.outcome = outcome
        finished.output = encode(output)
        finished.endedAt = clock()
        let advanced = try route(&loadedAfter, from: step, outcome: outcome, output: output, steps: [finished])
        loaded = loadedAfter
        return advanced
    }

    private func executeNotify(_ loaded: inout LoadedRun, step: WorkflowStep, cursor: RunCursor) throws -> Bool {
        var runStep = try beginStep(&loaded, stepId: step.id, cursor: cursor, status: .running)
        let message = step.message ?? step.displayTitle
        try database.createChatRequest(ChatRequest(
            projectId: loaded.run.projectId, runId: loaded.run.id, kind: .notice,
            title: step.displayTitle, body: message, createdAt: clock()
        ))
        #if DEBUG
        traceChatRequest(loaded, stepId: step.id, kind: .notice, title: step.displayTitle, body: message)
        #endif
        let output = StepOutput(summary: message)
        runStep.status = .succeeded
        runStep.outcome = StepOutcome.done
        runStep.output = encode(output)
        runStep.endedAt = clock()
        return try route(&loaded, from: step, outcome: StepOutcome.done, output: output, steps: [runStep])
    }

    private func finish(_ loaded: inout LoadedRun, cursor: RunCursor) async throws -> Bool {
        let runID = try loaded.id
        let runStep = try beginStep(&loaded, stepId: WorkflowDefinition.endStepID, cursor: cursor, status: .running, input: encode(loaded.workflow.end))
        guard let runStepID = runStep.id else { throw RunEngineError.runNotFound }
        let driver = self.driver
        let run = loaded.run
        let end = loaded.workflow.end
        let size = await driver.diffInfo(run)
        let result = await race(stepId: WorkflowDefinition.endStepID, timeoutMinutes: nil) { try await driver.finish(run, end: end) }
        guard !Task.isCancelled, try isStillRunning(runStepID) else { return false }
        switch result {
        case .failure(let error):
            return try handleFailure(runID: runID, stepId: WorkflowDefinition.endStepID, onFailure: .ask, runStepID: runStepID, error: error)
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
            done.run.currentStep = WorkflowDefinition.endStepID
            done.run.lastError = nil
            done.state.cursor = nil
            done.state.feedback = nil
            try commit(done, steps: [row])
            loaded = done
            if finished.queuedToMerge { queuedToMerge?(done.run) }
            return false
        }
    }

    func route(_ loaded: inout LoadedRun, from step: WorkflowStep, outcome: String, output: StepOutput, steps: [RunStep]) throws -> Bool {
        let runID = try loaded.id
        guard let target = Self.target(of: step, outcome: outcome, in: loaded.workflow) else {
            let error = RunEngineError.unroutedOutcome(step: step.id, outcome: outcome)
            try hold(
                &loaded, .stepFailed, stepId: step.id, runStepId: steps.last?.id, outcome: outcome,
                title: "“\(step.displayTitle)” has no route for “\(outcome)”",
                body: error.localizedDescription, steps: steps
            )
            return false
        }
        let key = RunEngineState.loopKey(from: step.id, outcome: outcome)
        let used = loaded.state.loopCounts[key] ?? 0
        if step.type == .agent, outcome == StepOutcome.changesRequested, Self.isLoopBack(from: step.id, to: target.stepId, in: loaded.workflow),
           used >= reviewerFixRounds(projectID: loaded.run.projectId), let forward = Self.forwardTarget(of: step, in: loaded.workflow) {
            let verdict = output.verdict
            loaded.state.reviewNotes += (verdict?.issues.map { issue in
                issue.description + ([issue.agent, issue.file].compactMap(\.self).isEmpty ? "" : " (\([issue.agent, issue.file].compactMap(\.self).joined(separator: ", ")))")
            } ?? []).ifEmpty([verdict?.summary ?? output.summary ?? "The reviewer asked for changes."])
            loaded.state.feedback = nil
            loaded.state.cursor = RunCursor(stepId: forward, iteration: forward == WorkflowDefinition.endStepID ? 1 : try nextIteration(of: forward, runID: runID))
            loaded.run.currentStep = forward
            loaded.run.status = .running
            try commit(loaded, steps: steps)
            return true
        }
        if let maxLoops = target.route?.maxLoops, used >= maxLoops + (loaded.state.extraLoops[key] ?? 0) {
            let destination = loaded.workflow.step(target.stepId)?.displayTitle ?? target.stepId
            try hold(
                &loaded, .loopLimit, stepId: step.id, runStepId: steps.last?.id, outcome: outcome,
                title: "“\(step.displayTitle)” sent work back to “\(destination)” \(used) times",
                body: "The loop limit is \(maxLoops). Continue once more, or fail the run.", steps: steps
            )
            return false
        }
        loaded.state.loopCounts[key] = used + 1
        loaded.state.feedback = Self.isLoopBack(from: step.id, to: target.stepId, in: loaded.workflow)
            ? Feedback(fromStep: step.id, outcome: outcome, summary: output.verdict?.summary ?? output.summary ?? "", issues: output.verdict?.issues ?? [])
            : nil
        let iteration = target.stepId == WorkflowDefinition.endStepID ? 1 : try nextIteration(of: target.stepId, runID: runID)
        loaded.state.cursor = RunCursor(stepId: target.stepId, iteration: iteration)
        loaded.run.currentStep = target.stepId
        loaded.run.status = .running
        try commit(loaded, steps: steps)
        #if DEBUG
        traceRouted(loaded, from: step, to: target.stepId, outcome: outcome, loopCount: used + 1, maxLoops: target.route?.maxLoops, iteration: iteration)
        #endif
        return true
    }

    public static func isFailedFinish(_ hold: RunHold?) -> Bool {
        guard let hold else { return false }
        return hold.stepId == WorkflowDefinition.endStepID && (hold.reason == .stepFailed || hold.reason == .timedOut)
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
              let step = loaded.workflow.step(approval.stepId) else {
            throw RunEngineError.invalidState("There is no approval to send the work back from.")
        }
        let verdict = Verdict(outcome: StepOutcome.changesRequested, summary: note ?? "Changes requested")
        try release(&loaded, response: note ?? StepOutcome.changesRequested, decision: StepOutcome.changesRequested)
        driver.settleFinish(runId: runID)
        if try route(&loaded, from: step, outcome: StepOutcome.changesRequested, output: StepOutput(verdict: verdict, summary: verdict.summary), steps: []) {
            launch(runID)
        }
    }

    func handleFailure(runID: Int64, stepId: String, onFailure: FailureAction, runStepID: Int64, error: any Error) throws -> Bool {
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
        traceStepFailed(loaded, stepId: stepId, runStepId: runStepID, error: error, onFailure: onFailure)
        #endif
        let title = loaded.workflow.step(stepId)?.displayTitle ?? stepId
        if case .timedOut? = error as? RunEngineError {
            #if DEBUG
            traceFailureAction(loaded, stepId: stepId, action: "ask_after_timeout")
            #endif
            try hold(&loaded, .timedOut, stepId: stepId, runStepId: runStepID, title: "“\(title)” timed out", body: "\(message) Retry the step, or fail the run.", steps: steps, error: error)
            return false
        }
        switch onFailure {
        case .retry where (loaded.state.cursor?.attempt ?? 1) < 2:
            #if DEBUG
            traceFailureAction(loaded, stepId: stepId, action: "retry")
            #endif
            loaded.state.cursor?.attempt += 1
            loaded.state.cursor?.start = .retry(previousRunStepID: runStepID)
            try commit(loaded, steps: steps)
            return true
        case .fail:
            #if DEBUG
            traceFailureAction(loaded, stepId: stepId, action: "fail")
            #endif
            try fail(&loaded, message: message, steps: steps)
            return false
        case .retry, .ask:
            #if DEBUG
            traceFailureAction(loaded, stepId: stepId, action: "ask")
            #endif
            try hold(&loaded, .stepFailed, stepId: stepId, runStepId: runStepID, title: "“\(title)” failed", body: "\(message) Retry the step, or fail the run.", steps: steps, error: error)
            return false
        }
    }

    func hold(
        _ loaded: inout LoadedRun, _ reason: HoldReason, stepId: String, runStepId: Int64? = nil, outcome: String? = nil,
        title: String, body: String, steps: [RunStep] = [], error: (any Error)? = nil
    ) throws {
        let handler = handler(for: reason, stepId: stepId, run: loaded)
        let body = handler == .user && pilotTriedTwice(reason, stepId: stepId, run: loaded)
            ? body + "\n\nThe task’s Pilot already tried to fix this step twice."
            : body
        let hold = RunHold(reason: reason, stepId: stepId, runStepId: runStepId, outcome: outcome, message: title, body: body, handledBy: handler)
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
        guard reason.pilotCanFix, hasPilot(loaded.run), (loaded.state.pilotAttempts[stepId] ?? 0) < RunEngineState.pilotAttemptLimit else { return .user }
        return .pilot
    }

    private func pilotTriedTwice(_ reason: HoldReason, stepId: String, run loaded: LoadedRun) -> Bool {
        reason.pilotCanFix && (loaded.state.pilotAttempts[stepId] ?? 0) >= RunEngineState.pilotAttemptLimit
    }

    func hasPilot(_ run: Run) -> Bool {
        pilotShouldHandle != nil && (try? database.chatOwner(taskId: run.taskId)) != nil
    }

    func pilotBrief(_ loaded: LoadedRun, hold: RunHold, error: (any Error)?) -> String {
        let run = loaded.run
        let runID = run.id ?? 0
        let step = RunTimeline.title(ofStep: hold.stepId, in: loaded.workflow)
        var parts = [
            "Saturn note (not written by the user): run \(runID) “\(run.title)” stopped at “\(step)” because \(Self.cause(of: hold.reason)). Saturn sent it to you instead of the user.",
            "## What happened\n\(hold.message)\n\(hold.body ?? "")",
        ]
        switch error as? WorkflowDriverError {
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
            - If you can’t fix it, call `\(HandoffTool.askHuman.qualifiedName)` with what you need; Saturn then shows the user this decision with your question.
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
        case .planApproval, .approval, .gates: "it needs a decision"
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

    private func makeInputs(_ loaded: LoadedRun, step: WorkflowStep, task: Chat) throws -> StepInputs {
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

    static func target(of step: WorkflowStep, outcome: String, in workflow: WorkflowDefinition) -> (stepId: String, route: WorkflowRoute?)? {
        if let route = step.routes[outcome] { return (route.to, route) }
        if let next = step.next { return (next, nil) }
        guard step.routes.isEmpty else { return nil }
        guard let index = workflow.steps.firstIndex(where: { $0.id == step.id }), index + 1 < workflow.steps.count else {
            return (WorkflowDefinition.endStepID, nil)
        }
        return (workflow.steps[index + 1].id, nil)
    }

    static func forwardTarget(of step: WorkflowStep, in workflow: WorkflowDefinition) -> String? {
        for outcome in [StepOutcome.approved, StepOutcome.passed, StepOutcome.done] {
            if let route = step.routes[outcome], !isLoopBack(from: step.id, to: route.to, in: workflow) { return route.to }
        }
        if let next = step.next, !isLoopBack(from: step.id, to: next, in: workflow) { return next }
        guard let index = workflow.steps.firstIndex(where: { $0.id == step.id }) else { return nil }
        return index + 1 < workflow.steps.count ? workflow.steps[index + 1].id : WorkflowDefinition.endStepID
    }

    static func authorStep(before step: WorkflowStep, in workflow: WorkflowDefinition) -> String? {
        guard let index = workflow.steps.firstIndex(where: { $0.id == step.id }) else { return nil }
        return workflow.steps[..<index].last { $0.type == .spawn || $0.type == .agent }?.id
    }

    func planCheck(_ plan: Plan, run: Run) -> PlanCheck {
        SpecApproval.check(
            plan, workers: run.id.flatMap { approvedWorkers($0) }, approvesPlans: approvesPlans(projectID: run.projectId),
            approvesModels: PlanModels.needsApproval(plan, chat: try? database.task(id: run.taskId))
        )
    }

    func approvesPlans(projectID: Int64) -> Bool {
        guard let project = try? database.project(id: projectID) else { return true }
        return ProjectPreferences.load(repository: project.filesRoot).approvePlans
    }

    func reviewerFixRounds(projectID: Int64) -> Int {
        guard let project = try? database.project(id: projectID) else { return ReviewPolicy.Reviewer().fixRounds }
        return ProjectConfigLoader.load(repository: project.filesRoot).review.reviewer.fixRounds
    }

    func buildsCode(_ step: WorkflowStep, project: Project) -> Bool {
        if step.type == .spawn { return true }
        guard step.type == .agent else { return false }
        if step.profile != nil { return ProjectConfigLoader.load(repository: project.filesRoot).resolve(step)?.kind == .builder }
        return step.agent == .builder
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
            waitingForCapacity.insert(runID)
            defer { waitingForCapacity.remove(runID) }
            try await Task.sleep(for: capacityPollInterval)
            try Task.checkCancellation()
        }
    }

    static func isLoopBack(from source: String, to target: String, in workflow: WorkflowDefinition) -> Bool {
        guard let from = workflow.steps.firstIndex(where: { $0.id == source }),
              let to = workflow.steps.firstIndex(where: { $0.id == target }) else { return false }
        return to <= from
    }

    static func describe(_ plan: Plan) -> String {
        let tasks = ([plan.summary] + plan.tasks.map { "• \($0.title) (\($0.label))" + modelNote($0.model, $0.modelReason) }
            + plan.checkers.map { "• Checker step \($0.step)" + modelNote($0.model, $0.modelReason) }).joined(separator: "\n")
        guard let spec = plan.spec else { return tasks }
        return tasks + "\n\n" + spec.markdown
    }

    private static func modelNote(_ model: String?, _ reason: String?) -> String {
        guard let model else { return "" }
        return " · \(ModelCatalog.title(for: model))" + (reason.map { ": \($0)" } ?? "")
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
