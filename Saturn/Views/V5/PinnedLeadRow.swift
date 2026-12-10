import SaturnCore
import SaturnUI
import SwiftUI

struct PinnedLeadRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    var showsProject = true
    @State private var isHovered = false

    var body: some View {
        let main = workspace.mainChat(in: project)
        let badge = workspace.leadBadge(in: project)
        let isSelected = main?.id.map { model.activePage?.kind.shows(chat: $0, on: workspace.id) == true } ?? false
        HStack(spacing: 2) {
            Button { workspace.openMainChat(in: project) } label: {
                HStack(spacing: 9) {
                    leadGlyph(badge)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("Lead")
                                .font(.system(size: 13.5, weight: badge == .none ? .semibold : .bold))
                                .foregroundStyle(Tokens.text)
                            if badge == .needsYou {
                                Text("Needs you").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.need)
                            }
                        }
                        if showsProject {
                            HStack(spacing: 5) {
                                ProjectTile(project: project, size: 12)
                                Text(project.name).lineLimit(1)
                                MachineLabel(workspace: workspace, size: 11)
                            }
                            .font(.system(size: 11.5))
                            .foregroundStyle(Tokens.text2)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 4))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            HistoryMenu(project: project)
        }
        .background(isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
        .onHover { isHovered = $0 }
        .contextMenu { LeadHistoryItems(project: project) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lead chat, \(project.name)\(badge == .needsYou ? ", a task needs you" : badge == .unread ? ", new task updates" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func leadGlyph(_ badge: LeadBadge) -> some View {
        Image(systemName: "sparkles")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Tokens.accent)
            .frame(width: 22, height: 22)
            .background(Tokens.fill, in: .rect(cornerRadius: 7, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if badge != .none {
                    Circle()
                        .fill(badge == .needsYou ? Tokens.need : Tokens.accent)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Tokens.side, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct HistoryMenu: View {
    let project: Project

    var body: some View {
        Menu {
            LeadHistoryItems(project: project)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Tokens.text2)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.trailing, 4)
        .help("Lead chat history")
        .accessibilityLabel("Lead chat history")
    }
}

struct LeadHistoryItems: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        Button("New Lead chat") { workspace.startNewMainChat(in: project) }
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

struct PinnedLeadRows: View {
    @Environment(AppModel.self) private var model
    let filter: String

    var body: some View {
        let projects = model.allOpenProjects.filter { filter == ProjectFilterKey.all || ProjectFilterBar.key($0.workspace, $0.project) == filter }
        if !projects.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(projects, id: \.project.id) { workspace, project in
                    PinnedLeadRow(project: project, showsProject: model.allOpenProjects.count > 1).environment(workspace)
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
                    Text(parent.isArchived ? "\(parent.title) (history)" : parent.title).foregroundStyle(Tokens.link).lineLimit(1)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Tokens.fill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Open the Lead chat this task came from")
            .accessibilityLabel("From Lead chat \(parent.title)")
        }
    }
}
