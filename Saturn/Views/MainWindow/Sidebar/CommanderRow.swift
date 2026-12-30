import SaturnCore
import SaturnUI
import SwiftUI

struct CommanderRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    var title: String?
    var subtitle: String?
    @State private var isHovered = false

    var body: some View {
        let title = title ?? project.name
        let subtitle = subtitle ?? Self.location(of: workspace)
        let main = workspace.mainChat(in: project)
        let badge = workspace.commanderBadge(in: project)
        let isSelected = main?.id.map { model.activePage?.kind.shows(chat: $0, on: workspace.id) == true } ?? false
        HStack(spacing: 2) {
            Button { workspace.openMainChat(in: project) } label: {
                CommanderRowLabel(title: title, subtitle: subtitle, badge: badge, openTitle: Self.opensProjectPage(project) ? { workspace.openProject(project) } : nil, backgroundJobs: main.flatMap { workspace.ownerSession(for: $0) }?.backgroundJobs.count ?? 0, appsRunning: workspace.hasActiveApp(in: project))
            }
            .buttonStyle(.plain)
            HistoryMenu(project: project)
        }
        .background(isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
        .onHover { isHovered = $0 }
        .contextMenu { ChatHistoryItems(project: project) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), \(subtitle)\(badge == .needsYou ? ", a task needs you" : badge == .readyToMerge ? ", a task is ready to merge" : badge == .unread ? ", new task updates" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static func opensProjectPage(_ project: Project) -> Bool {
        !project.isGlobal
    }

    static func location(of workspace: DaemonWorkspace) -> String {
        location(remoteHost: workspace.isRemote ? workspace.displayName : nil)
    }

    static func location(remoteHost: String?) -> String {
        guard let remoteHost else { return "Local" }
        let host = remoteHost.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "SSH" : "SSH · \(host)"
    }
}

struct CommanderRowLabel: View {
    let title: String
    let subtitle: String
    let badge: CommanderBadge
    var openTitle: (() -> Void)? = nil
    var needsYou = 0
    var running = 0
    var backgroundJobs = 0
    var appsRunning = false

    var body: some View {
        HStack(spacing: 9) {
            CommanderGlyph(badge: badge, needsYou: needsYou, running: running, appsRunning: appsRunning)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if let openTitle {
                        TitleButton(title: title, weight: titleWeight, open: openTitle)
                    } else {
                        Text(title)
                            .font(.system(size: 13.5, weight: titleWeight))
                            .foregroundStyle(Tokens.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if badge == .needsYou {
                        Text("Needs you").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.need).fixedSize()
                    } else if badge == .readyToMerge {
                        Text("Ready to merge").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.ready).fixedSize()
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            BackgroundJobsBadge(count: backgroundJobs)
        }
        .padding(EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 4))
        .contentShape(.rect)
    }

    private var titleWeight: Font.Weight { badge == .none ? .semibold : .bold }
}

private struct TitleButton: View {
    let title: String
    let weight: Font.Weight
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            Text(title)
                .font(.system(size: 13.5, weight: weight))
                .foregroundStyle(Tokens.text)
                .underline(isHovered)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { isHovered = $0 }
        .help("Open project page")
        .accessibilityLabel("Open \(title) project page")
    }
}

struct CommanderGlyph: View {
    let badge: CommanderBadge
    var needsYou = 0
    var running = 0
    var appsRunning = false

    var body: some View {
        SaturnMark(style: .orbiting, tint: appsRunning ? Tokens.spaceGreen : Tokens.idle, animated: appsRunning)
            .frame(width: 14, height: 14)
            .frame(width: 22, height: 22)
            .background(Tokens.fill, in: .rect(cornerRadius: 7, style: .continuous))
            .overlay(alignment: .topTrailing) { corner }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var corner: some View {
        if needsYou > 0 {
            CountBadge(count: needsYou, color: Tokens.need)
        } else if running > 0 {
            CountBadge(count: running, color: Tokens.build)
        } else if badge != .none {
            Circle()
                .fill(badge.dotColor)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Tokens.side, lineWidth: 1.5))
                .offset(x: 3, y: -3)
        }
    }
}

private struct CountBadge: View {
    let count: Int
    let color: Color

    var body: some View {
        Text("\(count)")
            .font(.system(size: 9, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Tokens.side)
            .padding(.horizontal, 3.5)
            .frame(minWidth: 14, minHeight: 14)
            .background(color, in: Capsule())
            .overlay(Capsule().strokeBorder(Tokens.side, lineWidth: 1.5))
            .fixedSize()
            .offset(x: 6, y: -5)
    }
}

private extension CommanderBadge {
    var dotColor: Color {
        switch self {
        case .needsYou: Tokens.need
        case .readyToMerge: Tokens.ready
        case .unread, .none: Tokens.accent
        }
    }
}

private struct HistoryMenu: View {
    let project: Project
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Tokens.text2)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .help("Earlier chats")
        .accessibilityLabel("Earlier chats")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ChatHistoryPanel(project: project) { isOpen = false }
        }
    }
}

private struct ChatHistoryPanel: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let close: () -> Void

    var body: some View {
        let archived = workspace.archivedChats(in: project)
        VStack(alignment: .leading, spacing: 4) {
            row("New chat", symbol: "square.and.pencil") { workspace.startNewMainChat(in: project) }
            Rectangle().fill(Tokens.hair).frame(height: 1).padding(.vertical, 4)
            Text("History").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Tokens.text3).padding(.horizontal, 8)
            if archived.isEmpty {
                Text("No earlier chats").font(.system(size: 12.5)).foregroundStyle(Tokens.text2).padding(8)
            }
            ForEach(archived.prefix(20), id: \.id) { chat in
                row(chat.title, symbol: "clock.arrow.circlepath", detail: (chat.closedAt ?? chat.updatedAt).formatted(.dateTime.month(.abbreviated).day())) {
                    workspace.openChat(chat)
                }
            }
        }
        .padding(8)
        .frame(width: 280, alignment: .leading)
    }

    private func row(_ title: String, symbol: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.text2).frame(width: 16)
                Text(title).font(.system(size: 13)).foregroundStyle(Tokens.text).lineLimit(1)
                Spacer(minLength: 6)
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(Tokens.text3) }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(HistoryRowStyle())
    }
}

private struct HistoryRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Tokens.hover : .clear, in: .rect(cornerRadius: 7, style: .continuous))
    }
}

struct ChatHistoryItems: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        if CommanderRow.opensProjectPage(project) {
            Button("Open Project Page") { workspace.openProject(project) }
            Button("Open Terminal") { workspace.openRootTerminal(in: project) }
            Divider()
        }
        Button("New chat") { workspace.startNewMainChat(in: project) }
        if !project.isGlobal {
            Button("Explorer") { workspace.openExplorer(in: project) }
        }
        if CommanderRow.opensProjectPage(project) {
            Button("Project Settings") { workspace.openProject(project, section: .settings(.general)) }
        }
        if !project.isGlobal, let id = project.id {
            Divider()
            Button("Environment Variables…") { model.environmentProject = workspace.ref(id) }
            Button("Add Machine…") { model.addMachineProject = workspace.ref(id) }
            if let list = workspace.machines(in: project) {
                ForEach(list.active.filter { !$0.isHome }) { machine in
                    Button("Remove Machine “\(machine.name)”") { workspace.removeLinkedMachine(machine, from: project) }
                }
            }
        }
        let archived = workspace.archivedChats(in: project)
        if !archived.isEmpty {
            Divider()
            Section("History") {
                ForEach(archived.prefix(20), id: \.id) { chat in
                    Button("\(chat.title) · \((chat.closedAt ?? chat.updatedAt).formatted(.dateTime.month(.abbreviated).day()))") {
                        workspace.openChat(chat)
                    }
                }
            }
        }
    }
}

struct TaskParentLink: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let chat: Chat

    var body: some View {
        if let parent = workspace.parentChat(of: chat) {
            Button { workspace.openChat(parent) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.left.up").font(.system(size: 10, weight: .semibold))
                    Text("from").foregroundStyle(Tokens.text2)
                    Text(Self.label(of: parent, global: workspace.project(withID: parent.projectId)?.isGlobal == true)).foregroundStyle(Tokens.link).lineLimit(1)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Tokens.fill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Open the Commander chat this task came from")
            .accessibilityLabel("From Commander chat \(parent.title)")
        }
    }
}

extension TaskParentLink {
    static func label(of parent: Chat, global: Bool) -> String {
        let title = global ? "\(AgentKind.general.name) · All projects" : parent.title
        return parent.isArchived ? "\(title) (history)" : title
    }
}
