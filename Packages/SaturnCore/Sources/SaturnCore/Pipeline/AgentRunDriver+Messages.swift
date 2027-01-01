import Foundation
import GRDB

extension AgentRunDriver {
    func stepMessage(
        context: StepContext,
        expected: ExpectedHandoff,
        config: ProjectConfig,
        freshRework: Bool = false,
        branch: String? = nil,
        baseBranch: String? = nil,
        earlierSummary: String = ""
    ) -> String {
        var parts = ["# \(context.step.displayTitle)"]
        if !context.step.instructions.isEmpty { parts.append(context.step.instructions) }
        parts.append("## Request\n\(context.inputs.taskTitle)" + (context.inputs.taskBody.isEmpty ? "" : "\n\n\(context.inputs.taskBody)"))
        if !context.inputs.labels.isEmpty { parts.append("Labels: \(context.inputs.labels.joined(separator: ", "))") }

        switch expected {
        case .plan:
            if let feedback = context.inputs.feedback {
                parts.append("## The user asked for a new plan\n\(feedback.summary)")
            }
            if let guide = specGuide(for: context.run) { parts.append(guide) }
            parts.append(Self.planGuide)
            parts.append("Read the codebase, then call `\(HandoffTool.submitPlan.qualifiedName)` with tasks that don’t touch the same files. Each task gets its own builder; give it the installed skills it should load, if any. Then end your turn.")
            if let models = crewModelGuide(for: context) { parts.append(models) }
        case .verdict:
            if let plan = context.inputs.plan {
                parts.append("## Plan\n\(plan.summary)\n" + plan.tasks.enumerated().map { "\($0.offset + 1). \($0.element.title) (\($0.element.label))" }.joined(separator: "\n"))
            }
            if let spec = effectiveSpec(context.inputs.plan, run: context.run) { parts.append("## Spec to check against\n" + spec.markdown) }
            if let guide = criteriaGuide(for: context.run) { parts.append(guide) }
            let builds = context.inputs.previousOutputs.last { !$0.output.taskResults.isEmpty }
            if let builds {
                parts.append("## What the builders report\n" + builds.output.taskResults.map { "- \($0.agentName ?? "Agent"): \($0.summary)" }.joined(separator: "\n"))
            }
            parts.append(branchGuide(for: context))
            if let lastCheck = previousCheck(in: context) {
                parts.append(lastCheck)
            }
            if let testing = effectiveTesting(for: context.run, config: config), context.kind == .checker {
                parts.append(context.step.tests ? testing.qaGuide : testing.promptBlock)
            }
            if context.step.tests {
                parts.append(Self.testingRulesSection(TestingRules.qa))
                if let recorded = recordedChecks(in: context) { parts.append(recorded) }
                parts.append(Self.compactToolsGuide)
                parts.append("When you’re done, call `\(HandoffTool.submitVerdict.qualifiedName)` with outcome `passed` or `failed`, a summary, and concrete issues naming the agent and file. Pin anything a human must read with `\(HandoffTool.createPin.qualifiedName)`. Then end your turn.")
            } else {
                parts.append(Self.compactToolsGuide)
                parts.append(Self.reviewerGuide)
            }
        case .result:
            if freshRework {
                parts.append(freshReworkLead(branch: branch, baseBranch: baseBranch, earlierSummary: earlierSummary))
            }
            if let feedback = context.inputs.feedback {
                parts.append("## Feedback to address\n\(feedback.summary)\n" + feedback.issues.map { "- \($0.description)" }.joined(separator: "\n"))
            } else if context.kind == .builder, let guide = testFirstGuide(for: context.project) {
                parts.append(guide)
            }
            if let testing = effectiveTesting(for: context.run, config: config), context.kind == .builder { parts.append(testing.promptBlock) }
            if context.kind == .builder { parts.append(Self.testingRulesSection(TestingRules.builder)) }
            parts.append(Self.compactToolsGuide)
            parts.append("When you’re done and the affected tests pass, commit, then call `\(HandoffTool.submitResult.qualifiedName)` with what you changed and how you verified it. Then end your turn. \(Self.stopBackgroundTasksGuide)")
        }
        return parts.joined(separator: "\n\n")
    }

    func branchGuide(for context: StepContext) -> String {
        guard let runId = context.run.id,
              let sessions = try? runtime.runSessions(runId: runId, projectId: context.project.id ?? -1).filter({ !$0.agent.readOnly && $0.agent.branch != nil })
        else { return "" }
        let rows = sessions.map { "- \($0.agent.name): branch `\($0.agent.branch ?? "")`, worktree `\($0.agent.worktreePath ?? "")`" }
        guard !rows.isEmpty else { return "" }
        let base = sessions.first?.agent.baseBranch ?? "main"
        return "## Branches in this run\n" + rows.joined(separator: "\n") + "\n\nRead each with `git diff \(base)...<branch>` and `git log \(base)..<branch>` from the repository root, or open files in the worktrees."
    }

    func previousCheck(in context: StepContext) -> String? {
        let outputs = context.inputs.previousOutputs
        guard let index = outputs.lastIndex(where: { $0.stepId == context.step.id && $0.output.verdict != nil }),
              let verdict = outputs[index].output.verdict else { return nil }
        var parts = ["## Your last check (round \(outputs[index].iteration))", verdict.summary]
        if !verdict.issues.isEmpty {
            parts.append("Issues you raised:\n" + verdict.issues.map { issue in
                "- \(issue.description)" + ([issue.agent, issue.file].compactMap(\.self).isEmpty ? "" : " (\([issue.agent, issue.file].compactMap(\.self).joined(separator: ", ")))")
            }.joined(separator: "\n"))
        }
        let reviewedHeads = outputs[..<index].last { !$0.output.branchHeads.isEmpty }?.output.branchHeads ?? [:]
        if reviewedHeads.isEmpty {
            parts.append("This is a new session. Check whether those issues are fixed, and read only what changed since your last check.")
        } else {
            let rows = reviewedHeads.sorted { $0.key < $1.key }.map { "- `\($0.key)` was at `\($0.value)`" }
            parts.append("Last time you checked these commits:\n" + rows.joined(separator: "\n"))
            parts.append("This is a new session. See what changed with `git diff <commit>..<branch>` for each branch, check whether those issues are fixed, and don't re-read files that didn't change.")
        }
        return parts.joined(separator: "\n\n")
    }

    static func testingRulesSection(_ rules: String) -> String {
        "## Testing rules\n\(rules)"
    }

    func recordedChecks(in context: StepContext) -> String? {
        guard let output = context.inputs.previousOutputs.last(where: { !$0.output.checks.isEmpty })?.output else { return nil }
        let rows = output.checks.flatMap { report in
            let owner = report.agentName ?? report.branch ?? "Run"
            let commit = report.branch.flatMap { output.branchHeads[$0] }.map { " at commit `\($0)`" } ?? ""
            return report.results.map { "- \(owner): \($0.name) \($0.passed ? "passed" : "failed")\(commit)" }
        }
        guard !rows.isEmpty else { return nil }
        return "## Check results Saturn recorded\n" + rows.joined(separator: "\n")
    }

    static let reviewerGuide = """
        ## How to review
        You comment; you don’t approve or block. The project’s checks and gates already ran, so don’t repeat them: look for real defects against the plan and its acceptance criteria, security and data problems, code that will be hard to change, and the tests, by these rules:
        \(TestingRules.reviewer)
        Pin each finding worth a person’s time with `\(HandoffTool.createPin.qualifiedName)`, with your confidence that it’s a real problem (0 to 1) and a category. Skip style and nits; findings below the project’s confidence bar are hidden. No pins is a good result when the work is right.
        Then call `\(HandoffTool.submitVerdict.qualifiedName)`: `approved`, or `changes_requested` only for real defects, with concrete issues naming the agent and file. The builders fix them and every checker runs again, up to \(Pipeline.maxRounds) rounds; after that the run waits for the user. Then end your turn.
        """

    func crewModelGuide(for context: StepContext) -> String? {
        if let runId = context.run.id, SpecApproval.workers(runId: runId, paths: runtime.paths) != nil {
            return "## Crew models\n\(Self.specModelsGuide)"
        }
        guard context.task.kind == .task else { return nil }
        let provider = PlanModels.provider(of: context.task)
        let steps = PlanModels.checkerSteps(in: runtime.database.pipeline(for: context.run))
        let checkers = steps.isEmpty ? "" : " Also list each checker step in `checkers` with its model and reason: \(steps.joined(separator: ", "))."
        return """
        ## Crew models
        This task has no approved spec and runs on \(provider.title): give every task a `model` (\(ModelCatalog.crewModelList(for: provider))) and a one-line `model_reason`.\(checkers) \(PlanModels.rule)
        """
    }

    static let specModelsGuide = "Use the models approved in the spec: leave `model` out of your tasks and checkers, and Saturn fills in each builder's and checker step's approved model. A plan that names a model the spec didn't approve is rejected."

    static let planGuide = """
        ## How to plan
        Keep each task one reviewable unit: small enough that a person can read its diff in one sitting. Name the files each task owns.
        When the change spans more than 2 distinct areas or more than 15 files with non-overlapping ownership, split it into parallel builder tasks (typically 2–3 builders) so each builder stays focused and avoids context bloat. When the spec freezes the exact protocol/interface shapes (command names, arguments, JSON fields), split engine/backend and UI/client areas into separate parallel builders that test against that contract — don’t collapse them into one builder just because they share a protocol.
        Unless the request fits in one sentence, add a short spec: the interfaces it adds or changes, acceptance criteria someone can check, what is out of scope, and how to verify the whole change end to end. Keep it short; this is not a design document.
        """

    nonisolated static let compactToolsGuide = """
        ## Keep context lean
        Use the native `Read`, `Grep`, and `Glob` tools instead of shell `cat`, `rg`, `grep`, `sed`, or `find`, and batch independent reads or searches in parallel rather than running one small shell command per turn. When running verbose builds or tests (`xcodebuild`, `swift test`, `npm test`), use quiet or parallel flags; for slow suites, redirect output to a temp log file (`> /tmp/test.log 2>&1`) and `tail -n 60` it afterwards rather than piping a slow command straight into `tail` (which buffers output until exit). \(AgentRunDriver.waitInForegroundGuide) Generate and attach screenshots at the very end of the task (right before `submit_result`), and avoid calling `Read` on screenshot PNGs mid-build while substantial work remains — image tokens stay in context for every later turn.
        """

    func resumeMessage(expected: ExpectedHandoff) -> String {
        "Saturn restarted while you were working. Continue where you left off, then call `\(expected.tool.qualifiedName)` and end your turn."
    }

    func effectiveTesting(for run: Run, config: ProjectConfig) -> EffectiveExpectations? {
        if let runId = run.id, let stored = try? runtime.database.effectiveExpectations(runId: runId) { return stored }
        return config.testing.map { EffectiveExpectations.unadapted($0) }
    }

    func buildMessage(task: PlanTask, context: SpawnContext, testing: EffectiveExpectations?) -> String {
        var parts = ["# Your task: \(task.title)"]
        if !task.details.isEmpty { parts.append(task.details) }
        if !task.files.isEmpty { parts.append("You own: \(task.files.joined(separator: ", ")). Don’t change files other tasks own.") }
        parts.append("## Overall request\n\(context.step.inputs.taskTitle)" + (context.step.inputs.taskBody.isEmpty ? "" : "\n\n\(context.step.inputs.taskBody)"))
        parts.append("## Plan\n\(context.plan.summary)\n" + context.plan.tasks.enumerated().map { "\($0.offset + 1). \($0.element.title) (\($0.element.label))" }.joined(separator: "\n"))
        if let spec = effectiveSpec(context.plan, run: context.step.run) { parts.append("## Spec\n" + spec.markdown) }
        if !context.step.step.instructions.isEmpty { parts.append(context.step.step.instructions) }
        if let guide = testFirstGuide(for: context.step.project) { parts.append(guide) }
        if let testing { parts.append(testing.promptBlock) }
        parts.append(Self.testingRulesSection(TestingRules.builder))
        parts.append(Self.compactToolsGuide)
        parts.append("Build it in your worktree, run the affected tests, commit, then call `\(HandoffTool.submitResult.qualifiedName)` with what you changed and how you verified it. Then end your turn. \(Self.stopBackgroundTasksGuide)")
        return parts.joined(separator: "\n\n")
    }

    nonisolated static let stopBackgroundTasksGuide = "Before you call `\(HandoffTool.submitResult.qualifiedName)`, stop any servers or background commands you started. Ending your turn doesn't keep background work alive unless Saturn is waiting on it, so finish what you need in the foreground first."

    nonisolated static let waitInForegroundGuide = "Never wait on a background command or another agent with long `sleep` calls (`sleep 60`, `sleep 300`, etc.) or by ending your turn: ending your turn doesn't keep background work alive unless Saturn is waiting on it. Wait in the foreground instead: run a long command with Bash and a timeout of up to 10 minutes (600000 ms), and for longer waits run an until-loop in Bash that polls the log or PID until the command exits. Use `Monitor` only to watch output while you keep working in the same turn, and stop stale background tasks with `TaskStop`. Call `\(HandoffTool.askHuman.qualifiedName)` only with a question that needs an answer, never for a status update."

    func feedbackMessage(
        _ feedback: Feedback,
        issues: [ReviewIssue],
        task: PlanTask,
        freshRework: Bool = false,
        branch: String? = nil,
        baseBranch: String? = nil,
        earlierSummary: String = ""
    ) -> String {
        var parts = ["# Changes requested (\(feedback.fromStep))"]
        if freshRework {
            parts.append(freshReworkLead(branch: branch, baseBranch: baseBranch, earlierSummary: earlierSummary, ownedFiles: task.files))
        }
        parts.append(feedback.summary)
        let list = issues.isEmpty ? feedback.issues : issues
        if !list.isEmpty {
            parts.append(list.map { "- \($0.description)\($0.file.map { " (\($0))" } ?? "")" }.joined(separator: "\n"))
        }
        parts.append(Self.testingRulesSection(TestingRules.builder))
        parts.append(Self.compactToolsGuide)
        parts.append("Fix this in your worktree for “\(task.title)”, run the affected tests, commit, then call `\(HandoffTool.submitResult.qualifiedName)` and end your turn. \(Self.stopBackgroundTasksGuide)")
        return parts.joined(separator: "\n\n")
    }

    func freshReworkLead(branch: String?, baseBranch: String?, earlierSummary: String, ownedFiles: [String] = []) -> String {
        let base = baseBranch ?? "main"
        let branchText = branch.map { "Your branch `\($0)` already has your earlier commits; inspect what you changed with `git log \(base)..HEAD` and `git diff \(base)...HEAD` instead of re-reading unrelated files." }
            ?? "Your worktree already has your earlier commits; inspect them with `git log` and `git diff`."
        var lines = ["This is a fresh session to keep context small. \(branchText)"]
        if !ownedFiles.isEmpty {
            lines.append("You own: \(ownedFiles.joined(separator: ", ")).")
        }
        let summary = Self.truncatedSummary(earlierSummary)
        if !summary.isEmpty {
            lines.append("## What you reported before\n\(summary)")
        }
        return lines.joined(separator: "\n\n")
    }

    static func truncatedSummary(_ text: String, limit: Int = 2_000) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }

    func relevantIssues(_ issues: [ReviewIssue], for session: AgentSession, task: PlanTask) -> [ReviewIssue] {
        issues.filter { issue in
            if let agent = issue.agent, agent.caseInsensitiveCompare(session.agent.name) == .orderedSame { return true }
            if let file = issue.file, task.files.contains(where: { file.hasPrefix($0) || $0.hasPrefix(file) }) { return true }
            return false
        }
    }

    func lastAssistantText(_ session: AgentSession) -> String {
        for entry in session.transcript.entries.reversed() {
            if case .assistant(let text) = entry.content { return text }
        }
        return ""
    }

    func relativePath(_ path: String, agent: Agent) -> String {
        let relative = rootRelativePath(path, agent: agent)
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count > 2, parts[0] == Substring(WorktreeManager.directoryName) {
            return parts.dropFirst(2).joined(separator: "/")
        }
        return relative
    }

    func rootRelativePath(_ path: String, agent: Agent) -> String {
        guard path.hasPrefix("/") else { return path }
        let roots = [agent.worktreePath, (try? runtime.database.project(id: agent.projectId))??.path].compactMap(\.self)
        for root in roots {
            let resolved = realPath(of: URL(fileURLWithPath: root))
            for prefix in [root + "/", resolved + "/"] where path.hasPrefix(prefix) {
                return String(path.dropFirst(prefix.count))
            }
            if path.hasPrefix("/private" + root + "/") { return String(path.dropFirst(("/private" + root + "/").count)) }
        }
        return path
    }
}
