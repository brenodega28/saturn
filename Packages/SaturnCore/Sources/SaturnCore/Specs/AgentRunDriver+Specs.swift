import Foundation

extension AgentRunDriver {
    var specStore: SpecStore { SpecStore(paths: runtime.paths, database: runtime.database) }

    func draftSpec(_ request: SpecDraftRequest, from agent: Agent) throws -> SpecDocument {
        guard let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can draft its spec.") }
        if request.isRoadmap, mainChat(of: agent) == nil {
            throw HandoffError.notAllowed("Only the Commander chat drafts roadmaps with tasks. Draft this task’s spec without tasks.")
        }
        try checkCrewModels(request.workers + (request.tasks ?? []).flatMap(\.workers), agent: agent, taskId: taskId)
        if mainChat(of: agent) != nil { try refuseStartedDraft(chatId: taskId, draftId: request.draftId) }
        let store = specStore
        let url = store.draftURL(projectId: agent.projectId, taskId: taskId, draftId: request.draftId)
        var document = SpecDocument(title: request.title, owner: request.owner ?? "")
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            if let existing = try? SpecDocument(markdown: text) {
                if existing.status == .done {
                    throw HandoffError.notAllowed("This request’s spec “\(existing.title)” is done. Start a new request for a new spec.")
                }
                if try runtime.database.runs(taskId: taskId).contains(where: \.isActive) {
                    throw HandoffError.notAllowed("A run for this request is going and its spec is committed on the run branch. Use message_agent to change the work instead.")
                }
                document = existing
                document.version = existing.version + 1
                if existing.status == .rejected { document.status = .draft }
            }
        }
        document.title = request.title
        document.workers = request.workers
        if let owner = request.owner { document.owner = owner }
        document.summary = request.summary
        document.brief = request.brief
        document.interfaces = request.interfaces
        document.outOfScope = request.outOfScope
        document.acceptanceCriteria = request.acceptanceCriteria.map { text in
            SpecCriterion(text: text, checked: document.acceptanceCriteria.contains { $0.checked && SpecCriteria.normalized($0.text) == SpecCriteria.normalized(text) })
        }
        document.verification = request.verification
        document.tasks = request.tasks ?? []
        try store.write(document, to: url)
        return document
    }

    private func refuseStartedDraft(chatId: Int64, draftId: String?) throws {
        guard let message = try runtime.database.startedSpecDraft(chatId: chatId, draftId: draftId) else { return }
        let taskId = message.specDraft?.startedTaskId
        let task = try taskId.flatMap { try runtime.database.task(id: $0) }
        throw HandoffError.notAllowed(SpecDraftNotes.alreadyStarted(title: message.title ?? "", draftId: draftId, task: taskId, taskTitle: task?.title))
    }

    private func checkCrewModels(_ workers: [SpecWorker], agent: Agent, taskId: Int64) throws {
        guard let chat = try runtime.database.task(id: taskId) else { return }
        let problems = PlanModels.specProblems(workers, provider: PlanModels.provider(of: chat, fallback: agent.model))
        guard problems.isEmpty else {
            throw HandoffError.notAllowed((problems + ["Fix the workers and call `\(HandoffTool.draftSpec.qualifiedName)` again."]).joined(separator: "\n"))
        }
    }

    func postSpecDraft(_ document: SpecDocument, draftId: String? = nil, target: Project? = nil, from agent: Agent) async throws -> String {
        guard let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can draft its spec.") }
        let review = await specReviews?.specDrafted(projectId: agent.projectId, key: SpecKey(taskId: taskId, draftId: draftId))
            ?? SpecReviewStatus(reason: "Live review in Lavish isn’t set up in this Saturn, so the spec opens read-only.")
        let info = SpecDraftInfo(document: document, review: review, draftId: draftId, target: target)
        try runtime.database.insertSpecDraft(projectId: agent.projectId, taskId: taskId, title: document.title, info: info)
        return specDraftReply(document, review: review, agent: agent)
    }

    func autoApproveSpec(in chat: Chat) async throws -> String {
        guard let taskId = chat.id, let taskHost else { throw HandoffError.notAllowed("Saturn can’t start runs here.") }
        do {
            try await taskHost.approveTaskSpec(taskId: taskId)
        } catch {
            throw HandoffError.notAllowed("Saved the spec, but its run didn’t start: \(error.localizedDescription) Tell the user.")
        }
        return "This is a Vibe task, so Saturn auto-approved the spec and started the run. End your turn now; Saturn asks you to plan the run next."
    }

    func autoStart(_ proposal: ChatMessage) async throws -> String {
        guard let taskHost else { throw HandoffError.notAllowed("Saturn can’t start runs here.") }
        do {
            try await taskHost.startProposal(proposal)
        } catch {
            throw HandoffError.notAllowed("The run didn’t start: \(error.localizedDescription) Tell the user.")
        }
        return "This is a Vibe task, so Saturn started the run. End your turn now; Saturn asks you to plan the run next."
    }

    func specDraftReply(_ document: SpecDocument, review: SpecReviewStatus, agent: Agent) -> String {
        let folder = (try? runtime.database.project(id: agent.projectId)).flatMap { $0 }.map { ProjectConfigLoader.loadSpecs(repository: $0.filesRoot).folder } ?? SpecsConfig.defaultFolder
        let count = document.acceptanceCriteria.count
        let saved = "Saved spec v\(document.version) “\(document.title)” with \(count) acceptance criteri\(count == 1 ? "on" : "a") and \(document.version == 1 ? "rendered" : "re-rendered") its review page. The chat shows the user a spec card to open, approve or ask for changes."
        let page = review.url != nil
            ? "The review page is ready in Lavish, and the user opens it from the spec card. The user annotates it; their notes arrive as chat messages tagged as spec feedback. Revise with this tool and answer on the page with `\(HandoffTool.replySpec.qualifiedName)`."
            : "The Lavish review page did not open: \(review.reason ?? "unknown reason") The user can only read the spec, so ask for feedback in the chat and revise with this tool."
        let start = mainChat(of: agent) != nil
            ? "When the user approves it, Saturn creates a task from it with its own Pilot and starts the task’s run. Saturn commits it as \(folder)/\(Slug.make(document.title).nilIfEmpty ?? "spec").md on the run branch, and the task reports back here."
            : "When the user approves the spec or starts a run you propose, Saturn commits it as \(folder)/\(Slug.make(document.title).nilIfEmpty ?? "spec").md on the run branch."
        return [saved, page, start, HandoffTool.specCardRule].joined(separator: " ")
    }

    func replySpec(_ text: String, draftId: String? = nil, from agent: Agent) async throws -> String {
        guard agent.ownsChat, let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can reply on its spec review page.") }
        guard let reviews = specReviews else {
            throw HandoffError.notAllowed("No Lavish review is open for this request’s spec, so there’s nothing to reply on. Answer in the chat instead.")
        }
        try await reviews.replySpec(key: draftId.map { SpecKey(taskId: taskId, draftId: $0) }, taskId: taskId, text: text)
        return "Your reply shows on the spec review page and the notes you received are marked done."
    }

    public func rejectSpec(projectId: Int64, taskId: Int64) throws {
        let store = specStore
        let url = store.draftURL(projectId: projectId, taskId: taskId)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var document = try SpecDocument(markdown: text)
        document.status = .rejected
        try store.write(document, to: url)
    }

    func rejectionNote(projectId: Int64, taskId: Int64) -> String? {
        let url = specStore.draftURL(projectId: projectId, taskId: taskId)
        guard let text = try? String(contentsOf: url, encoding: .utf8), let document = try? SpecDocument(markdown: text), document.status == .rejected,
              (try? runtime.database.isSpecDenied(chatId: taskId, draftId: nil)) != true else { return nil }
        return "Saturn note (not written by the user): the user rejected spec v\(document.version) “\(document.title)”. This message says why. Write the next version with `\(HandoffTool.draftSpec.qualifiedName)` before proposing a run."
    }

    func runSpec(runId: Int64?) -> PlanSpec? {
        guard let runId, let spec = specStore.runSpec(runId: runId) else { return nil }
        return spec.document.planSpec
    }

    func effectiveSpec(_ plan: Plan?, run: Run) -> PlanSpec? {
        guard let file = runSpec(runId: run.id) else { return plan?.spec }
        return file.authoritative(over: plan?.spec)
    }

    func specGuide(for run: Run) -> String? {
        guard let runId = run.id, let spec = specStore.runSpec(runId: runId) else { return nil }
        return """
            ## The user’s spec
            The user approved this spec. Saturn committed it as `\(spec.link.path)` on the run branch. Its acceptance criteria are fixed: keep them as they are. Refine the tasks freely, and add interfaces or out-of-scope notes in your plan’s spec only when the work needs them.\(Self.workersGuide(spec.document.workers))

            \(spec.document.planSpec.markdown)
            """
    }

    static func workersGuide(_ workers: [SpecWorker]) -> String {
        guard !workers.isEmpty else { return "" }
        let builders = workers.filter { $0.kind == .builder }.count
        return " The approval covers the workers it lists (\(builders) builder\(builders == 1 ? "" : "s")) and its checkers: you proposed that agent count and the user confirmed it, so a plan within it goes straight to build; don’t ask again. Saturn rejects a plan with more builders or a new role; ask the user with `\(HandoffTool.askHuman.qualifiedName)` before going beyond it."
    }

    func criteriaGuide(for run: Run) -> String? {
        guard let criteria = runSpec(runId: run.id)?.acceptanceCriteria, !criteria.isEmpty else { return nil }
        return SpecCriteria.prompt(for: criteria)
    }

    func mergedPlan(_ plan: Plan, runId: Int64?) -> Plan {
        guard let file = runSpec(runId: runId) else { return plan }
        var merged = plan
        merged.spec = file.authoritative(over: plan.spec)
        return merged
    }

    func criteriaVerdicts(_ outputs: [PreviousOutput], pipeline: DeliveryPipeline) -> [Verdict] {
        outputs.compactMap { output in
            guard let verdict = output.output.verdict, pipeline.step(output.stepId).map({ $0.kind == .check }) ?? true else { return nil }
            return verdict
        }
    }

    func recordedVerdicts(for run: Run) throws -> [Verdict] {
        guard let runId = run.id else { return [] }
        let outputs = try runtime.database.runSteps(runId: runId).compactMap { step -> PreviousOutput? in
            guard step.status == .succeeded, let text = step.output,
                  let output = try? JSONDecoder().decode(StepOutput.self, from: Data(text.utf8)) else { return nil }
            return PreviousOutput(stepId: step.stepId, iteration: step.iteration, outcome: step.outcome, output: output)
        }
        return criteriaVerdicts(outputs, pipeline: runtime.database.pipeline(for: run))
    }

    public func criteriaProgress(for run: Run) throws -> [RunCriterion] {
        guard let criteria = runSpec(runId: run.id)?.acceptanceCriteria, !criteria.isEmpty else { return [] }
        return SpecCriteria.progress(criteria: criteria, verdicts: try recordedVerdicts(for: run))
    }

    func criteriaGate(_ context: StepContext) -> (findings: [GateFinding], results: [CriterionResult]) {
        guard let criteria = runSpec(runId: context.run.id)?.acceptanceCriteria, !criteria.isEmpty else { return ([], []) }
        let crew = context.run.id.flatMap { try? runtime.database.engineState(runId: $0) }?.crew
        let verdicts = criteriaVerdicts(context.inputs.previousOutputs, pipeline: RunEngine.pipeline(for: context.run, crew: crew))
        return (SpecCriteria.findings(criteria: criteria, verdicts: verdicts), SpecCriteria.report(criteria: criteria, verdicts: verdicts))
    }

    @discardableResult
    func ensureSpecBranch(for run: Run, project: Project, git: GitClient) async throws -> String? {
        guard let runId = run.id, let spec = specStore.runSpec(runId: runId) else { return nil }
        let branch = spec.link.branch
        if let pending = specCommits[runId] {
            try await pending.value
            return branch
        }
        if try await git.hasCommit("refs/heads/\(branch)", in: project.url) { return branch }
        let commit = Task { @MainActor in
            try await self.commitSpec(spec.document, at: spec.link.path, branch: branch, runId: runId, project: project, git: git)
        }
        specCommits[runId] = commit
        defer { specCommits[runId] = nil }
        try await commit.value
        return branch
    }

    private func commitSpec(_ document: SpecDocument, at path: String, branch: String, runId: Int64, project: Project, git: GitClient) async throws {
        let manager = WorktreeManager(project: project, git: git)
        let worktree = try manager.path(forAgent: "spec-run-\(runId)")
        if (try? await git.fileSystem.fileExists(worktree)) == true {
            await logged("removing a worktree") { try await git.run(["worktree", "remove", "--force", worktree.path], in: project.url) }
        }
        let base = try await git.baseBranch(of: project.url) ?? "HEAD"
        try await manager.ensureExcluded()
        try await git.fileSystem.createDirectory(manager.crewDirectory)
        try await git.run(["worktree", "add", "-b", branch, worktree.path, base], in: project.url)
        do {
            try await writeAndCommit(document, at: path, in: worktree, message: "Add spec: \(document.title)", git: git)
        } catch {
            await logged("removing a worktree") { try await git.run(["worktree", "remove", "--force", worktree.path], in: project.url) }
            await logged("deleting a branch") { try await git.run(["branch", "-D", branch], in: project.url) }
            throw error
        }
        try await git.run(["worktree", "remove", "--force", worktree.path], in: project.url)
    }

    private func writeAndCommit(_ document: SpecDocument, at path: String, in worktree: URL, message: String, git: GitClient) async throws {
        let file = worktree.appending(path: path)
        try await git.fileSystem.createDirectory(file.deletingLastPathComponent())
        try await git.fileSystem.writeText(document.markdown, to: file)
        try await git.run(["add", "--", path], in: worktree)
        let staged = try await git.execute(["diff", "--cached", "--quiet", "--", path], in: worktree)
        guard !staged.succeeded else { return }
        try await git.run(["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost", "commit", "-m", message, "--", path], in: worktree)
    }

    func completeSpec(for run: Run, in worktree: URL, git: GitClient) async throws {
        guard let runId = run.id, let spec = specStore.runSpec(runId: runId) else { return }
        let file = worktree.appending(path: spec.link.path)
        let committed = (try? await git.fileSystem.readText(file)).flatMap { $0 }.flatMap { try? SpecDocument(markdown: $0) } ?? spec.document
        var done = SpecCriteria.ticked(committed, verdicts: try recordedVerdicts(for: run))
        done.status = .done
        if !done.linkedRuns.contains(runId) { done.linkedRuns.append(runId) }
        try await writeAndCommit(done, at: spec.link.path, in: worktree, message: "Update spec: \(done.title)", git: git)

        var draft = spec.document
        draft.status = .done
        draft.acceptanceCriteria = done.acceptanceCriteria.count == draft.acceptanceCriteria.count ? done.acceptanceCriteria : draft.acceptanceCriteria
        if !draft.linkedRuns.contains(runId) { draft.linkedRuns.append(runId) }
        try specStore.write(draft, to: spec.url)
    }
}

extension ChatSession {
    func attachSpec(to run: Run, taskId: Int64, document: SpecDocument, project: Project, config: ProjectConfig) throws {
        guard let runId = run.id, let projectId = project.id else { return }
        let store = SpecStore(paths: runtime.paths, database: database)
        var started = document
        started.status = .inProgress
        if !started.linkedRuns.contains(runId) { started.linkedRuns.append(runId) }
        let path = SpecStore.availablePath(
            title: started.title, folder: config.specs.folder, repository: project.filesRoot,
            taken: store.pathsInUse(projectId: projectId, excludingTask: taskId)
        )
        let url = store.draftURL(projectId: projectId, taskId: taskId)
        try store.write(started, to: url)
        try store.save(RunSpecLink(projectId: projectId, taskId: taskId, path: path, branch: RunSpecLink.branch(runId: runId)), runId: runId)
    }

    func pendingSpec(taskId: Int64, projectId: Int64) throws -> SpecDocument? {
        let store = SpecStore(paths: runtime.paths, database: database)
        guard FileManager.default.fileExists(atPath: store.draftURL(projectId: projectId, taskId: taskId).path) else { return nil }
        guard let document = try store.draft(projectId: projectId, taskId: taskId), document.status != .done else { return nil }
        return document
    }
}

enum SpecDraftNotes {
    static let approvedTitle = "spec-approved"

    static func draftName(_ draftId: String?) -> String {
        draftId.map { "“\($0)”" } ?? "without a draft_id"
    }

    static func approved(title: String, draftId: String?, task: Int64?, taskTitle: String?) -> String {
        "The user approved the spec “\(title)” (draft \(draftName(draftId))); it is now \(taskName(task, title: taskTitle)). Don't re-draft it."
    }

    static func alreadyStarted(title: String, draftId: String?, task: Int64?, taskTitle: String?) -> String {
        "The spec “\(title)” (draft \(draftName(draftId))) was approved and became \(taskName(task, title: taskTitle)). "
            + "Don't re-draft it: change that work with `\(HandoffTool.messageTask.qualifiedName)`, or create a follow-up task with a new draft_id."
    }

    private static func taskName(_ id: Int64?, title: String?) -> String {
        let quoted = title.map { " “\($0)”" } ?? ""
        return id.map { "task \($0)\(quoted)" } ?? "a task\(quoted)"
    }
}
