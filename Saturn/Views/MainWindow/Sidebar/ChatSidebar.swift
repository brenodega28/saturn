import SaturnCore
import SaturnUI
import SwiftUI

private struct GeneralTrigger: Equatable {
    let connected: Bool
    let upgrade: Bool
}

struct ChatSidebar: View {
    @Environment(AppModel.self) private var model
    @AppStorage(ProjectSidebar.needsYouOnlyKey, store: AppDefaults.store) private var needsYouOnly = false

    var body: some View {
        let summaries = model.chatSummaries()
        let groups = ChatGroup.groupedTasks(summaries.open, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        let split = ProjectMerge.split(summaries.open) { Self.key($0.daemon, $0.project.id) }
        let sections = sidebarSections(split.rest, merge: split.byProject)
        let majorTasks = MajorTaskGroups(open: summaries.open, closed: summaries.closed)
        VStack(alignment: .leading, spacing: 0) {
            SidebarHeader()
            HStack(spacing: 6) {
                SearchChatsButton()
                NeedsYouToggle(count: sections.needsYouTotal, isOn: $needsYouOnly)
            }
            .padding(.bottom, 8)
            GeneralRow()
            if model.hasOpenProjects {
                ProjectsHead(needsYouOnly: needsYouOnly, count: sections.projects.count)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sections.projects) { LiveProjectSection(project: $0, majorTasks: majorTasks, needsYouOnly: needsYouOnly) }
                    }
                }
                .scrollIndicators(.never)
            } else {
                SidebarEmptyState(
                    title: "No projects yet",
                    message: "Add a folder on this Mac or on an SSH host. Chats and workers live inside a project.",
                    action: "Add project"
                ) { model.isOpenPanelPresented = true }
                Spacer(minLength: 0)
            }
            FinishedHistory(finished: groups[.finished] ?? [], closed: ChatGroup.sidebarRows(summaries.closed, chat: \.chat))
            SidebarMachines()
            ForEach(model.systemAlerts) { SidebarAlertCard(alert: $0).padding(.top, 6) }
            SidebarFooter()
        }
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 10, trailing: 10))
        .frame(width: Tokens.Size.sidebar)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.side)
        .overlay(alignment: .trailing) { Rectangle().fill(Tokens.hair).frame(width: 1) }
        .task(id: GeneralTrigger(connected: model.local.isConnected, upgrade: model.local.needsDaemonUpgrade)) {
            await model.local.ensureGeneralChat()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("General and project chats")
        .onChange(of: model.attentionCount(summaries.open), initial: true) { _, count in model.updateDockBadge(attention: count) }
    }

    private func sidebarSections(_ open: [ChatSummary], merge: [String: ProjectMerge]) -> (projects: [SidebarProject], needsYouTotal: Int) {
        let projects = model.allOpenProjects.filter { !$0.workspace.isLinkedMember($0.project) }
        let result = ProjectSidebar.sections(
            projects: projects, chats: open, needsYouOnly: needsYouOnly,
            projectLastActivity: { $0.workspace.lastUsed($0.project) },
            projectId: { Self.key($0.workspace.id, $0.project.id) }, name: \.project.name,
            chatProject: { Self.key($0.daemon, $0.project.id) },
            chat: \.chat, stage: \.stage, lastActivity: \.lastActivity
        )
        let byKey = Dictionary(projects.map { (Self.key($0.workspace.id, $0.project.id), $0) }, uniquingKeysWith: { first, _ in first })
        let drafts = needsYouOnly ? [:] : Dictionary(grouping: model.draftSummaries(), by: { Self.key($0.daemon, $0.project.id) })
        let rows = result.projects.compactMap { entry -> SidebarProject? in
            guard let (workspace, project) = byKey[entry.projectId] else { return nil }
            let main = workspace.mainChat(in: project)
            return SidebarProject(
                daemon: workspace.id, project: project, remoteHost: workspace.isRemote ? workspace.displayName : nil,
                badge: workspace.commanderBadge(in: project),
                isSelected: main?.id.map { model.activePage?.kind.shows(chat: $0, on: workspace.id) == true } ?? false,
                entry: entry,
                drafts: (drafts[entry.projectId] ?? []).sorted { ($0.draft.updatedAt, $0.id) > ($1.draft.updatedAt, $1.id) },
                merge: merge[entry.projectId] ?? ProjectMerge(),
                appsRunning: workspace.hasActiveApp(in: project)
            )
        }
        let ordered = ProjectSidebar.ordered(rows, attention: \.needsAttention, lastActivity: { $0.entry.lastActivity }, name: { $0.project.name })
        return (ordered, result.needsYouTotal)
    }

    private static func key(_ daemon: DaemonID, _ projectID: Int64?) -> String {
        ProjectFilterKey.make(daemon: daemon, projectID: projectID)
    }
}

private struct LiveProjectSection: View {
    @Environment(AppModel.self) private var model
    let project: SidebarProject
    let majorTasks: MajorTaskGroups
    let needsYouOnly: Bool

    @ViewBuilder private func taskRow(_ summary: ChatSummary) -> some View {
        if let group = majorTasks.group(for: summary) {
            MajorTaskRow(group: group)
        } else {
            TaskChatRow(summary: summary)
        }
    }

    var body: some View {
        if let workspace = model.workspace(for: project.daemon) {
            ProjectSectionView(
                project: project, forceOpen: needsYouOnly,
                openCommander: { workspace.openMainChat(in: project.project) }
            ) {
                ProjectMergeGroups(merge: ProjectMerge(queued: majorTasks.topLevel(project.merge.queued), ready: majorTasks.topLevel(project.merge.ready))) { taskRow($0) }
                ForEach(majorTasks.topLevel(project.entry.chats)) { taskRow($0) }
                ForEach(project.drafts) { DraftRow(summary: $0) }
            }
            .contextMenu { ChatHistoryItems(project: project.project) }
            .environment(workspace).actionTracker(workspace)
        }
    }
}

private struct SidebarHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 2) {
            Spacer()
            AddProjectButton()
            NewChatButton { SidebarIconLabel(symbol: "square.and.pencil") }
                .buttonStyle(.plain)
                .help("New chat (⌘N)")
                .accessibilityLabel("New chat with the Commander")
                .popover(isPresented: $model.isNewChatPickerShown, arrowEdge: .bottom) {
                    NewChatPicker()
                }
        }
        .frame(height: 30)
        .padding(EdgeInsets(top: 4, leading: 6, bottom: 10, trailing: 0))
    }
}

struct SidebarIconLabel: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Tokens.text2)
            .frame(width: 30, height: 30)
            .contentShape(.rect)
    }
}

struct SearchFieldLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
            Text("Search")
            Spacer()
            Text("⌘K").font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
        }
        .font(.system(size: 13))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(Tokens.fill, in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
    }
}

private struct SearchChatsButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame: CGRect = .zero

    private var isFlying: Bool {
        model.isPalettePresented && model.paletteEntrance.isFlight
    }

    var body: some View {
        Button { model.openPalette(entrance: entrance) } label: { SearchFieldLabel() }
            .buttonStyle(.plain)
            .opacity(isFlying ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RootView.space)) } action: { frame = $0 }
            .help("Search chats, projects and commands (⌘K)")
    }

    private var entrance: PaletteEntrance {
        reduceMotion || frame.isEmpty ? .fade : .flight(from: frame)
    }
}

private struct SidebarEmptyState: View {
    let title: String
    let message: String
    let action: String
    let perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Tokens.text)
            Text(message).font(.system(size: 13)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform).buttonStyle(PrimaryPillStyle()).padding(.top, 4)
        }
        .padding(14)
    }
}

struct DraftRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let summary: DraftSummary
    @State private var isHovered = false

    var body: some View {
        let draft = summary.draft
        let isSelected = model.activePage?.kind.draftID == draft.id
        Button { workspace.openDraft(draft) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(draft.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ChatTime.label(draft.updatedAt))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text2)
                        .opacity(isHovered ? 0 : 1)
                }
                if !draft.preview.isEmpty {
                    Text(draft.preview)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.pencil").font(.system(size: 10, weight: .semibold))
                        Text("Draft")
                    }
                    .foregroundStyle(Tokens.text2)
                    MachineLabel(workspace: workspace, size: 11.5)
                    Spacer(minLength: 4)
                }
                .font(.system(size: 12))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button { workspace.deleteDraft(draft) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Tokens.text2)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Delete draft")
                .accessibilityLabel("Delete draft")
                .padding(EdgeInsets(top: 7, leading: 0, bottom: 0, trailing: 8))
            }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Delete draft", role: .destructive) { workspace.deleteDraft(draft) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Delete draft") { workspace.deleteDraft(draft) }
        .accessibilityLabel("\(draft.title), draft, \(summary.project.name)\(draft.preview.isEmpty ? "" : ", \(draft.preview)")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ChatRowMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let chat: Chat
    let rename: () -> Void

    var body: some View {
        Button("Rename", action: rename)
        if !chat.isClosed, let project = workspace.project(withID: chat.projectId) {
            if !chat.isFinished { Button("Mark as finished") { workspace.finishChat(chat) } }
            Button("Resolve") { Task { await workspace.closeRequest(chat, as: .done, in: project) } }
            Button("Close") { Task { await workspace.closeRequest(chat, as: .dropped, in: project) } }
        }
        if chat.isClosed || chat.isFinished {
            Button("Reopen") { workspace.reopenChat(chat) }
        }
        Divider()
        Button("Copy link to chat") { workspace.copyLink(to: chat) }
        Divider()
        Button("Delete…", role: .destructive) { model.pendingChatDeletion = DaemonChat(daemon: workspace.id, chat: chat) }
    }
}

struct ClosedChatRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let summary: ChatSummary
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button { workspace.openChat(summary.chat) } label: {
                HStack(spacing: 6) {
                    Text(summary.chat.title).lineLimit(1).foregroundStyle(Tokens.text2)
                    Text("· \(summary.chat.closeReason?.title ?? "Closed") · \((summary.chat.closedAt ?? summary.lastActivity).formatted(.dateTime.month(.abbreviated).day()))")
                        .foregroundStyle(Tokens.text3)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isHovered {
                ActionButton("Reopen", key: ActionKey.reopen(summary.chat)) { workspace.reopenChat(summary.chat) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Tokens.link)
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
        .contextMenu { ChatRowMenu(chat: summary.chat, rename: {}) }
    }
}

struct WorkerStack: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let workers: [Agent]
    let project: Project
    var size: CGFloat = 18

    var body: some View {
        if !workers.isEmpty {
            HStack(spacing: 6) {
                HStack(spacing: -5) {
                    ForEach(workers.prefix(3), id: \.id) { agent in
                        AgentAvatar(size: size, appearance: RoleAppearance(role: workspace.role(for: agent, in: project)), isFailing: agent.status == .failed)
                            .background(Tokens.side, in: .rect(cornerRadius: size * 0.33))
                            .help(workspace.displayName(of: agent, in: project))
                    }
                }
                if workers.count > 3 {
                    Text("+\(workers.count - 3)").font(Tokens.mono(10.5)).foregroundStyle(Tokens.text2)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(workers.count) worker\(workers.count == 1 ? "" : "s")")
        }
    }
}

struct ProjectTile: View {
    let project: Project
    var size: CGFloat = 18

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Self.gradient(for: project.name))
            .frame(width: size, height: size)
            .overlay {
                Text(project.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.58, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }

    static let palettes: [(UInt32, UInt32)] = [(0x4A90FF, 0x1F5FD1), (0xB57BFF, 0x7B3FD9), (0x5AD8C4, 0x1A8F80), (0x3FD487, 0x1E8F55), (0xFFB547, 0xD9740A), (0xE58A69, 0xB0532F)]

    static func gradient(for name: String) -> LinearGradient {
        let index = Int(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }) % palettes.count
        let (top, bottom) = palettes[index]
        return LinearGradient(colors: [Color(hex: top), Color(hex: bottom)], startPoint: .top, endPoint: .bottom)
    }
}

enum ChatTime {
    static func label(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

enum ChatCost {
    static func label(_ costUSD: Double) -> String? {
        let text = costUSD.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        return costUSD > 0 && text != "$0.00" ? text : nil
    }
}

struct PrimaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Tokens.primaryForeground)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Tokens.primaryBackground.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}

struct SecondaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryPillBody(configuration: configuration)
    }
}

private struct SecondaryPillBody: View {
    @Environment(\.isEnabled) private var isEnabled
    let configuration: ButtonStyleConfiguration

    var body: some View {
        configuration.label
            .font(.system(size: 13.5))
            .foregroundStyle(Tokens.text)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .overlay(Capsule().strokeBorder(Tokens.hair2))
            .background(configuration.isPressed ? Tokens.hover : .clear, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

private struct WorkspaceScope: ViewModifier {
    @Environment(AppModel.self) private var model
    let daemon: DaemonID?

    func body(content: Content) -> some View {
        if let workspace = daemon.flatMap(model.workspace(for:)) {
            content.environment(workspace).actionTracker(workspace)
        } else {
            content
        }
    }
}

extension View {
    func inWorkspace(_ daemon: DaemonID?) -> some View {
        modifier(WorkspaceScope(daemon: daemon))
    }
}
