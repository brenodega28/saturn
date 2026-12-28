import Foundation

extension ChatSession: TaskHost {
    @discardableResult
    public func approveMainChatSpec(chatId: Int64, draftId: String?, in project: Project) async throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat else { throw RunEngineError.invalidState("The Commander chat is gone.") }
        try refuseDeniedSpec(chatId: chatId, draftId: draftId)
        let store = SpecStore(paths: runtime.paths, database: database)
        guard let document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else { throw SpecReviewError.noDraft }
        guard [.draft, .rejected, .approved].contains(document.status) else { throw SpecReviewError.committed }
        try writeDraft(document, status: .approved, chat: chat, draftId: draftId)
        do {
            return try await createTask(fromDraft: draftId, inChat: chatId)
        } catch {
            if document.status != .approved, (try? store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId)) != nil {
                try? writeDraft(document, status: document.status, chat: chat, draftId: draftId)
            }
            throw error
        }
    }

    public func createTask(fromDraft draftId: String?, inChat chatId: Int64) async throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat, let home = try database.project(id: chat.projectId) else {
            throw HandoffError.notAllowed("Tasks are created from a project’s Commander chat.")
        }
        if try database.isSpecDenied(chatId: chatId, draftId: draftId) {
            throw HandoffError.notAllowed("The user denied the spec \(draftId.map { "“\($0)”" } ?? "without a draft_id"). \(SpecDenyError.denied.localizedDescription)")
        }
        if let guest, let machine = try guest.taskMachine(ofChat: chatId) {
            return try await createMachineTask(fromDraft: draftId, in: chat, on: machine.daemon, machine: machine.machine, guest: guest, requiresApproval: true)
        }
        if home.isGlobal, let remote = try database.remoteDraftTarget(chatId: chatId, draftId: draftId) {
            return try await createRemoteTask(fromDraft: draftId, in: chat, target: remote)
        }
        let project = home.isGlobal ? try globalTarget(chatId: chatId, draftId: draftId) : home
        let store = SpecStore(paths: runtime.paths, database: database)
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        let name = draftId.map { "“\($0)”" } ?? "without a draft_id"
        guard FileManager.default.fileExists(atPath: source.path), let document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else {
            throw HandoffError.notAllowed("This Commander chat has no spec draft \(name). Draft it with `\(HandoffTool.draftSpec.qualifiedName)` first.")
        }
        guard document.status == .approved else {
            throw HandoffError.notAllowed("The user hasn’t approved the spec “\(document.title)” (draft \(name)) yet. Ask them to approve it on its review page or spec card; approving creates the task.")
        }
        return try await launchTask(document, draftId: draftId, source: source, chat: chat, project: project)
    }

    public func createVibeTask(draftId: String, target: Project?, inChat chatId: Int64) async throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat, let home = try database.project(id: chat.projectId) else {
            throw HandoffError.notAllowed("Tasks are created from a project’s Commander chat.")
        }
        if let guest, let machine = try guest.taskMachine(ofChat: chatId) {
            return try await createMachineTask(fromDraft: draftId, in: chat, on: machine.daemon, machine: machine.machine, guest: guest, requiresApproval: false)
        }
        let project = home.isGlobal ? try GlobalTargets.resolve(target?.id.map(String.init), in: database) : home
        let store = SpecStore(paths: runtime.paths, database: database)
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        guard var document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else { throw SpecReviewError.noDraft }
        document.status = .approved
        return try await launchTask(document, draftId: draftId, source: source, chat: chat, project: project, autoMerge: true)
    }

    private func launchTask(
        _ document: SpecDocument, draftId: String?, source: URL, chat: Chat, project: Project, autoMerge: Bool = false
    ) async throws -> Chat {
        guard let chatId = chat.id, let projectId = project.id else { throw HandoffError.notAllowed("The task’s project is gone.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        let now = Date()
        let brief = Self.brief(for: document)
        let task = try database.insert(Chat(
            projectId: projectId, title: document.title, body: brief, source: .chat, status: .incoming,
            chatModel: Self.pilotModel(parent: chat), chatEffort: .medium, autoMerge: autoMerge, kind: .task, parentChatId: chatId, createdAt: now, updatedAt: now
        ))
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        try store.write(document, to: store.draftURL(projectId: projectId, taskId: taskId))
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: SpecPageRenderer.pageURL(for: source))
        await driver.specReviews?.endSpecReview(key: SpecKey(taskId: chatId, draftId: draftId))
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: TaskSeed.note(parentTitle: chat.title, brief: brief), createdAt: now))
        try database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: TaskReport.createdNote(task), createdAt: now))

        try await driver.ensureServer()
        let owner = try ownerSession(for: task, in: project, seeding: false)
        defer { seed(owner, for: task) }
        do {
            let run = try await start(RunLaunch(taskId: taskId, title: document.title, brief: brief), in: project) {}
            try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: run.id)
        } catch {
            _ = try? database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: "The run didn’t start: \(error.localizedDescription)", createdAt: .now))
            throw HandoffError.notAllowed("Created task \(taskId) “\(task.title)”, but its run didn’t start: \(error.localizedDescription) Tell the user; its Pilot can propose the run again.")
        }
        return try database.task(id: taskId) ?? task
    }

    private func globalTarget(chatId: Int64, draftId: String?) throws -> Project {
        let id = try database.specDraftTarget(chatId: chatId, draftId: draftId)
        return try GlobalTargets.resolve(id.map(String.init), in: database)
    }

    public func deliverToTask(_ task: Chat, message: String) async throws {
        guard let taskId = task.id, let project = try database.project(id: task.projectId) else { throw ChatActionError.notFound }
        try await driver.ensureServer()
        let session = try ownerSession(for: task, in: project)
        try database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: message, createdAt: .now))
        #if DEBUG
        runtime.debugTrace?.chatMessage(message, direction: "commander_to_task", chat: "owner", agent: session.agent)
        #endif
        session.send(message)
    }

    public func approveTaskSpec(taskId: Int64) async throws {
        guard let task = try database.task(id: taskId), let project = try database.project(id: task.projectId) else { throw ChatActionError.notFound }
        _ = try await approveSpec(taskId: taskId, in: project)
    }

    public func startProposal(_ proposal: ChatMessage) async throws {
        guard let project = try database.project(id: proposal.projectId) else { throw ChatActionError.notFound }
        _ = try await start(proposal, in: project)
    }

    @discardableResult
    func createFixTask(_ prompt: String, parentChatId: Int64, in project: Project, now: Date = .now) async throws -> Chat {
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let parentChat = try database.task(id: parentChatId).flatMap { $0.isMainChat ? $0 : nil } ?? database.ensureMainChat(projectId: projectId)
        let task = try database.insert(Chat(
            projectId: projectId, title: NewChat.title(for: prompt), body: "", source: .chat, status: .incoming,
            chatModel: Self.pilotModel(parent: parentChat), chatEffort: .medium,
            planMode: .vibe, grillLevel: parentChat.grillLevel ?? .standard, autoMerge: true,
            kind: .task, parentChatId: parentChat.id, createdAt: now, updatedAt: now
        ))
        try await send(prompt, to: task, in: project, now: now)
        return task
    }

    static func pilotModel(parent: Chat) -> String {
        ModelCatalog.midModel(for: ModelCatalog.agentProvider(for: parent.chatModel ?? AgentModel.opus.rawValue))
    }

    func seedPrompt(for task: Chat) -> String? {
        guard task.isTask, let taskId = task.id, !task.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let origin = task.parentChatId == nil ? try? database.taskOrigin(taskId: taskId) : nil
        guard task.parentChatId != nil || origin != nil else { return nil }
        let parent = task.parentChatId.flatMap { try? database.task(id: $0) }?.title ?? origin.map(TaskSeed.originTitle)
        let store = SpecStore(paths: runtime.paths, database: database)
        let path = ((try? database.runs(taskId: taskId)) ?? []).reversed().lazy.compactMap { $0.id.flatMap(store.link(runId:))?.path }.first
        return TaskSeed.prompt(for: task, parentTitle: parent, specPath: path)
    }

    private func writeDraft(_ document: SpecDocument, status: SpecStatus, chat: Chat, draftId: String?) throws {
        guard let chatId = chat.id else { return }
        let store = SpecStore(paths: runtime.paths, database: database)
        var updated = document
        updated.status = status
        try store.write(updated, to: store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId))
    }
}
