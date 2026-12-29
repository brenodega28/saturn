import SaturnCore
import SaturnUI
import SwiftUI

struct SidebarProject: Identifiable {
    typealias Entry = ProjectSidebar.ProjectEntry<String, ChatSummary>

    let daemon: DaemonID
    let project: Project
    let remoteHost: String?
    let badge: CommanderBadge
    let isSelected: Bool
    let entry: Entry
    var drafts: [DraftSummary] = []
    var merge = ProjectMerge()

    var id: String { entry.projectId }
    var needsAttention: Bool { entry.rank == 0 || !merge.ready.isEmpty }
    var isRunning: Bool { entry.runningCount > 0 || !merge.queued.isEmpty }
    var rank: Int { needsAttention ? 0 : 1 }
    var openKey: String { ProjectSidebar.openKey(daemonId: daemon.uuidString, projectId: project.id ?? -1) }
    var subtitle: String { CommanderRow.location(remoteHost: remoteHost) }
    var hasRows: Bool { !entry.chats.isEmpty || !drafts.isEmpty || !merge.isEmpty }
}

struct ProjectsHead: View {
    let needsYouOnly: Bool
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(needsYouOnly ? "Needs you" : "Projects")
            Text("\(count)").fontWeight(.regular).foregroundStyle(Tokens.text3)
            Spacer(minLength: 4)
            Text(needsYouOnly ? "Tap again to show all" : "Active first").fontWeight(.regular).foregroundStyle(Tokens.text3)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Tokens.text2)
        .lineLimit(1)
        .padding(EdgeInsets(top: 14, leading: 8, bottom: 6, trailing: 8))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct NeedsYouToggle: View {
    let count: Int
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 13, weight: .semibold))
                Text("\(count)").monospacedDigit()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(isOn ? Tokens.side : Tokens.need)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(isOn ? Tokens.need : Tokens.need.opacity(0.09), in: .rect(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Tokens.need.opacity(0.38)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isOn ? "Show all projects" : "Only what needs you")
        .accessibilityLabel("Needs you, \(count)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

struct ProjectSectionView<Rows: View>: View {
    let project: SidebarProject
    let forceOpen: Bool
    let openCommander: () -> Void
    let openProject: (() -> Void)?
    let openTerminal: (() -> Void)?
    let rows: Rows
    @AppStorage private var stored: Bool?

    init(project: SidebarProject, forceOpen: Bool, openCommander: @escaping () -> Void, openProject: (() -> Void)?, openTerminal: (() -> Void)?, @ViewBuilder rows: () -> Rows) {
        self.project = project
        self.forceOpen = forceOpen
        self.openCommander = openCommander
        self.openProject = openProject
        self.openTerminal = openTerminal
        self.rows = rows()
        _stored = AppStorage(project.openKey, store: AppDefaults.store)
    }

    private var isOpen: Bool {
        forceOpen || (stored ?? ProjectSidebar.opensByDefault(attention: project.needsAttention, running: project.isRunning))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProjectRow(project: project, isOpen: isOpen, open: openCommander, openProject: openProject, openTerminal: openTerminal) {
                withAnimation(.snappy(duration: 0.2)) { stored = !isOpen }
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 1) {
                    if project.hasRows {
                        rows
                    } else {
                        EmptyProjectHint(openCommander: openCommander)
                    }
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Tokens.hair).frame(width: 1) }
                .padding(.leading, 10)
            }
        }
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(project.project.name)
    }
}

struct ProjectRow: View {
    let project: SidebarProject
    let isOpen: Bool
    let open: () -> Void
    var openProject: (() -> Void)? = nil
    var openTerminal: (() -> Void)? = nil
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 9) {
                    CommanderGlyph(badge: project.badge, needsYou: project.entry.needsYouCount, running: project.entry.runningCount)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(project.project.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Tokens.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 5) {
                            Image(systemName: project.remoteHost == nil ? "laptopcomputer" : "server.rack").font(.system(size: 9.5))
                            Text(project.subtitle).lineLimit(1).truncationMode(.tail)
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text3)
                    }
                    Spacer(minLength: 4)
                    if !isOpen { MergeBadge(count: project.merge.queued.count) }
                }
                .padding(EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 4))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityHint("Opens the Commander chat")
            Button(action: toggle) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Tokens.text3)
                    .frame(width: 24, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 2)
            .help(isOpen ? "Collapse" : "Expand")
            .accessibilityLabel(isOpen ? "Collapse \(project.project.name)" : "Expand \(project.project.name)")
            if let openProject {
                Button(action: openProject) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Tokens.text3)
                        .frame(width: 24, height: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                .help("Open \(project.project.name) project page")
                .accessibilityLabel("Open \(project.project.name) project page")
            }
            if let openTerminal {
                Button(action: openTerminal) {
                    Image(systemName: "terminal")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Tokens.text3)
                        .frame(width: 24, height: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                .help("Open a terminal in \(project.project.name)")
                .accessibilityLabel("Open a terminal in \(project.project.name)")
            }
        }
        .background(project.isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(project.isSelected ? .isSelected : [])
    }

    private var accessibilityTitle: String {
        var parts = [project.project.name, project.subtitle]
        if project.entry.needsYouCount > 0 { parts.append("\(project.entry.needsYouCount) need you") }
        if project.entry.runningCount > 0 { parts.append("\(project.entry.runningCount) running") }
        if !isOpen, !project.merge.queued.isEmpty { parts.append("\(project.merge.queued.count) in the merge queue") }
        return parts.joined(separator: ", ")
    }
}

private struct EmptyProjectHint: View {
    let openCommander: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text("No active task · ").foregroundStyle(Tokens.text3)
            Button("Chat with Commander", action: openCommander)
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.link)
                .accessibilityLabel("Chat with this project's Commander")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

struct TaskChatRowLabel<Title: View>: View {
    let summary: ChatSummary
    let crew: RoleAppearance?
    var machineName: String?
    var backgroundJobs = 0
    let title: Title

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            StageGlyph(stage: summary.stage).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if summary.isUnread {
                        Circle().fill(Tokens.accent).frame(width: 7, height: 7).accessibilityLabel("New activity")
                    }
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    Text(ChatTime.label(summary.lastActivity))
                        .font(.system(size: 11))
                        .foregroundStyle(Tokens.text3)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    if !summary.waitingOn.isEmpty {
                        WaitingBadge(waitingOn: summary.waitingOn)
                        Text("·").foregroundStyle(Tokens.text3)
                    }
                    if let state = summary.queueEntry?.state {
                        Text(state.title).fontWeight(.semibold).foregroundStyle(state.color).fixedSize()
                        Text("·").foregroundStyle(Tokens.text3)
                    }
                    if let cost = ChatCost.label(summary.costUSD) {
                        Text(cost).font(Tokens.mono(11)).fixedSize()
                        Text("·").foregroundStyle(Tokens.text3)
                    }
                    TaskDurationText(chat: summary.chat)
                    if let machineName {
                        Text("·").foregroundStyle(Tokens.text3)
                        TaskMachineLabel(name: machineName)
                    }
                    Spacer(minLength: 4)
                    BackgroundJobsBadge(count: backgroundJobs)
                    ProviderBadges(summary.chat.badgeProviders)
                    if let crew {
                        AgentAvatar(size: 16, appearance: crew).help("The crew is working")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text2)
            }
        }
        .padding(EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8))
    }
}

extension TaskChatRowLabel where Title == TaskChatTitle {
    init(summary: ChatSummary, crew: RoleAppearance?, machineName: String? = nil, backgroundJobs: Int = 0) {
        self.init(summary: summary, crew: crew, machineName: machineName, backgroundJobs: backgroundJobs, title: TaskChatTitle(summary: summary))
    }
}

private struct TaskDurationText: View {
    let chat: Chat

    var body: some View {
        if TaskDuration.end(of: chat) == nil {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                text(now: context.date)
            }
        } else {
            text(now: .now)
        }
    }

    private func text(now: Date) -> some View {
        Text(TaskDuration.label(TaskDuration.interval(of: chat, now: now))).lineLimit(1).fixedSize()
    }
}

struct TaskChatTitle: View {
    let summary: ChatSummary

    var body: some View {
        Text(summary.chat.title)
            .font(.system(size: 13.5, weight: summary.isUnread ? .bold : summary.stage == .finished ? .medium : .semibold))
            .foregroundStyle(Tokens.text)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

struct TaskChatRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let summary: ChatSummary
    @State private var isHovered = false
    @State private var isRenaming = false
    @State private var draftTitle = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            SubtaskDisclosure(summary: summary)
        }
    }

    @ViewBuilder private var row: some View {
        let isSelected = summary.chat.id.map { model.activePage?.kind.shows(chat: $0, on: summary.daemon) == true } ?? false
        Button { workspace.openChat(summary.chat) } label: {
            TaskChatRowLabel(summary: summary, crew: crew, machineName: workspace.machineLabel(of: summary.chat), backgroundJobs: workspace.ownerSession(for: summary.chat)?.backgroundJobs.count ?? 0, title: title)
                .background(isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu { ChatRowMenu(chat: summary.chat, rename: startRename) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(summary.chat.title), \(summary.statusTitle)\(ChatCost.label(summary.costUSD).map { ", \($0) spent" } ?? ""), \(durationDescription)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var title: some View {
        if isRenaming {
            TextField("Chat name", text: $draftTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .semibold))
                .focused($renameFocused)
                .onSubmit(commitRename)
                .onExitCommand { isRenaming = false }
        } else {
            TaskChatTitle(summary: summary)
        }
    }

    private var durationDescription: String {
        let label = TaskDuration.label(TaskDuration.interval(of: summary.chat, now: .now))
        return TaskDuration.end(of: summary.chat) == nil ? "running for \(label)" : "took \(label)"
    }

    private var crew: RoleAppearance? {
        summary.workers.first { $0.status == .working || $0.status == .reviewing }
            .map { RoleAppearance(role: workspace.role(for: $0, in: summary.project)) }
    }

    private func startRename() {
        draftTitle = summary.chat.title
        isRenaming = true
        renameFocused = true
    }

    private func commitRename() {
        isRenaming = false
        guard draftTitle.trimmingCharacters(in: .whitespaces) != summary.chat.title else { return }
        workspace.renameChat(summary.chat, to: draftTitle)
    }
}

struct FinishedRow: View {
    let finished: Int
    let closed: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy))
                Text("Finished")
                Text("\(finished)").fontWeight(.regular).foregroundStyle(Tokens.text3)
                Spacer(minLength: 4)
                Text("Closed \(closed) ›").fontWeight(.regular)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Tokens.text2)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Finished and closed chats")
        .accessibilityLabel("Finished \(finished), closed \(closed)")
        .accessibilityHint("Opens the history")
    }
}
