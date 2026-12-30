import SaturnCore
import SaturnUI
import Foundation
import GRDB
import SwiftUI

struct ChatSummary: Identifiable, Hashable {
    let daemon: DaemonID
    let chat: Chat
    let project: Project
    let stage: ChatStage
    let lastActivity: Date
    let workers: [Agent]
    let isUnread: Bool
    let costUSD: Double
    var detail: String?
    var queueEntry: MergeQueueEntry?
    var waitingOn: [String] = []
    var ownerAgent: Agent? = nil
    var finishedRunIDs: Set<Int64> = []

    var id: String { "\(daemon.uuidString)-\(chat.id ?? -1)" }
    var statusTitle: String { detail ?? stage.title }
}

struct DraftSummary: Identifiable, Hashable {
    let daemon: DaemonID
    let draft: ChatDraft
    let project: Project

    var id: String { "\(daemon.uuidString)-draft-\(draft.id.uuidString)" }
}

extension AppModel {
    func chatSummaries() -> (open: [ChatSummary], closed: [ChatSummary]) {
        let stamp: [AnyHashable] = [
            chatRevision,
            workspaces.mapValues { [$0.connection.sidebarRevision, $0.connection.usageRevision] },
        ]
        return derived.value(DerivedKey.chatSummaries, stamp: stamp, build: buildChatSummaries)
    }

    private func buildChatSummaries() -> (open: [ChatSummary], closed: [ChatSummary]) {
        let all = workspaces.values.map { $0.chatSummaries() }
        let open = all.flatMap(\.open).sorted { ($0.lastActivity, $0.id) > ($1.lastActivity, $1.id) }
        let closed = all.flatMap(\.closed).sorted { ($0.chat.closedAt ?? .distantPast, $0.id) > ($1.chat.closedAt ?? .distantPast, $1.id) }
        return (open, closed)
    }

    func draftSummaries() -> [DraftSummary] {
        orderedWorkspaces.flatMap { $0.draftSummaries() }
    }

    var appearance: Appearance {
        get { AppDefaults.store.string(forKey: Appearance.storageKey).flatMap(Appearance.init(rawValue:)) ?? .fallback }
        set { AppDefaults.store.set(newValue.rawValue, forKey: Appearance.storageKey) }
    }

    var allOpenProjects: [(workspace: DaemonWorkspace, project: Project)] {
        orderedWorkspaces.flatMap { workspace in workspace.openProjects.map { (workspace, $0) } }
    }

    var recentOpenProjects: [(workspace: DaemonWorkspace, project: Project)] {
        ProjectRecency.sorted(allOpenProjects, name: \.project.name) { $0.workspace.lastUsed($0.project) }
    }

    func requestNewChat() {
        let projects = allOpenProjects
        switch projects.count {
        case 0: isOpenPanelPresented = true
        case 1: projects[0].workspace.startNewChat(in: projects[0].project)
        default: isNewChatPickerShown = true
        }
    }

    var soleNewChatTarget: (workspace: DaemonWorkspace, key: String)? {
        let projects = allOpenProjects
        guard projects.count == 1 else { return nil }
        return (projects[0].workspace, ActionKey.newChat(projects[0].project))
    }

    func attentionCount(_ summaries: [ChatSummary]) -> Int {
        ChatGroup.sidebarRows(summaries, chat: \.chat).count { $0.stage.needsAttention }
    }

    func openChat(_ summary: ChatSummary) {
        workspace(for: summary.daemon)?.openChat(summary.chat)
    }

    func deleteChat(_ target: DaemonChat) async {
        await workspace(for: target.daemon)?.deleteChat(target.chat)
    }
}

extension DaemonWorkspace {
    func chatSummaries() -> (open: [ChatSummary], closed: [ChatSummary]) {
        cachedSidebar(.chatSummaries, build: buildChatSummaries)
    }

    private func cachedChatSpend() -> [Int64: Double] {
        derived.value(DerivedKey.chatSpend, stamp: connection.usageRevision) {
            (try? database.chatSpend()) ?? [:]
        }
    }

    func cachedSidebarProjectData(for projectID: Int64) -> SidebarSnapshot.ProjectData? {
        guard let cached = sidebarSnapshotCache[projectID],
              cached.revision == connection.projectRevision(for: projectID) else { return nil }
        return cached.data
    }

    private func refreshSidebarSnapshotCache(for projects: [Project]) {
        let activeIDs = Set(projects.compactMap(\.id))
        if sidebarSnapshotCache.count > activeIDs.count {
            sidebarSnapshotCache = sidebarSnapshotCache.filter { activeIDs.contains($0.key) }
        }
        var staleIDs: [Int64] = []
        var targetRevisions: [Int64: ScopedRevision] = [:]
        for project in projects {
            guard let pid = project.id else { continue }
            let rev = connection.projectRevision(for: pid)
            targetRevisions[pid] = rev
            if sidebarSnapshotCache[pid]?.revision != rev {
                staleIDs.append(pid)
            }
        }
        guard !staleIDs.isEmpty else { return }
        let snapshot = (try? database.sidebarSnapshot(projectIds: staleIDs)) ?? SidebarSnapshot()
        for pid in staleIDs {
            if let rev = targetRevisions[pid] {
                sidebarSnapshotCache[pid] = (rev, snapshot.byProject[pid] ?? SidebarSnapshot.ProjectData())
            }
        }
    }

    private func buildChatSummaries() -> (open: [ChatSummary], closed: [ChatSummary]) {
        var open: [ChatSummary] = []
        var closed: [ChatSummary] = []
        let projects = openProjects
        refreshSidebarSnapshotCache(for: projects)
        let spend = cachedChatSpend()
        let openRequests = Dictionary(grouping: requests.items.filter { $0.taskId != nil }, by: { $0.taskId ?? -1 })
        let mergeQueueByProject = Dictionary(
            grouping: (live.mergeQueue ?? []).filter { ChatGroup.queuedStates.contains($0.state) },
            by: \.projectId
        )

        for project in projects {
            guard let projectID = project.id else { continue }
            let data = sidebarSnapshotCache[projectID]?.data ?? SidebarSnapshot.ProjectData()
            let queue = mergeQueueByProject[projectID] ?? []

            for chat in data.chats {
                guard let chatID = chat.id else { continue }
                let last = data.lastActivity[chatID] ?? chat.updatedAt
                let isUnread = ChatActivity.isUnread(viewedAt: chat.viewedAt, createdAt: chat.createdAt, lastActivity: data.lastActivity[chatID])
                let workers = data.workersByChat[chatID] ?? []
                let costUSD = spend[chatID] ?? 0

                if chat.isClosed {
                    let stage: ChatStage = chat.closeReason == .dropped ? .dropped : .done
                    closed.append(ChatSummary(
                        daemon: id, chat: chat, project: project, stage: stage, lastActivity: max(last, chat.createdAt),
                        workers: workers, isUnread: isUnread, costUSD: costUSD, detail: nil, queueEntry: nil,
                        waitingOn: [], ownerAgent: nil, finishedRunIDs: data.finishedRunIDsByChat[chatID] ?? []
                    ))
                    continue
                }

                let latest = data.latestRunByChat[chatID]
                let hold = data.latestRunHoldByChat[chatID]
                let currentStep = data.latestRunCurrentStepByChat[chatID]
                let ownerAgent = data.ownerAgentsByChat[chatID]
                let owner = ownerAgent.flatMap { connection.session(for: $0) }
                let waitingOn = data.waitingOnByChat[chatID] ?? []
                let facts = ChatStage.facts(
                    for: chat, latestRun: latest,
                    currentStep: currentStep,
                    hold: hold, openRequests: openRequests[chatID]?.map(\.kind) ?? [],
                    pendingPermissions: pendingPermissions.count(taskId: chatID),
                    hasOpenProposal: data.openProposalChatIDs.contains(chatID),
                    commanderIsWorking: owner.map { $0.isRunning || $0.isQueued } ?? false,
                    waitingOn: waitingOn
                )
                let queued = chat.isTask ? queue.first { $0.taskId == chatID } : nil
                open.append(ChatSummary(
                    daemon: id, chat: chat, project: project, stage: ChatStage.of(facts), lastActivity: max(last, chat.createdAt),
                    workers: workers, isUnread: isUnread, costUSD: costUSD,
                    detail: queued?.state.title ?? ChatStage.detail(facts),
                    queueEntry: queued, waitingOn: facts.waitingOn,
                    ownerAgent: ownerAgent, finishedRunIDs: data.finishedRunIDsByChat[chatID] ?? []
                ))
            }
        }
        return (open, closed)
    }

    func draftSummaries() -> [DraftSummary] {
        let projects = Dictionary(openProjects.compactMap { project in project.id.map { ($0, project) } }, uniquingKeysWith: { first, _ in first })
        return draftStore.newDrafts().compactMap { draft in
            projects[draft.projectID].map { DraftSummary(daemon: id, draft: draft, project: $0) }
        }
    }

    func lastUsed(_ project: Project) -> Date {
        ProjectRecency.lastUsed(project, chats: chats(in: project), activity: project.id.map(lastActivity(in:)) ?? [:])
    }

    func lastActivity(in projectID: Int64) -> [Int64: Date] {
        cached(forProject: projectID, .lastActivity(projectID)) {
            if let data = cachedSidebarProjectData(for: projectID) { return data.lastActivity }
            return (try? database.lastActivity(projectId: projectID)) ?? [:]
        }
    }

    func summary(of chat: Chat) -> ChatSummary? {
        guard let id = chat.id else { return nil }
        return summaryIndex()[id]
    }

    private func summaryIndex() -> [Int64: ChatSummary] {
        cachedSidebar(.summaryIndex) {
            let all = chatSummaries()
            return Dictionary((all.open + all.closed).compactMap { summary in summary.chat.id.map { ($0, summary) } }, uniquingKeysWith: { first, _ in first })
        }
    }

    func mainChat(in project: Project) -> Chat? {
        guard let id = project.id else { return nil }
        return cached(forProject: id, .mainChat(id)) { try? database.mainChat(projectId: id) }
    }

    func archivedChats(in project: Project) -> [Chat] {
        guard let id = project.id else { return [] }
        return cached(forProject: id, .archivedChats(id)) { (try? database.archivedChats(projectId: id)) ?? [] }
    }

    func parentChat(of chat: Chat) -> Chat? {
        guard chat.isTask, let parentID = chat.parentChatId else { return nil }
        return try? database.task(id: parentID)
    }

    func commanderBadge(in project: Project) -> CommanderBadge {
        guard let id = project.id else { return .none }
        return cached(forProject: id, .commanderBadge(id)) {
            guard let chat = mainChat(in: project), let chatID = chat.id else { return .none }
            return CommanderBadge.of(unreadTitles: unreadTitles(chatID: chatID, since: chat.viewedAt ?? chat.createdAt))
        }
    }

    private func unreadTitles(chatID: Int64, since: Date) -> [String?] {
        let request = ChatMessage
            .select(Column("title"))
            .filter(ChatMessage.Columns.taskId == chatID && Column("clearedAt") == nil)
            .filter(ChatMessage.Columns.createdAt > since && Column("kind") != ChatMessageKind.user.rawValue)
        return (try? database.writer.read { db in try String?.fetchAll(db, request) }) ?? []
    }

    func openMainChat(in project: Project) {
        if let chat = mainChat(in: project) {
            openChat(chat)
            return
        }
        guard let id = project.id else { return }
        Task {
            guard let chat = await command("Couldn’t open the Commander chat", ChatCommands.MainChat(projectID: id)) else { return }
            chatRevision += 1
            openChat(chat)
        }
    }

    func startNewMainChat(in project: Project) {
        guard let id = project.id else { return }
        Task {
            guard let chat = await command("Couldn’t start a new Commander chat", key: ActionKey.newChat(project), ChatCommands.NewMainChat(projectID: id)) else { return }
            chatRevision += 1
            openChat(chat)
            composerFocusToken += 1
        }
    }

    func chat(of agent: Agent) -> Chat? {
        if let chatID = agent.taskId { return try? database.task(id: chatID) }
        guard let runID = agent.runId, let run = liveRun(id: runID) else { return nil }
        return try? database.task(id: run.taskId)
    }

    func openChat(_ chat: Chat) {
        guard let chatID = chat.id else { return }
        showChatPage(chatID, inProjectID: chat.projectId)
    }

    func renameChat(_ chat: Chat, to title: String) {
        guard let id = chat.id else { return }
        dispatch("Couldn’t rename the chat", ChatCommands.Rename(chatID: id, title: title))
        chatRevision += 1
    }

    func finishChat(_ chat: Chat) {
        guard let id = chat.id else { return }
        dispatch("Couldn’t mark the chat as finished", key: ActionKey.finish(chat), ChatCommands.Finish(chatID: id))
        chatRevision += 1
    }

    func reopenChat(_ chat: Chat) {
        guard let id = chat.id else { return }
        dispatch("Couldn’t reopen the chat", key: ActionKey.reopen(chat), ChatCommands.Reopen(chatID: id))
        chatRevision += 1
    }

    func deleteChat(_ chat: Chat, withDependents: Bool = false) async {
        guard project(withID: chat.projectId) != nil, let id = chat.id else { return }
        if !withDependents, await promptForDependents(of: chat, action: .delete) { return }
        do {
            try await send(ChatCommands.Delete(chatID: id, withDependents: withDependents))
            chatRevision += 1
            pages.retain { !$0.kind.shows(chat: id, on: self.id) }
            draftStore.clearChatDraft(chatID: id)
            if chatSelections[chat.projectId] == .request(id) { chatSelections[chat.projectId] = nil }
            app.dropStalePages()
        } catch {
            alert = AppAlert(title: "Couldn’t delete the chat", message: error.localizedDescription)
        }
    }
}

enum CommanderBadge: Equatable {
    case none
    case unread
    case readyToMerge
    case needsYou

    static func of(unreadTitles: [String?]) -> CommanderBadge {
        if unreadTitles.contains(where: needsYou(reportTitle:)) { return .needsYou }
        if unreadTitles.contains(where: readyToMerge(reportTitle:)) { return .readyToMerge }
        return unreadTitles.isEmpty ? .none : .unread
    }

    static func needsYou(reportTitle: String?) -> Bool {
        reportState(reportTitle) == .needsYou || reportState(reportTitle) == .failed || MergeReportTitle.parse(reportTitle)?.state == .needsUser
    }

    static func readyToMerge(reportTitle: String?) -> Bool {
        reportState(reportTitle) == .readyToMerge
    }

    private static func reportState(_ title: String?) -> TaskReportState? {
        guard let title, title.hasPrefix("task-report:") else { return nil }
        return title.split(separator: ":").last.flatMap { TaskReportState(rawValue: String($0)) }
    }
}

extension ChatStage {
    var title: String {
        switch self {
        case .readyToMerge: "Ready to merge"
        case .queuedToMerge: "Queued to merge"
        case .needsYou: "Needs you"
        case .stuck: "Stuck · needs you"
        case .building: "Building"
        case .inReview: "In review"
        case .finished: "Finished"
        case .done: "Resolved"
        case .dropped: "Closed"
        case .idle: "Open"
        case .waiting: "Waiting"
        }
    }

    var color: Color {
        switch self {
        case .readyToMerge, .queuedToMerge: Tokens.ready
        case .needsYou: Tokens.need
        case .stuck: Tokens.stuck
        case .building: Tokens.build
        case .inReview: Tokens.review
        case .finished, .done: Tokens.done
        case .idle, .waiting: Tokens.idle
        case .dropped: Tokens.text2
        }
    }

    var background: Color {
        switch self {
        case .readyToMerge, .queuedToMerge: Tokens.readyBackground
        case .needsYou: Tokens.needBackground
        case .stuck: Tokens.stuckBackground
        case .building: Tokens.buildBackground
        case .inReview: Tokens.reviewBackground
        case .finished: Tokens.doneBackground
        case .done, .dropped, .idle, .waiting: Tokens.fill
        }
    }
}
