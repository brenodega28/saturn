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
            let created = try await createTasks(fromDraft: draftId, dependsOn: [], inChat: chatId)
            guard let first = created.first(where: { database.waitingOn($0).isEmpty }) ?? created.first else { throw SpecReviewError.noDraft }
            noteApproval(of: document, draftId: draftId, created: created, in: chat)
            return first
        } catch {
            if document.status != .approved, (try? store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId)) != nil {
                try? writeDraft(document, status: document.status, chat: chat, draftId: draftId)
            }
            throw error
        }
    }

    public func createTask(fromDraft draftId: String?, dependsOn: [Int64] = [], inChat chatId: Int64) async throws -> Chat {
        let created = try await createTasks(fromDraft: draftId, dependsOn: dependsOn, inChat: chatId)
        guard let first = created.first else { throw SpecReviewError.noDraft }
        return first
    }

    public func createTasks(fromDraft draftId: String?, dependsOn: [Int64], inChat chatId: Int64) async throws -> [Chat] {
        guard let chat = try database.task(id: chatId), chat.isMainChat, let home = try database.project(id: chat.projectId) else {
            throw HandoffError.notAllowed("Tasks are created from a project’s Commander chat.")
        }
        if try database.isSpecDenied(chatId: chatId, draftId: draftId) {
            throw HandoffError.notAllowed("The user denied the spec \(draftId.map { "“\($0)”" } ?? "without a draft_id"). \(SpecDenyError.denied.localizedDescription)")
        }
        let store = SpecStore(paths: runtime.paths, database: database)
        if let guest, let machine = try guest.taskMachine(ofChat: chatId) {
            let roadmap = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId)?.isRoadmap == true
            if !dependsOn.isEmpty || roadmap {
                throw HandoffError.notAllowed(Self.dependenciesOnSSHHost)
            }
            return [try await createMachineTask(fromDraft: draftId, in: chat, on: machine.daemon, machine: machine.machine, guest: guest, requiresApproval: true)]
        }
        if home.isGlobal, let remote = try database.remoteDraftTarget(chatId: chatId, draftId: draftId) {
            let roadmap = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId)?.isRoadmap == true
            if !dependsOn.isEmpty || roadmap {
                throw HandoffError.notAllowed(Self.dependenciesOnSSHHost)
            }
            return [try await createRemoteTask(fromDraft: draftId, in: chat, target: remote)]
        }
        let project = home.isGlobal ? try globalTarget(chatId: chatId, draftId: draftId) : home
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        let name = draftId.map { "“\($0)”" } ?? "without a draft_id"
        guard FileManager.default.fileExists(atPath: source.path), let document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else {
            throw HandoffError.notAllowed("This Commander chat has no spec draft \(name). Draft it with `\(HandoffTool.draftSpec.qualifiedName)` first.")
        }
        guard document.status == .approved else {
            throw HandoffError.notAllowed("The user hasn’t approved the spec “\(document.title)” (draft \(name)) yet. Ask them to approve it on its review page or spec card; approving creates the task.")
        }
        if document.isRoadmap {
            guard dependsOn.isEmpty else { throw HandoffError.notAllowed(Self.roadmapWithDependsOn) }
            return try await launchRoadmap(document, draftId: draftId, source: source, chat: chat, project: project)
        }
        return [try await launchTask(document, draftId: draftId, source: source, chat: chat, project: project, dependsOn: dependsOn)]
    }

    private func noteApproval(of document: SpecDocument, draftId: String?, created: [Chat], in chat: Chat) {
        guard let chatId = chat.id else { return }
        let major = created.first?.majorTaskId.flatMap { try? database.task(id: $0) }
        let task = major ?? created.first
        let text = SpecDraftNotes.approved(title: document.title, draftId: draftId, task: task?.id, taskTitle: task?.title)
        _ = try? database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: text, title: SpecDraftNotes.approvedTitle, createdAt: .now))
    }

    static let dependenciesOnSSHHost = "Tasks on SSH hosts can’t depend on other tasks yet. Draft them as separate specs without depends_on."
    static let roadmapWithDependsOn = "This draft is a roadmap: its tasks list their own depends_on. Call create_task with only its draft_id."

    public func createVibeTask(draftId: String, target: Project?, dependsOn: [Int64] = [], inChat chatId: Int64) async throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat, let home = try database.project(id: chat.projectId) else {
            throw HandoffError.notAllowed("Tasks are created from a project’s Commander chat.")
        }
        if let guest, let machine = try guest.taskMachine(ofChat: chatId) {
            if !dependsOn.isEmpty { throw HandoffError.notAllowed(Self.dependenciesOnSSHHost) }
            return try await createMachineTask(fromDraft: draftId, in: chat, on: machine.daemon, machine: machine.machine, guest: guest, requiresApproval: false)
        }
        let project = home.isGlobal ? try GlobalTargets.resolve(target?.id.map(String.init), in: database) : home
        let store = SpecStore(paths: runtime.paths, database: database)
        let source = store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId)
        guard var document = try store.draft(projectId: chat.projectId, taskId: chatId, draftId: draftId) else { throw SpecReviewError.noDraft }
        document.status = .approved
        return try await launchTask(document, draftId: draftId, source: source, chat: chat, project: project, autoMerge: true, dependsOn: dependsOn)
    }

    private func launchTask(
        _ document: SpecDocument, draftId: String?, source: URL, chat: Chat, project: Project, autoMerge: Bool = false, dependsOn: [Int64] = []
    ) async throws -> Chat {
        guard let chatId = chat.id else { throw HandoffError.notAllowed("The Commander chat is gone.") }
        try refuseForeignDependencies(dependsOn, in: project)
        let task = try insertTask(document, chat: chat, project: project, autoMerge: autoMerge)
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        try database.setDependencies(taskId: taskId, on: dependsOn)
        await retireDraft(source: source, chatId: chatId, draftId: draftId)
        let created = try database.task(id: taskId) ?? task
        guard database.waitingOn(created).isEmpty else {
            try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: nil, createdTaskId: taskId)
            return created
        }
        let run = try await startTask(created, in: project)
        try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: run.id, createdTaskId: taskId)
        return try database.task(id: taskId) ?? created
    }

    private func launchRoadmap(_ roadmap: SpecDocument, draftId: String?, source: URL, chat: Chat, project: Project) async throws -> [Chat] {
        guard let chatId = chat.id else { throw HandoffError.notAllowed("The Commander chat is gone.") }
        try SpecTask.validate(roadmap.tasks)
        let major = try insertMajorTask(roadmap, chat: chat, project: project)
        var ids: [String: Int64] = [:]
        var created: [Chat] = []
        for entry in roadmap.tasks {
            let task = try insertTask(entry.document(in: roadmap), chat: chat, project: project, autoMerge: false, majorTaskId: major.id)
            ids[entry.key] = task.id
            created.append(task)
        }
        for (entry, task) in zip(roadmap.tasks, created) {
            guard let taskId = task.id else { continue }
            try database.setDependencies(taskId: taskId, on: entry.dependsOn.compactMap { ids[$0] })
        }
        await retireDraft(source: source, chatId: chatId, draftId: draftId)
        var firstRunId: Int64?
        var failures: [String] = []
        for (entry, task) in zip(roadmap.tasks, created) where entry.dependsOn.isEmpty {
            do {
                let run = try await startTask(task, in: project)
                firstRunId = firstRunId ?? run.id
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        try database.markSpecDraftStarted(chatId: chatId, draftId: draftId, runId: firstRunId, createdTaskId: major.id)
        let refreshed = created.map { task in task.id.flatMap { try? database.task(id: $0) } ?? task }
        if let majorId = major.id {
            try database.linkSpecDraft(chatId: chatId, draftId: draftId, majorTaskId: majorId, tasks: refreshed)
            try await startMajorPilot(major, in: project)
        }
        guard failures.isEmpty else { throw HandoffError.notAllowed(failures.joined(separator: "\n")) }
        return refreshed
    }

    private func refuseForeignDependencies(_ ids: [Int64], in project: Project) throws {
        let foreign = try ids.filter { id in try database.task(id: id).map { $0.projectId != project.id } ?? true }
        guard foreign.isEmpty else {
            throw HandoffError.notAllowed("depends_on names tasks outside “\(project.name)”: \(foreign.map(String.init).joined(separator: ", ")).")
        }
    }

    private func insertMajorTask(_ roadmap: SpecDocument, chat: Chat, project: Project) throws -> Chat {
        guard let chatId = chat.id, let projectId = project.id else { throw HandoffError.notAllowed("The task’s project is gone.") }
        let now = Date()
        let major = try database.insert(Chat(
            projectId: projectId, title: roadmap.title, body: roadmap.summary.trimmingCharacters(in: .whitespacesAndNewlines), source: .chat, status: .incoming,
            chatModel: Self.pilotModel(parent: chat), chatEffort: .medium, kind: .task, parentChatId: chatId, isMajorTask: true, createdAt: now, updatedAt: now
        ))
        guard let majorId = major.id else { throw RunEngineError.invalidState("The major task has no id.") }
        try database.insert(ChatMessage(
            projectId: projectId, taskId: majorId, kind: .note, text: MajorTaskSeed.spec(roadmap), title: MajorTaskSeed.specNoteTitle, createdAt: now
        ))
        try database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: TaskReport.createdNote(major), createdAt: now))
        return major
    }

    private func startMajorPilot(_ major: Chat, in project: Project) async throws {
        try await driver.ensureServer()
        let current = try major.id.flatMap { try database.task(id: $0) } ?? major
        _ = try ownerSession(for: current, in: project)
    }

    private func insertTask(_ document: SpecDocument, chat: Chat, project: Project, autoMerge: Bool, majorTaskId: Int64? = nil) throws -> Chat {
        guard let chatId = chat.id, let projectId = project.id else { throw HandoffError.notAllowed("The task’s project is gone.") }
        let store = SpecStore(paths: runtime.paths, database: database)
        let now = Date()
        let brief = Self.brief(for: document)
        let task = try database.insert(Chat(
            projectId: projectId, title: document.title, body: brief, source: .chat, status: .incoming,
            chatModel: Self.pilotModel(parent: chat), chatEffort: .medium, autoMerge: autoMerge, kind: .task, parentChatId: chatId, majorTaskId: majorTaskId, createdAt: now, updatedAt: now
        ))
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        try store.write(document, to: store.draftURL(projectId: projectId, taskId: taskId))
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: TaskSeed.note(parentTitle: chat.title, brief: brief), createdAt: now))
        try database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: TaskReport.createdNote(task), createdAt: now))
        return task
    }

    private func retireDraft(source: URL, chatId: Int64, draftId: String?) async {
        try? FileManager.default.removeItem(at: source)
        try? FileManager.default.removeItem(at: SpecPageRenderer.pageURL(for: source))
        await driver.specReviews?.endSpecReview(key: SpecKey(taskId: chatId, draftId: draftId))
    }

    private func startTask(_ task: Chat, in project: Project) async throws -> Run {
        guard let taskId = task.id else { throw RunEngineError.invalidState("The task has no id.") }
        try await driver.ensureServer()
        let owner = try ownerSession(for: task, in: project, seeding: false)
        defer { seed(owner, for: task) }
        do {
            return try await start(RunLaunch(taskId: taskId, title: task.title, brief: task.body), in: project) {}
        } catch {
            _ = try? database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: "The run didn’t start: \(error.localizedDescription)", createdAt: .now))
            throw HandoffError.notAllowed("Created task \(taskId) “\(task.title)”, but its run didn’t start: \(error.localizedDescription) Tell the user; its Pilot can propose the run again.")
        }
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
        if task.isMajorTask { return majorSeedPrompt(for: task) }
        guard task.isTask, let taskId = task.id, !task.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let origin = task.parentChatId == nil ? try? database.taskOrigin(taskId: taskId) : nil
        guard task.parentChatId != nil || origin != nil else { return nil }
        let parent = task.parentChatId.flatMap { try? database.task(id: $0) }?.title ?? origin.map(TaskSeed.originTitle)
        let store = SpecStore(paths: runtime.paths, database: database)
        let path = ((try? database.runs(taskId: taskId)) ?? []).reversed().lazy.compactMap { $0.id.flatMap(store.link(runId:))?.path }.first
        return TaskSeed.prompt(for: task, parentTitle: parent, specPath: path)
    }

    private func majorSeedPrompt(for major: Chat) -> String? {
        guard let majorId = major.id else { return nil }
        let commander = major.parentChatId.flatMap { try? database.task(id: $0) }?.title
        let spec = ((try? database.allChatMessages(taskId: majorId)) ?? []).first { $0.kind == .note && $0.title == MajorTaskSeed.specNoteTitle }?.text
        let tasks = (try? database.tasks(majorTaskId: majorId)) ?? []
        return MajorTaskSeed.prompt(for: major, commanderTitle: commander, spec: spec, tasks: tasks)
    }

    private func writeDraft(_ document: SpecDocument, status: SpecStatus, chat: Chat, draftId: String?) throws {
        guard let chatId = chat.id else { return }
        let store = SpecStore(paths: runtime.paths, database: database)
        var updated = document
        updated.status = status
        try store.write(updated, to: store.draftURL(projectId: chat.projectId, taskId: chatId, draftId: draftId))
    }
}
