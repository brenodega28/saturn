import SaturnCore
import Foundation

enum ChatSelection: Hashable {
    case newRequest
    case request(Int64)
}

struct RequestThreadData: Sendable {
    var thread: RequestThread
    var timelines: [Int64: RunTimeline]
    var ownerRole: RoleDefinition?
    var ownerName: String
    var ownerAgent: Agent? = nil
    var workerAgents: [Agent] = []
    var waitingOn: [String] = []
    var listedAgentIds: Set<Int64> = []
    var runningActivityAgentIds: Set<Int64> = []
    var userMessageCount: Int = 0
    var hasActiveRun: Bool = false
}

extension DaemonWorkspace {
    func ownerRole(in project: Project) -> RoleDefinition {
        ownerRole(of: nil, in: project)
    }

    func ownerName(of chat: Chat, in project: Project) -> String {
        ownerSession(for: chat).map { AgentNaming.displayName(of: $0.agent) } ?? ownerRole(of: chat, in: project).name
    }

    func ownerRole(of chat: Chat?, in project: Project) -> RoleDefinition {
        config(for: project).role(for: AgentKind.owner(of: chat, global: project.isGlobal))
    }

    func activePilotRuns(in project: Project) -> [Run] {
        guard let id = project.id else { return [] }
        return Run.chatOrdering(connection.activeRuns(projectID: id))
    }

    func chats(in project: Project) -> [Chat] {
        guard let id = project.id else { return [] }
        return cached(forProject: id, .chats(id)) {
            if let data = cachedSidebarProjectData(for: id) { return data.chats }
            return (try? database.chats(projectId: id)) ?? []
        }
    }

    func selectedRequest(in project: Project) -> Chat? {
        guard let projectID = project.id else { return nil }
        switch chatSelections[projectID] {
        case .newRequest:
            return nil
        case .request(let taskID):
            return try? database.task(id: taskID)
        case nil:
            let activeTaskIDs = Set(activePilotRuns(in: project).map(\.taskId))
            return NewChat.partition(chats(in: project)).open.first { $0.id.map(activeTaskIDs.contains) == true }
        }
    }

    func requestHasActiveRun(_ task: Chat) -> Bool {
        guard let id = task.id else { return false }
        _ = connection.taskRevision(for: id)
        return ((try? database.runs(taskId: id)) ?? []).contains { run in (run).isActive }
    }

    func promptForDependents(of chat: Chat, action: DependentsPrompt.Action) async -> Bool {
        guard let id = chat.id, let response = try? await send(ChatCommands.Dependents(chatID: id)), !response.dependents.isEmpty else { return false }
        app.dependentsPrompt = DependentsPrompt(daemon: self.id, chat: chat, action: action, dependents: response.dependents)
        return true
    }

    func confirm(_ prompt: DependentsPrompt) async {
        switch prompt.action {
        case .close(let reason, let project): await closeRequest(prompt.chat, as: reason, in: project, withDependents: true)
        case .delete: await deleteChat(prompt.chat, withDependents: true)
        }
        chatRevision += 1
        app.dropStalePages()
    }

    func closeRequest(_ task: Chat, as reason: RequestCloseReason, in project: Project, withDependents: Bool = false) async {
        guard let chatID = task.id else { return }
        if !withDependents, await promptForDependents(of: task, action: .close(reason, project)) { return }
        guard await command("Couldn’t close the request", ChatCommands.Close(chatID: chatID, reason: reason, withDependents: withDependents)) != nil else { return }
        chatRevision += 1
        if selectedAgent(in: project) == nil { select(nil, in: project) }
        guard let projectID = project.id else { return }
        let next = NewChat.partition(chats(in: project)).open.first { $0.id != task.id }
        if let page = pages.page(showing: chatID, on: id) {
            let draft = { self.latestDraft(inProjectID: projectID) ?? self.draftStore.createNewDraft(projectID: projectID) }
            pages.replace(page.id, with: next?.id.map { .chat(chatID: $0, project: ref(projectID)) } ?? .newChat(draftID: draft().id, project: ref(projectID)))
        } else if chatSelections[projectID] == .request(chatID) {
            chatSelections[projectID] = next?.id.map(ChatSelection.request) ?? .newRequest
        }
    }

    func latestRun(of task: Chat) -> Run? {
        guard let id = task.id, let run = (try? database.runs(taskId: id))?.last else { return nil }
        return run
    }

    func showRun(_ run: Run) {
        showRequest(id: run.taskId, inProjectID: run.projectId)
    }

    func showRequest(_ task: Chat) {
        guard let id = task.id else { return }
        showRequest(id: id, inProjectID: task.projectId)
    }

    func showRequest(id requestID: Int64, inProjectID id: Int64) {
        showChatPage(requestID, inProjectID: id)
    }

    @discardableResult
    func startNewDraft(in project: Project) -> ChatDraft? {
        guard let id = project.id else { return nil }
        let draft = draftStore.createNewDraft(projectID: id)
        openDraft(draft)
        return draft
    }

    func deleteDraft(_ draft: ChatDraft) {
        if let page = pages.page(showingDraft: draft.id) { pages.close(page.id) }
        draftStore.deleteNewDraft(id: draft.id)
    }

    func adoptNewChat(_ request: Chat, fromDraft draftID: UUID?) {
        guard let id = request.id else { return }
        let chat = MainPageKind.chat(chatID: id, project: ref(request.projectId))
        if let draftID {
            if let page = pages.page(showingDraft: draftID) { pages.replace(page.id, with: chat) }
            draftStore.deleteNewDraft(id: draftID)
        } else if let project = project(withID: request.projectId), selectedRequest(in: project) == nil {
            showRequest(request)
        }
    }

    func markViewed(_ chat: Chat) {
        guard let id = chat.id else { return }
        readMarks.markViewed(id)
    }

    func isShowingRequestPage(in project: Project) -> Bool {
        project.id.map(requestPageProjectIDs.contains) == true
    }

    func requestStatusLabel(of request: Chat, latestRun: Run?, needsYouTaskIDs: Set<Int64>) -> String {
        if pendingApprovalCount(of: request) > 0 { return "Needs approval" }
        if requestNeedsYou(request, latestRun: latestRun, needsYouTaskIDs: needsYouTaskIDs) { return "Needs you" }
        guard let latestRun else { return "Chat" }
        let label = statusLabel(of: latestRun)
        return latestRun.isActive ? (currentStepTitle(of: latestRun) ?? label) : label
    }

    func ownerSession(for task: Chat) -> LiveAgentSession? {
        if let summary = summary(of: task), !summary.chat.isClosed {
            return summary.ownerAgent.flatMap { connection.session(for: $0) }
        }
        return connection.ownerSession(for: task)
    }

    func workingSessions(for task: Chat) -> [LiveAgentSession] {
        connection.workingSessions(for: task)
    }

    func previousRunAgents(of proposal: ChatMessage, in project: Project) -> [Agent] {
        let ids = Set(((try? database.previousRunAgents(taskId: proposal.taskId)) ?? []).compactMap(\.id))
        return agentSessions(in: project).map(\.agent).filter { $0.id.map(ids.contains) == true }
    }

    func chatSendTarget(for request: Chat?, draft draftID: UUID? = nil, in project: Project) -> ChatSendTarget? {
        project.id.map { ChatSendTarget(project: $0, request: request?.id, draft: request == nil ? draftID : nil) }
    }

    func deliverOwnerMessage(_ message: PendingMessage, owner: RoleDefinition?, to request: Chat?, fromDraft draftID: UUID? = nil, in project: Project) {
        guard let target = chatSendTarget(for: request, draft: draftID, in: project) else { return }
        let delivery = DeliveringSend(id: UUID(), target: target, message: message, date: .now)
        deliveringSends.append(delivery)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let sent = await sendChatMessage(message.text, attachments: message.attachments, owner: owner, to: request, fromDraft: target.draft, in: project)
            deliveringSends.removeAll { $0.id == delivery.id }
            if !sent { returnToDraft(message, for: target) }
        }
    }

    func returnToDraft(_ message: PendingMessage, for target: ChatSendTarget) {
        if let chatID = target.request {
            draftStore.setChatDraft((draftStore.chatDraft(chatID: chatID) ?? PendingMessage(text: "")).appending(message), chatID: chatID)
        } else if let draftID = target.draft, let draft = draftStore.newDraft(id: draftID) {
            draftStore.updateNewDraft(id: draftID, with: draft.message.appending(message))
        } else if target.draft != nil {
            let draft = draftStore.createNewDraft(projectID: target.project)
            draftStore.updateNewDraft(id: draft.id, with: message)
        } else {
            returnedMessages.returnToComposer(message, for: target)
        }
    }

    @discardableResult
    func sendChatMessage(
        _ text: String, attachments: [ChatAttachment] = [], owner: RoleDefinition?, to request: Chat?, fromDraft draftID: UUID? = nil, in project: Project
    ) async -> Bool {
        switch SlashCommand.hostCommand(in: text, attachments: attachments) {
        case .onboarding?: return await rerunOnboarding(in: request, fromDraft: draftID, in: project)
        case .clear?: return await clearChat(request)
        default: break
        }
        do {
            if let request, let chatID = request.id {
                try await send(ChatCommands.Send(chatID: chatID, text: text, attachments: attachments))
            } else {
                guard let projectID = project.id else { return false }
                let options = newChatOptions(for: project)
                let request = try await send(ChatCommands.Create(
                    projectID: projectID, text: text, attachments: attachments, chatModel: options.model, chatEffort: options.effort
                ))
                if let chatID = request.id {
                    sendPlanOptions(planOptions(for: nil, in: project), chatID: chatID, previous: nil)
                }
                adoptNewChat(request, fromDraft: draftID)
            }
            chatRevision += 1
            return true
        } catch {
            alert = AppAlert(title: "Couldn’t send the message", message: error.localizedDescription)
            return false
        }
    }

    func clearChat(_ request: Chat?) async -> Bool {
        let title = "Couldn’t clear the chat"
        guard let chat = request, let chatID = chat.id else {
            alert = AppAlert(title: title, message: "There’s nothing to clear yet.")
            return false
        }
        guard chat.canClear else {
            alert = AppAlert(title: title, message: ChatSessionError.clearOnlyMainChats.localizedDescription)
            return false
        }
        do {
            _ = try await send(ChatCommands.Clear(chatID: chatID))
            chatRevision += 1
            return true
        } catch {
            alert = AppAlert(title: title, message: error.localizedDescription)
            return false
        }
    }

    func rerunOnboarding(in request: Chat?, fromDraft draftID: UUID?, in project: Project) async -> Bool {
        let title = "Couldn’t restart onboarding"
        guard let projectID = project.id, !project.isGlobal else { return false }
        guard !project.isRemote else {
            alert = AppAlert(title: title, message: ChatSessionError.remoteOnboarding.localizedDescription)
            return false
        }
        var created: Chat?
        do {
            let chat: Chat
            if let request {
                chat = request
            } else {
                chat = try await send(ChatCommands.CreateEmpty(projectID: projectID, title: "Set up \(project.name)"))
                created = chat
            }
            guard let chatID = chat.id else { return false }
            let onboarding = try await send(ChatCommands.RerunOnboarding(chatID: chatID))
            if created != nil { adoptNewChat(onboarding, fromDraft: draftID) }
            try? await pullRemoteFiles(project)
            chatRevision += 1
            return true
        } catch {
            if let chatID = created?.id { _ = try? await send(ChatCommands.Delete(chatID: chatID)) }
            alert = AppAlert(title: title, message: error.localizedDescription)
            return false
        }
    }

    func startProposal(_ proposal: ChatMessage) {
        if (try? database.task(id: proposal.taskId))?.isClosed == true {
            alert = AppAlert(title: "Couldn’t start the run", message: "This request is closed. Send a message to reopen it first.")
            return
        }
        guard let messageID = proposal.id else { return }
        dispatch("Couldn’t start the run", key: ActionKey.startProposal(proposal), ChatCommands.StartProposal(messageID: messageID))
        chatRevision += 1
    }

    func rejectProposal(_ proposal: ChatMessage) {
        guard let messageID = proposal.id else { return }
        dispatch("Couldn’t reject the spec", key: ActionKey.rejectProposal(proposal), ChatCommands.RejectProposal(messageID: messageID))
        chatRevision += 1
        composerFocusToken += 1
    }

    func dismissProposal(_ proposal: ChatMessage) {
        guard let messageID = proposal.id else { return }
        dispatch("Couldn’t dismiss the proposal", key: ActionKey.dismissProposal(proposal), ChatCommands.DismissProposal(messageID: messageID))
        chatRevision += 1
    }

    func applySetupProposal(_ card: ChatMessage, in project: Project) async {
        guard let messageID = card.id else { return }
        guard await command("Couldn’t apply the setup", key: ActionKey.applySetup(card), ChatCommands.ApplySetupProposal(messageID: messageID)) != nil else { return }
        reloadConfig(for: project)
        chatRevision += 1
    }

    func dismissSetupProposal(_ card: ChatMessage) {
        guard let messageID = card.id else { return }
        dispatch("Couldn’t dismiss the setup", key: ActionKey.dismissProposal(card), ChatCommands.DismissSetupProposal(messageID: messageID))
        chatRevision += 1
    }

    func requestThread(for task: Chat, in project: Project) -> RequestThreadData? {
        threadInput(for: task, in: project).flatMap { Self.buildRequestThread($0, database: database) }
    }

    func loadRequestThread(for task: Chat, in project: Project) async -> RequestThreadData? {
        guard let input = threadInput(for: task, in: project) else { return nil }
        let database = database
        return await Task.detached(priority: .userInitiated) { Self.buildRequestThread(input, database: database) }.value
    }

    private func threadInput(for task: Chat, in project: Project) -> RequestThreadInput? {
        guard let taskID = task.id else { return nil }
        return RequestThreadInput(
            task: task, taskID: taskID, config: config(for: project), fallbackRole: ownerRole(of: task, in: project),
            activity: connection.activity(taskId: taskID)
        )
    }

    nonisolated private static func buildRequestThread(_ input: RequestThreadInput, database: AppDatabase) -> RequestThreadData {
        let runs = (try? database.runs(taskId: input.taskID)) ?? []
        let childTasks = input.task.isTask ? [] : database.childTaskCards(ownerChatId: input.taskID)
        let timelines = database.runTimelines(runs).merging(childTimelines(childTasks, database: database)) { own, _ in own }
        let owner = try? database.chatOwner(taskId: input.taskID)
        let role = owner.flatMap { input.config.role($0.role) } ?? input.fallbackRole
        let messages = (try? database.chatMessages(taskId: input.taskID)) ?? []
        var thread = RequestThread(
            task: input.task,
            messages: messages,
            runs: runs,
            timelines: timelines,
            requests: (try? database.chatRequests(taskId: input.taskID)) ?? [],
            heldRunIDs: database.heldRunIDs(runs),
            activity: input.activity,
            childTasks: childTasks
        )
        thread.items = placingPermissions(messages.filter { $0.kind == .permission }, in: thread.items)
        let workerAgents = (try? database.workerAgents(taskId: input.taskID)) ?? []
        let waitingOn = input.task.isClosed ? [] : database.waitingOn(input.task)
        var listedAgentIds: Set<Int64> = []
        var runningActivityAgentIds: Set<Int64> = []
        var userMessageCount = 0
        var hasActiveRun = false
        for item in thread.items {
            switch item {
            case .activity(let line):
                listedAgentIds.insert(line.agentId)
                if line.isRunning { runningActivityAgentIds.insert(line.agentId) }
            case .message(let message):
                if message.kind == .user { userMessageCount += 1 }
            case .hold:
                hasActiveRun = true
            case .runStarted(let run):
                if run.isActive { hasActiveRun = true }
            default:
                break
            }
        }
        return RequestThreadData(
            thread: thread,
            timelines: timelines,
            ownerRole: role,
            ownerName: owner.map { AgentNaming.displayName(of: $0) } ?? role.name,
            ownerAgent: owner,
            workerAgents: workerAgents,
            waitingOn: waitingOn,
            listedAgentIds: listedAgentIds,
            runningActivityAgentIds: runningActivityAgentIds,
            userMessageCount: userMessageCount,
            hasActiveRun: hasActiveRun
        )
    }

    nonisolated private static func childTimelines(_ groups: [ChildTaskCards], database: AppDatabase) -> [Int64: RunTimeline] {
        let heldRuns = groups.flatMap(\.items).compactMap { item -> Run? in
            if case .hold(let run) = item { return run }
            return nil
        }
        return database.runTimelines(heldRuns)
    }

    nonisolated static func placingPermissions(_ cards: [ChatMessage], in items: [RequestThread.Item]) -> [RequestThread.Item] {
        guard !cards.isEmpty else { return items }
        let liveStart = items.firstIndex(where: \.isLive) ?? items.endIndex
        var settled = Array(items[..<liveStart])
        let sorted = cards.sorted { $0.createdAt < $1.createdAt }
        for card in sorted where card.permissionStatus.map({ $0 != .pending }) == true {
            let index = settled.firstIndex { item in date(of: item).map { $0 > card.createdAt } ?? false } ?? settled.endIndex
            settled.insert(.message(card), at: index)
        }
        let pending = sorted.filter { $0.permissionStatus.map { $0 == .pending } ?? true }.map(RequestThread.Item.message)
        return settled + pending + items[liveStart...]
    }

    nonisolated private static func date(of item: RequestThread.Item) -> Date? {
        switch item {
        case .request(let task): task.createdAt
        case .message(let message): message.createdAt
        case .runStarted(let run): run.startedAt
        case .step(_, let entry): entry.endedAt ?? entry.startedAt
        case .answeredQuestion(let question): question.resolvedAt ?? question.createdAt
        case .runEnded(let run): run.endedAt
        case .openQuestion, .hold, .taskCard: nil
        case .notice(let request): request.status == .open ? nil : request.createdAt
        case .activity(let line): line.startedAt
        }
    }

    func runPipeline(_ run: Run) -> DeliveryPipeline {
        connection.pipeline(for: run)
    }

    func timeline(for run: Run) -> RunTimeline? {
        try? database.timeline(for: run, pipeline: runPipeline(run))
    }

    func currentStepTitle(of run: Run) -> String? {
        guard let step = run.currentStep else { return nil }
        let title = RunTimeline.title(ofStep: step, in: runPipeline(run))
        guard let id = run.id, connection.waitingForCapacity.contains(id) else { return title }
        return title + " · waiting for your reviews to clear"
    }

    func requestTask(for run: Run) -> Chat? {
        try? database.task(id: run.taskId)
    }

    func agent(id: Int64) -> Agent? {
        try? database.agent(id: id)
    }

    func answerQuestion(item: ChatRequest, text: String) {
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let itemID = item.id, !answer.isEmpty else { return }
        dispatch("Couldn’t send the answer", key: ActionKey.answer(item, text: text), ApprovalCommands.AnswerQuestion(requestID: itemID, text: answer))
    }

    func performRunAction(_ failureTitle: String, _ action: () throws -> Void) {
        do {
            try action()
        } catch {
            alert = AppAlert(title: failureTitle, message: error.localizedDescription)
        }
    }

    func performRunAction(_ failureTitle: String, _ action: () async throws -> Void) async {
        do {
            try await action()
        } catch {
            alert = AppAlert(title: failureTitle, message: error.localizedDescription)
        }
    }
}

private struct RequestThreadInput: Sendable {
    var task: Chat
    var taskID: Int64
    var config: ProjectConfig
    var fallbackRole: RoleDefinition
    var activity: [TaskActivityLine]
}
