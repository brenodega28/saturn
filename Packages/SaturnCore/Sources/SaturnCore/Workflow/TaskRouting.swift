import Foundation

@MainActor
public protocol TaskHost: AnyObject {
    func createTask(fromDraft draftId: String?, inChat chatId: Int64) async throws -> Chat
    func deliverToTask(_ task: Chat, message: String) async throws
}

extension AgentWorkflowDriver {
    func mainChat(of agent: Agent) -> Chat? {
        guard agent.kind == .lead, let chatId = agent.taskId, let chat = try? runtime.database.task(id: chatId), chat.isMainChat else { return nil }
        return chat
    }

    func mainLeadTools(_ agent: Agent, chat: Chat) -> Set<HandoffTool> {
        if isGlobal(chat) { return GlobalLead.tools }
        var tools: Set<HandoffTool> = [.askHuman, .readChat, .listAgents, .draftSpec, .replySpec, .createTask, .listTasks, .messageTask, .postRepoRating]
        tools.formUnion(HandoffTool.mergeQueueTools)
        if agent.readOnly, agent.worktreePath == nil { tools.insert(.openWorktree) }
        if chat.isOnboarding { tools.insert(.proposeSetup) }
        return tools
    }

    private func requireMainChat(_ agent: Agent) throws -> Chat {
        guard let chat = mainChat(of: agent) else { throw HandoffError.notAllowed("Only the Lead of a project’s Lead chat manages tasks.") }
        return chat
    }

    func createTask(fromDraft draftId: String?, from agent: Agent) async throws -> String {
        let chat = try requireMainChat(agent)
        guard let chatId = chat.id, let taskHost else { throw HandoffError.notAllowed("Saturn can’t create tasks here.") }
        let task: Chat
        do {
            task = try await taskHost.createTask(fromDraft: draftId, inChat: chatId)
        } catch let error as HandoffError {
            throw error
        } catch {
            throw HandoffError.notAllowed("Saturn couldn’t create the task: \(error.localizedDescription)")
        }
        if task.id == nil, let ref = (try? runtime.database.remoteTasks(originChatId: chatId))?.last {
            return "Created task \(ref.remoteTaskId) “\(ref.title)” \(RemoteTaskReports.label(ref)) (daemon \(ref.daemonId.lowercased())). Its sub-lead there has the spec and brief, and its run started. It reports back here when it finishes, needs the user or fails. End your turn now."
        }
        return "Created task \(task.id ?? 0) “\(task.title)”. Its sub-lead has the spec and brief, and its run started. It reports back here when it finishes, needs the user or fails. End your turn now."
    }

    func listTasks(from agent: Agent) async throws -> String {
        let chat = try requireMainChat(agent)
        guard let chatId = chat.id else { return "" }
        let tasks = try runtime.database.tasks(parentChatId: chatId)
        let remote = await remoteTasks?.remoteTaskLines(originChatId: chatId) ?? []
        guard !tasks.isEmpty || !remote.isEmpty else { return "This Lead chat has no tasks yet. Draft a spec with `\(HandoffTool.draftSpec.qualifiedName)`; the user’s approval creates the task." }
        let spend = (try? runtime.database.chatSpend()) ?? [:]
        let local = tasks.map { task in
            let summary = taskSummary(task)
            var fields = ["status \(summary.status.title)", "stage \(summary.stage.rawValue)"]
            if let step = summary.step { fields.append("step “\(step)”") }
            fields.append("cost \((spend[task.id ?? -1] ?? 0).formatted(.currency(code: "USD")))")
            return "- task \(task.id ?? 0) “\(task.title)”: " + fields.joined(separator: "; ")
        }
        return (local + remote).joined(separator: "\n")
    }

    func messageTask(_ taskID: Int64, message: String, daemon: DaemonID? = nil, from agent: Agent) async throws -> String {
        let chat = try requireMainChat(agent)
        let text = "Message from the Lead of “\(chat.title)”:\n\n\(message)"
        if let daemon, daemon != daemonID {
            guard let chatId = chat.id, let remoteTasks else { throw HandoffError.notAllowed("Saturn can’t reach tasks on other machines here.") }
            return try await remoteTasks.messageRemoteTask(taskID, daemon: daemon, originChatId: chatId, message: text)
        }
        guard let task = try runtime.database.task(id: taskID), task.isTask, task.parentChatId == chat.id, task.projectId == chat.projectId || isGlobal(chat) else {
            throw HandoffError.notAllowed("Task \(taskID) isn’t a task of this Lead chat. Use list_tasks to see yours.")
        }
        guard let taskHost else { throw HandoffError.notAllowed("Saturn can’t message tasks here.") }
        try await taskHost.deliverToTask(task, message: text)
        return "Sent to the sub-lead of task \(taskID) “\(task.title)”."
    }

    struct TaskSummary {
        var status: ChatStatusTarget
        var stage: ChatStage
        var step: String?
    }

    func taskSummary(_ task: Chat) -> TaskSummary {
        let facts = taskFacts(task)
        let run = facts.latestRun
        let step = run.flatMap { run in
            run.isActive ? run.currentStep.map { id in (try? engine?.workflow(for: run)).map { RunTimeline.title(ofStep: id, in: $0) } ?? id } : nil
        }
        return TaskSummary(status: Self.statusTarget(of: task), stage: ChatStage.of(facts), step: step)
    }

    func taskFacts(_ task: Chat) -> ChatStage.Facts {
        let database = runtime.database
        guard let taskId = task.id else { return ChatStage.Facts() }
        let runs = ((try? database.runs(taskId: taskId)) ?? []).map { engine?.runs[$0.id ?? -1] ?? $0 }
        let latest = runs.max { ($0.startedAt, $0.id ?? 0) < ($1.startedAt, $1.id ?? 0) }
        let hold = latest?.id.flatMap { engine?.holds[$0] ?? (try? database.engineState(runId: $0))?.hold }
        let open = ((try? database.chatRequests(taskId: taskId)) ?? []).filter { $0.status == .open }
        let proposals = (try? database.openProposalChatIDs(projectId: task.projectId)) ?? []
        let lead = (try? database.leadAgent(taskId: taskId)).flatMap { $0 }.flatMap { runtime.session(for: $0) }
        let permissions = (try? database.pendingPermissionCounts(projectId: task.projectId))?[taskId] ?? 0
        return ChatStage.facts(
            for: task, latestRun: latest,
            currentStep: latest.flatMap { run in run.currentStep.flatMap { try? engine?.workflow(for: run).step($0) } },
            hold: hold, openRequests: open.map(\.kind), pendingPermissions: permissions, hasOpenProposal: proposals.contains(taskId),
            leadIsWorking: lead.map { $0.isRunning || $0.isQueued } ?? false
        )
    }

    static func statusTarget(of task: Chat) -> ChatStatusTarget {
        switch task.closeReason {
        case .done?: .resolved
        case .dropped?, .archived?: .closed
        case nil: task.isFinished ? .finished : .open
        }
    }
}
