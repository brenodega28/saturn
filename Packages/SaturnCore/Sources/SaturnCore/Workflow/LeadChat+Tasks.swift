import Foundation

extension LeadChat: TaskHost {
    @discardableResult
    public func approveMainChatSpec(chatId: Int64, draftId: String?, in project: Project) async throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat else { throw RunEngineError.invalidState("The Lead chat is gone.") }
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
        guard let chat = try database.task(id: chatId), chat.isMainChat, let project = try database.project(id: chat.projectId) else {
            throw HandoffError.notAllowed("Tasks are created from a project’s Lead chat.")
        }
        let store = SpecStore(paths: runtime.paths, database: database)
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        let name = draftId.map { "“\($0)”" } ?? "without a draft_id"
        guard FileManager.default.fileExists(atPath: source.path), let document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else {
            throw HandoffError.notAllowed("This Lead chat has no spec draft \(name). Draft it with `\(HandoffTool.draftSpec.qualifiedName)` first.")
        }
        guard document.status == .approved else {
            throw HandoffError.notAllowed("The user hasn’t approved the spec “\(document.title)” (draft \(name)) yet. Ask them to approve it on its review page or spec card; approving creates the task.")
        }
        let task = try insertTask(document, in: project, parentChatId: chatId, from: chat)
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        try store.write(document, to: store.draftURL(projectId: chat.projectId, taskId: taskId))
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: SpecPageRenderer.pageURL(for: source))
        await driver.specReviews?.endSpecReview(key: SpecKey(taskId: chatId, draftId: draftId))
        try database.insert(LeadMessage(projectId: chat.projectId, taskId: taskId, kind: .note, text: TaskSeed.note(parentTitle: chat.title, brief: task.body), createdAt: task.createdAt))
        try database.insert(LeadMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: TaskReport.createdNote(task), createdAt: task.createdAt))
        let run = try await startTask(task, in: project)
        try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: run.id)
        return try database.task(id: taskId) ?? task
    }

    public func createTask(fromSpec markdown: String, workflow: String?, workers: [SpecWorker]?, in project: Project, origin: TaskOriginRef) async throws -> Chat {
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        var document = try SpecDocument(markdown: markdown)
        if let workflow = workflow?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty { document.workflow = workflow }
        if let workers, !workers.isEmpty { document.workers = workers }
        document.status = .approved
        let leadChat = try database.ensureMainChat(projectId: projectId)
        let task = try insertTask(document, in: project, parentChatId: nil, from: leadChat)
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        try store.write(document, to: store.draftURL(projectId: projectId, taskId: taskId))
        let link = TaskOrigin(taskId: taskId, daemonId: origin.daemon.uuidString, daemonName: origin.name, chatId: origin.chatId)
        try database.save(link)
        try database.insert(LeadMessage(projectId: projectId, taskId: taskId, kind: .note, text: TaskSeed.note(origin: link, brief: task.body), createdAt: task.createdAt))
        _ = try await startTask(task, in: project)
        return try database.task(id: taskId) ?? task
    }

    private func insertTask(_ document: SpecDocument, in project: Project, parentChatId: Int64?, from chat: Chat) throws -> Chat {
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        let config = ProjectConfigLoader.load(repository: project.filesRoot)
        let workflowId = document.workflow ?? [Self.specWorkflow, chat.workflow, config.preferences.defaultWorkflow].compactMap(\.self).first { config.workflow($0) != nil }
        guard let workflowId, config.workflow(workflowId) != nil else { throw LeadChatError.unknownWorkflow(document.workflow ?? Self.specWorkflow) }
        let now = Date()
        return try database.insert(Chat(
            projectId: projectId, title: document.title, body: Self.brief(for: document), source: .chat, workflow: workflowId, status: .incoming,
            leadModel: chat.leadModel, leadEffort: chat.leadEffort, kind: .task, parentChatId: parentChatId, createdAt: now, updatedAt: now
        ))
    }

    private func startTask(_ task: Chat, in project: Project) async throws -> Run {
        guard let taskId = task.id, let workflowId = task.workflow else { throw RunEngineError.invalidState("The task has no workflow.") }
        try await driver.ensureServer()
        _ = try leadSession(for: task, in: project)
        do {
            return try await start(RunLaunch(taskId: taskId, workflow: workflowId, title: task.title, brief: task.body), in: project) {}
        } catch {
            _ = try? database.insert(LeadMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: "The run didn’t start: \(error.localizedDescription)", createdAt: .now))
            throw HandoffError.notAllowed("Created task \(taskId) “\(task.title)”, but its run didn’t start: \(error.localizedDescription) Tell the user; its sub-lead can propose the run again.")
        }
    }

    public func deliverToTask(_ task: Chat, message: String) async throws {
        guard let taskId = task.id, let project = try database.project(id: task.projectId) else { throw ChatActionError.notFound }
        try await driver.ensureServer()
        let session = try leadSession(for: task, in: project)
        try database.insert(LeadMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: message, createdAt: .now))
        #if DEBUG
        runtime.debugTrace?.chatMessage(message, direction: "lead_to_task", chat: "lead", agent: session.agent)
        #endif
        session.send(message)
    }

    @discardableResult
    func createFixTask(_ prompt: String, parentChatId: Int64, in project: Project, now: Date = .now) async throws -> Chat {
        guard let projectId = project.id else { throw AgentError.emptyTask }
        let parent = try database.task(id: parentChatId).flatMap { $0.isMainChat ? $0.id : nil } ?? database.ensureMainChat(projectId: projectId).id
        let task = try database.insert(Chat(
            projectId: projectId, title: LeadRequest.title(for: prompt), body: "", source: .chat, status: .incoming,
            kind: .task, parentChatId: parent, createdAt: now, updatedAt: now
        ))
        try await send(prompt, to: task, in: project, now: now)
        return task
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
