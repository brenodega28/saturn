import Foundation

extension LeadChat {
    public func createTask(fromSpec markdown: String, workflow: String?, workers: [SpecWorker]?, in project: Project, origin: TaskOriginRef) async throws -> Chat {
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        var document = try SpecDocument(markdown: markdown)
        if let workflow = workflow?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty { document.workflow = workflow }
        if let workers, !workers.isEmpty { document.workers = workers }
        document.status = .approved
        let leadChat = try database.ensureMainChat(projectId: projectId)
        let config = ProjectConfigLoader.load(repository: project.filesRoot)
        let workflowId = document.workflow ?? [Self.specWorkflow, leadChat.workflow, config.preferences.defaultWorkflow].compactMap(\.self).first { config.workflow($0) != nil }
        guard let workflowId, config.workflow(workflowId) != nil else { throw LeadChatError.unknownWorkflow(document.workflow ?? Self.specWorkflow) }

        let now = Date()
        let brief = Self.brief(for: document)
        let task = try database.insert(Chat(
            projectId: projectId, title: document.title, body: brief, source: .chat, workflow: workflowId, status: .incoming,
            leadModel: leadChat.leadModel, leadEffort: leadChat.leadEffort, kind: .task, createdAt: now, updatedAt: now
        ))
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        try store.write(document, to: store.draftURL(projectId: projectId, taskId: taskId))
        let link = TaskOrigin(taskId: taskId, daemonId: origin.daemon.uuidString, daemonName: origin.name, chatId: origin.chatId)
        try database.save(link)
        try database.insert(LeadMessage(projectId: projectId, taskId: taskId, kind: .note, text: TaskSeed.note(origin: link, brief: brief), createdAt: now))

        try await driver.ensureServer()
        _ = try leadSession(for: task, in: project)
        do {
            _ = try await start(RunLaunch(taskId: taskId, workflow: workflowId, title: document.title, brief: brief), in: project) {}
        } catch {
            _ = try? database.insert(LeadMessage(projectId: projectId, taskId: taskId, kind: .note, text: "The run didn’t start: \(error.localizedDescription)", createdAt: .now))
            throw CommandFailure(code: .failed, message: "Created task \(taskId) “\(task.title)” on \(project.name), but its run didn’t start: \(error.localizedDescription)")
        }
        return try database.task(id: taskId) ?? task
    }
}
