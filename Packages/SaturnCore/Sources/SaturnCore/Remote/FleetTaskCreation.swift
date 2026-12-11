import Foundation

extension ChatSession {
    public func createTask(fromSpec markdown: String, workflow: String?, workers: [SpecWorker]?, in project: Project, origin: TaskOriginRef) async throws -> Chat {
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        var document = try SpecDocument(markdown: markdown)
        if let workflow = workflow?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty { document.workflow = workflow }
        if let workers, !workers.isEmpty { document.workers = workers }
        document.status = .approved
        let commanderChat = try database.ensureMainChat(projectId: projectId)
        let config = ProjectConfigLoader.load(repository: project.filesRoot)
        let workflowId = document.workflow ?? [Self.specWorkflow, commanderChat.workflow, config.preferences.defaultWorkflow].compactMap(\.self).first { config.workflow($0) != nil }
        guard let workflowId, config.workflow(workflowId) != nil else { throw ChatSessionError.unknownWorkflow(document.workflow ?? Self.specWorkflow) }

        let now = Date()
        let brief = Self.brief(for: document)
        let task = try database.insert(Chat(
            projectId: projectId, title: document.title, body: brief, source: .chat, workflow: workflowId, status: .incoming,
            chatModel: commanderChat.chatModel, chatEffort: commanderChat.chatEffort, kind: .task, createdAt: now, updatedAt: now
        ))
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        try store.write(document, to: store.draftURL(projectId: projectId, taskId: taskId))
        let link = TaskOrigin(taskId: taskId, daemonId: origin.daemon.uuidString, daemonName: origin.name, chatId: origin.chatId)
        try database.save(link)
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: TaskSeed.note(origin: link, brief: brief), createdAt: now))

        try await driver.ensureServer()
        _ = try ownerSession(for: task, in: project)
        do {
            _ = try await start(RunLaunch(taskId: taskId, workflow: workflowId, title: document.title, brief: brief), in: project) {}
        } catch {
            _ = try? database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: "The run didn’t start: \(error.localizedDescription)", createdAt: .now))
            throw CommandFailure(code: .failed, message: "Created task \(taskId) “\(task.title)” on \(project.name), but its run didn’t start: \(error.localizedDescription)")
        }
        return try database.task(id: taskId) ?? task
    }
}

extension ChatSession {
    func createRemoteTask(fromDraft draftId: String?, in chat: Chat, target: RemoteDraftTarget) async throws -> Chat {
        guard let chatId = chat.id else { throw HandoffError.notAllowed("The Commander chat is gone.") }
        guard let remoteTasks = driver.remoteTasks else { throw HandoffError.notAllowed("Saturn can’t reach SSH hosts here.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        let name = draftId.map { "“\($0)”" } ?? "without a draft_id"
        guard let markdown = try? String(contentsOf: source, encoding: .utf8), let document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else {
            throw HandoffError.notAllowed("This Commander chat has no spec draft \(name). Draft it with `\(HandoffTool.draftSpec.qualifiedName)` first.")
        }
        guard document.status == .approved else {
            throw HandoffError.notAllowed("The user hasn’t approved the spec “\(document.title)” (draft \(name)) yet. Ask them to approve it on its review page or spec card; approving creates the task.")
        }
        let ref = try await remoteTasks.createTask(
            spec: markdown, workflow: document.workflow, workers: document.workers, projectId: target.projectId,
            projectName: target.projectName, destination: target.destination, originChat: chat
        )
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: SpecPageRenderer.pageURL(for: source))
        await driver.specReviews?.endSpecReview(key: SpecKey(taskId: chatId, draftId: draftId))
        try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: nil)
        return Chat(projectId: chat.projectId, title: ref.title, body: "", source: .chat, status: .incoming, kind: .task, createdAt: ref.createdAt, updatedAt: ref.createdAt)
    }
}
