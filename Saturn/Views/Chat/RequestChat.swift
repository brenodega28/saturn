import SaturnCore
import SaturnUI
import SwiftUI

struct RequestChat: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let task: Chat
    let project: Project
    @State private var data: RequestThreadData?
    @State private var highlightedItemID: String?
    @State private var spec: SpecFile?
    @State private var sendCount = 0
    @State private var revealCount = 0
    @State private var loadGeneration = 0

    var body: some View {
        let session = data?.ownerAgent.flatMap(workspace.connection.session(for:)) ?? workspace.ownerSession(for: task)
        let ownerRunning = session.map { data?.runningActivityAgentIds.contains($0.id) ?? false } ?? false
        let isThinking = (session.map { $0.isRunning || $0.isQueued } ?? false) && !ownerRunning
        let working = (data?.workerAgents ?? []).compactMap { workspace.connection.session(for: $0) }.filter { $0.isRunning || $0.isQueued }
        thread(isThinking: isThinking, session: session, working: working)
            .onChange(of: data?.thread.items.count, initial: true) { workspace.markViewed(task) }
    }

    private var listedAgentIds: Set<Int64> {
        data?.listedAgentIds ?? []
    }

    private func thread(isThinking: Bool, session: LiveAgentSession?, working: [LiveAgentSession]) -> some View {
        let delivering = workspace.sendsDelivering(to: workspace.chatSendTarget(for: task, in: project))
        let deliveringIDs = delivering.map(\.id)
        let itemsKey = ItemsKey(data?.thread.items)
        return ScrollViewReader { proxy in
            RequestChatFollowContainer(
                session: session,
                working: working,
                itemsKey: itemsKey,
                deliveringIDs: deliveringIDs,
                isThinking: isThinking,
                sendCount: sendCount,
                revealCount: revealCount
            ) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if task.isClosed {
                            ClosedChatBanner(chat: task)
                        }
                        WaitingBanner(waitingOn: data?.waitingOn ?? [])
                        if let data {
                            ForEach(data.thread.items) { item in
                                row(item, data: data, session: session)
                                    .background {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Theme.accent.opacity(highlightedItemID == item.id ? 0.2 : 0))
                                            .padding(-8)
                                    }
                                    .id(item.id)
                                    .transition(.asymmetric(insertion: insertion(of: item), removal: .opacity))
                            }
                        }
                        ForEach(delivering) { send in
                            RequestBubble(delivering: send)
                                .id(send.id.uuidString)
                        }
                        WorkerRoster(chat: task, project: project, listedAgentIds: listedAgentIds)
                            .id(Self.workingID)
                        if isThinking {
                            ThinkingRow(role: data?.ownerRole, name: data?.ownerName ?? AgentKind.pilot.name, session: session)
                                .id(Self.thinkingID)
                        }
                        BackgroundJobsRow(jobs: Self.ownsBackgroundJobs(workspace.ownerRole(of: task, in: project)) ? session?.backgroundJobs ?? [] : [])
                    }
                    .animation(.snappy(duration: 0.25), value: itemsKey)
                    .frame(maxWidth: Tokens.Size.transcript)
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: 22, leading: 28, bottom: 16, trailing: 28))
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(.bottom)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        runningApps
                        mergeQueue
                    }
                }
            }
            .onChange(of: data?.thread.items.last?.id) { revealHighlight(proxy) }
            .onChange(of: deliveringIDs) { old, new in
                if new.contains(where: { !old.contains($0) }) { sendCount += 1 }
            }
            .onChange(of: data?.userMessageCount) { old, new in
                if let old, let new, new > old { sendCount += 1 }
            }
            .onChange(of: model.chatHighlight) { revealHighlight(proxy) }
        }
        .task(id: task.id) { reload() }
        .onChange(of: model.chatRevision) { reload() }
        .onChange(of: task.id.map { workspace.connection.taskRevision(for: $0) }) { reload() }
        .onChange(of: task.id.flatMap { workspace.connection.taskActivity[$0] }) { reload() }
    }

    @ViewBuilder private var runningApps: some View {
        if task.isMainChat, !task.isClosed, workspace.usesOrbit(project) {
            RunningAppsRow(instances: workspace.displayInstances(in: project)) { instance in
                Task { await workspace.stopInstance(named: instance.name, in: project) }
            }
            .frame(maxWidth: Tokens.Size.transcript)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 6, leading: 28, bottom: 8, trailing: 28))
            .transition(.opacity)
        }
    }

    @ViewBuilder private var mergeQueue: some View {
        let entries = task.isMainChat && !task.isClosed
            ? MergeQueueEntry.shown(in: task, isGlobal: project.isGlobal, entries: workspace.live.mergeQueue ?? [])
            : []
        if !entries.isEmpty {
            MergeQueueCard(entries: entries, remove: workspace.removeFromMergeQueue)
                .frame(maxWidth: .infinity)
                .padding(EdgeInsets(top: 6, leading: 28, bottom: 8, trailing: 28))
                .transition(.opacity)
        }
    }

    private static let thinkingID = "thinking"
    private static let workingID = "working-agents"

    fileprivate struct ItemsKey: Equatable {
        let count: Int
        let lastID: String?

        init(_ items: [RequestThread.Item]?) {
            count = items?.count ?? 0
            lastID = items?.last?.id
        }
    }

    private static func ownsBackgroundJobs(_ role: RoleDefinition) -> Bool {
        [AgentKind.general, .commander, .pilot].contains(AgentKind.of(role))
    }

    static func ownerActivityRunning(items: [RequestThread.Item], ownerId: Int64?) -> Bool {
        guard let ownerId else { return false }
        return items.contains { item in
            if case .activity(let line) = item { line.agentId == ownerId && line.isRunning } else { false }
        }
    }

    private func revealHighlight(_ proxy: ScrollViewProxy) {
        guard let link = model.highlight(for: task, in: workspace), let data else { return }
        model.chatHighlight = nil
        guard let messageID = link.messageID,
              let target = data.thread.items.first(where: { if case .message(let message) = $0 { message.id == messageID } else { false } })?.id
        else { return }
        revealCount += 1
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(target, anchor: .center) }
            withAnimation(.easeIn(duration: 0.2)) { highlightedItemID = target }
            try? await Task.sleep(for: .seconds(1.6))
            guard highlightedItemID == target else { return }
            withAnimation(.easeOut(duration: 1.2)) { highlightedItemID = nil }
        }
    }

    private func insertion(of item: RequestThread.Item) -> AnyTransition {
        if case .message(let message) = item, message.kind == .user { return .identity }
        return .move(edge: .bottom).combined(with: .opacity)
    }

    private func reload() {
        let latestSpec = workspace.specDraft(for: task)
        if latestSpec != spec { spec = latestSpec }
        loadGeneration += 1
        let generation = loadGeneration
        let taskID = task.id
        Task {
            let latest = await workspace.loadRequestThread(for: task, in: project)
            guard generation == loadGeneration, taskID == task.id, let latest else { return }
            if latest.thread != data?.thread { data = latest }
        }
    }

    @ViewBuilder
    private func row(_ item: RequestThread.Item, data: RequestThreadData, session: LiveAgentSession?) -> some View {
        switch item {
        case .request(let task):
            let request = ChatAttachment.splitPrompt(task.body)
            RequestBubble(
                text: request.text.isEmpty && request.pastes.isEmpty ? task.title : request.text,
                date: task.createdAt,
                attachments: request.pastes.compactMap { paste in
                    guard case .pastedText(let id, let index, let text) = paste else { return nil }
                    return .pastedText(id: id, index: index, text: text)
                }
            )
        case .message(let message):
            if message.id != nil {
                messageRow(message, data: data, session: session)
                    .contextMenu {
                        Button("Copy Link to Message") { workspace.copyLink(to: task, message: message) }
                    }
            } else {
                messageRow(message, data: data, session: session)
            }
        case .runStarted(let run):
            AgentBubble(role: data.ownerRole, name: data.ownerName, date: run.startedAt) {
                Text("Started the run.").font(.system(size: 14))
                RunCard(run: live(run), timeline: run.id.flatMap { data.timelines[$0] }, agentCount: agentCount(run))
            }
        case .step(let run, let entry):
            StepEvent(entry: entry, needsYou: workspace.stepNeedsYou(entry.status, in: live(run)))
        case .answeredQuestion(let question):
            AnsweredQuestion(item: question)
        case .runEnded(let run):
            FinalStateCard(run: run, reload: reload)
        case .openQuestion(let question):
            QuestionCard(item: question, project: project, reload: reload)
        case .hold(let run):
            let current = live(run)
            if let timeline = run.id.flatMap({ data.timelines[$0] }) {
                if let hold = run.id.flatMap({ workspace.connection.holds[$0] }) {
                    AgentBubble(role: data.ownerRole, name: data.ownerName, date: .now) {
                        Text(holdSentence(hold, run: current, timeline: timeline)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                        HoldCard(run: current, project: project, hold: hold, timeline: timeline, reload: reload)
                    }
                } else if let approval = timeline.approvedEntry {
                    AgentBubble(role: data.ownerRole, name: data.ownerName, date: .now) {
                        Text("You approved it. I’m delivering the work.").font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                        ApprovalCard(run: current, title: approval.title, detail: nil, reload: reload)
                    }
                }
            }
        case .notice(let request):
            ChatRequestCard(item: request)
        case .activity(let line):
            ActivityLineRow(line: line, appearance: activityAppearance(line))
        case .taskCard(let child, let inner):
            TaskCardRow(task: child) { workspace.openChat(id: child.id ?? 0) } content: {
                taskCard(inner, project: childProject(child), data: data)
            }
        }
    }

    @ViewBuilder
    private func taskCard(_ item: RequestThread.Item, project: Project, data: RequestThreadData) -> some View {
        switch item {
        case .openQuestion(let question):
            QuestionCard(item: question, project: project, reload: reload)
        case .hold(let run):
            if let timeline = run.id.flatMap({ data.timelines[$0] }) {
                if let hold = run.id.flatMap({ workspace.connection.holds[$0] }) {
                    Text(holdSentence(hold, run: run, timeline: timeline)).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
                    HoldCard(run: run, project: project, hold: hold, timeline: timeline, reload: reload)
                } else if let approval = timeline.approvedEntry {
                    ApprovalCard(run: run, title: approval.title, detail: nil, reload: reload)
                }
            }
        case .notice(let request):
            ChatRequestCard(item: request)
        case .message(let message) where message.kind == .permission:
            PermissionCard(card: message, project: project)
        default:
            EmptyView()
        }
    }

    private func childProject(_ child: Chat) -> Project {
        child.projectId == project.id ? project : (try? workspace.database.project(id: child.projectId)) ?? project
    }

    private func activityAppearance(_ line: TaskActivityLine) -> RoleAppearance {
        guard let agent = workspace.agentSessions(in: project).first(where: { $0.agent.id == line.agentId })?.agent else { return .claude }
        return RoleAppearance(role: workspace.role(for: agent, in: project))
    }

    @ViewBuilder
    private func messageRow(_ message: ChatMessage, data: RequestThreadData, session: LiveAgentSession?) -> some View {
        switch message.kind {
        case .user:
            RequestBubble(text: message.text, date: message.createdAt, attachments: message.storedAttachments, isQueued: isQueued(message, session: session))
        case .agent:
            AgentBubble(role: data.ownerRole, name: data.ownerName, date: message.createdAt) {
                ChatText(message.text)
            }
        case .proposal:
            let document = spec.flatMap { ProposalCard.attachedSpec($0, to: message) }
            ProposalCard(
                proposal: message, project: project, spec: document.flatMap { _ in spec }, document: document,
                hasActiveRun: data.hasActiveRun, isRequestClosed: task.isClosed
            )
        case .specFeedback:
            SpecFeedbackBubble(message: message) { workspace.openSpecTab(for: task, in: project) }
        case .specDraft:
            let draftId = message.specDraft?.draftId
            SpecCard(card: message, task: task, project: project, spec: draftId == nil ? spec?.document : workspace.specDraft(for: task, draftId: draftId)?.document, hasActiveRun: data.hasActiveRun)
        case .note:
            ChatNote(text: message.text)
        case .permission:
            PermissionCard(card: message, project: project)
        case .setupProposal:
            SetupProposalCard(card: message, project: project)
        case .repoRating:
            RepoRatingCard(card: message, task: task, project: project)
        }
    }

    private func isQueued(_ message: ChatMessage, session: LiveAgentSession?) -> Bool {
        guard let id = message.id else { return false }
        return session?.queuedMessageIds.contains(id) ?? false
    }

    private func live(_ run: Run) -> Run {
        run
    }

    private func agentCount(_ run: Run) -> Int {
        workspace.agentSessions(in: project).filter { $0.agent.runId == run.id && $0.agent.taskId == nil }.count
    }

    private func holdSentence(_ hold: RunHold, run: Run, timeline: RunTimeline) -> String {
        let step = workspace.currentStepTitle(of: run) ?? "the next step"
        switch hold.reason {
        case _ where RunEngine.isFailedFinish(hold) && timeline.approvedEntry != nil:
            return "Delivering the approved work failed. Approve again to retry, or request changes."
        case .approval: return "It’s ready for your approval at “\(step)”."
        case .loopLimit: return "The work keeps going back and forth. Tell me whether to try once more."
        case .stepFailed, .timedOut: return "“\(step)” didn’t finish. Retry it, or stop the run."
        case .gates: return "The gates found things you need to decide on: continue, or send the work back."
        case .planLimit: return "A plan limit is nearly used up. Resume anyway, or stop the run."
        }
    }
}

/// Isolates observation of streaming `transcript.liveEntry` updates into a leaf container so
/// streaming tokens do not invalidate `RequestChat.body` (which owns the full message list).
private struct RequestChatFollowContainer<Content: View>: View {
    let session: LiveAgentSession?
    let working: [LiveAgentSession]
    let itemsKey: RequestChat.ItemsKey
    let deliveringIDs: [UUID]
    let isThinking: Bool
    let sendCount: Int
    let revealCount: Int
    let content: Content

    init(
        session: LiveAgentSession?,
        working: [LiveAgentSession],
        itemsKey: RequestChat.ItemsKey,
        deliveringIDs: [UUID],
        isThinking: Bool,
        sendCount: Int,
        revealCount: Int,
        @ViewBuilder content: () -> Content
    ) {
        self.session = session
        self.working = working
        self.itemsKey = itemsKey
        self.deliveringIDs = deliveringIDs
        self.isThinking = isThinking
        self.sendCount = sendCount
        self.revealCount = revealCount
        self.content = content()
    }

    var body: some View {
        content.followsBottom(
            of: FollowSignature(
                items: itemsKey,
                delivering: deliveringIDs,
                isThinking: isThinking,
                entries: [session.flatMap { $0.isRunning || $0.isQueued ? Self.latestEntry(of: $0) : nil }] + working.map(Self.latestEntry)
            ),
            jumpingOn: sendCount,
            releasingOn: revealCount
        )
    }

    private struct FollowSignature: Equatable {
        let items: RequestChat.ItemsKey
        let delivering: [UUID]
        let isThinking: Bool
        let entries: [TranscriptEntry?]
    }

    private static func latestEntry(of session: LiveAgentSession) -> TranscriptEntry? {
        session.transcript.liveEntry ?? session.transcript.entries.last
    }
}

struct ChatText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        MarkdownText(text: text, fontSize: 14)
    }
}

struct ThinkingRow: View {
    let role: RoleDefinition?
    let name: String
    var session: LiveAgentSession? = nil

    var body: some View {
        let activity = session.map { TranscriptLayout.activity($0.transcript.entries, live: $0.transcript.liveEntry) } ?? .working
        let root = session.flatMap { $0.transcript.session?.cwd ?? $0.agent.worktreePath }
        HStack(alignment: activity.isReply ? .top : .center, spacing: 12) {
            RobotFace(kind: role.map { RobotFace.Kind(icon: $0.icon) } ?? .commander, size: 20, lookingAside: true)
            SessionActivityView(activity: activity, name: name, root: root)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.snappy(duration: 0.2), value: activity.phase)
        }
        .accessibilityElement(children: activity.isReply ? .contain : .combine)
    }
}

extension SessionActivity {
    func summary(relativeTo root: String?) -> String {
        switch self {
        case .working: "working"
        case .replying: "writing a reply"
        case .thinking: "thinking"
        case .tool(let tool): "\(tool.name) \(tool.target(relativeTo: root))"
        }
    }

    var isReply: Bool {
        if case .replying = self { return true }
        return false
    }

    var phase: Int {
        switch self {
        case .working: 0
        case .replying: 1
        case .thinking: 2
        case .tool: 3
        }
    }
}

struct ClearingNotice: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let agents: [Agent]

    var body: some View {
        if !agents.isEmpty {
            Text("Starting this run clears \(workspace.database.previousRunSummary(of: agents))")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .help(agents.map { workspace.displayName(of: $0) }.joined(separator: ", "))
        }
    }
}

private struct StepEvent: View {
    let entry: RunTimeline.Entry
    let needsYou: Bool

    var body: some View {
        StepRow(entry: entry, needsYou: needsYou)
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .background(Tokens.hover, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
    }
}

private struct AnsweredQuestion: View {
    @Environment(AppModel.self) private var model
    let item: ChatRequest

    var body: some View {
        let form = QuestionForm(item: item)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.bubble").font(.system(size: 11)).foregroundStyle(Theme.secondaryText).accessibilityHidden(true)
                Text(item.status == .answered ? "\(item.title) — you answered" : "\(item.title) — dismissed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(form.isMultiStep ? form.questions.enumerated().map { "\($0.offset + 1). \($0.element.question)" }.joined(separator: "\n") : form.questions.first?.question ?? item.body)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(6)
                .textSelection(.enabled)
            if let response = item.response, !response.isEmpty {
                Text(response)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.hover, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
    }
}

struct RequestBubble: View {
    let text: String
    let date: Date
    var isQueued = false
    private let attachments: [SentAttachment]

    init(text: String, date: Date, attachments: [StoredChatAttachment] = [], isQueued: Bool = false) {
        self.text = text
        self.date = date
        self.isQueued = isQueued
        self.attachments = attachments.map(SentAttachment.init)
    }

    init(delivering send: DeliveringSend) {
        text = send.message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        date = send.date
        attachments = send.message.attachments.map(SentAttachment.init)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !attachments.isEmpty {
                SentAttachments(attachments: attachments)
            }
            if !text.isEmpty {
                Text(Self.linked(text))
                    .font(.system(size: 14.5))
                    .lineSpacing(4)
                    .foregroundStyle(Tokens.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Tokens.bubble, in: .rect(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("You: \(text)")
            }
            if isQueued {
                QueuedMark()
            }
        }
        .help(date.formatted(date: .abbreviated, time: .shortened))
        .frame(maxWidth: Tokens.Size.transcript * 0.8, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: attachments.isEmpty ? .combine : .contain)
    }

    static func linked(_ text: String) -> AttributedString {
        var linked = MarkdownText.linkingChatLinks(AttributedString(text))
        for run in linked.runs where run.link != nil {
            linked[run.range].foregroundColor = Tokens.link
            linked[run.range].underlineStyle = .single
        }
        return linked
    }
}

private struct QueuedMark: View {
    var body: some View {
        Label("Queued", systemImage: "clock")
            .font(.system(size: 11))
            .foregroundStyle(Tokens.text3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Queued, not read yet")
    }
}

struct AgentBubble<Content: View>: View {
    @Environment(AppModel.self) private var model
    let role: RoleDefinition?
    let name: String
    let date: Date
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RobotFace(kind: role.map { RobotFace.Kind(icon: $0.icon) } ?? .commander, size: 20)
                Text(name).fontWeight(.semibold).foregroundStyle(Tokens.text)
                if let modelName = role.map({ model.modelTitle($0.model) }) {
                    Text("· \(modelName)").foregroundStyle(Tokens.text2)
                }
                Text("· \(date.formatted(date: .omitted, time: .shortened))").foregroundStyle(Tokens.text3)
            }
            .font(.system(size: 13))
            .help(date.formatted(date: .abbreviated, time: .shortened))
            content
                .font(.system(size: 14.5))
                .lineSpacing(5)
                .foregroundStyle(Tokens.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChatNote: View {
    let text: String

    var body: some View {
        Label {
            Text(RequestBubble.linked(text))
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } icon: {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiaryText)
        }
        .accessibilityLabel("Note: \(text)")
    }
}
