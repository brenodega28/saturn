import SaturnCore
import SaturnUI
import SwiftUI

struct AgentsView: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let worktreeCount: Int
    let openWorktrees: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                intro
                LazyVGrid(columns: Self.columns, spacing: 12) {
                    ForEach(workspace.definedAgents(in: project)) { DefinedAgentCard(agent: $0, project: project) }
                }
                if worktreeCount > 0 {
                    Button("\(worktreeCount) worktrees in .crew/ — Debug › Worktrees…", action: openWorktrees)
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
            }
            .padding(.bottom, 12)
        }
    }

    private var intro: some View {
        SectionIntro(title: "Agents", subtitle: "Who can work in \(project.name). Each task’s Pilot decides who to start; you decide who exists and what they may do.") {
            if workspace.agentSessions(in: project).contains(where: { $0.isRunning || $0.isQueued }) {
                ActionButton("Pause all", key: ActionKey.pauseAll(project)) { workspace.pauseAllAgents(in: project) }
                    .buttonStyle(CompactSecondaryPillStyle())
                    .help("Pause every working or queued agent in \(project.name) (⇧⌘P)")
            }
            Button {
                model.isNewAgentPresented = true
            } label: {
                Label("New agent", systemImage: "plus")
            }
            .buttonStyle(CompactPrimaryPillStyle())
        }
    }

    private static let columns = [GridItem(.adaptive(minimum: 340), spacing: 12, alignment: .top)]
}

private struct DefinedAgentCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let agent: DefinedAgent
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                AgentAvatar(size: 52, appearance: agent.appearance, isFailing: false)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(agent.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if agent.isProfile { kindBadge }
                    }
                    ModelPicker(selection: agent.model, onSelect: choose)
                        .help("Model for \(agent.name) agents started from now on")
                }
                Spacer(minLength: 8)
            }
            if !agent.description.isEmpty {
                Text(agent.description)
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text)
                    .lineSpacing(2)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !agent.skills.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(agent.skills, id: \.self) { Chip(text: $0) }
                }
            }
            PermissionModePicker(agentName: agent.name, mode: agent.permissionMode) {
                workspace.setPermissionMode($0, for: agent, in: project)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .raisedCard()
        .accessibilityElement(children: .contain)
    }

    private func choose(_ model: String) {
        if let profileID = agent.profileID {
            workspace.setProfileModel(model, profileID: profileID, in: project)
        } else {
            workspace.setRoleModel(model, role: agent.kind, in: project)
        }
    }

    private var kindBadge: some View {
        Text("\(agent.kind.name) profile")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Tokens.accent)
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background(Tokens.selection, in: Capsule())
            .fixedSize()
    }
}

struct Chip: View {
    let text: String
    var foreground: Color = Theme.secondaryText
    var background: Color = Theme.fillRaised

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(background, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

struct AgentControls: View {
    let session: LiveAgentSession
    var compact = false

    var body: some View {
        let status = session.agent.status
        HStack(spacing: compact ? 4 : 8) {
            if session.isRunning || session.isQueued {
                control("Pause", systemImage: "pause.fill", action: session.pause)
                    .disabled(session.isStopping)
            } else if status == .takenOver {
                control("Hand Back", systemImage: "arrow.uturn.left", action: session.handBack)
            } else if session.canResume {
                control("Resume", systemImage: "play.fill", action: session.resume)
            }
            control("Stop", systemImage: "stop.fill", action: session.stop)
                .disabled(!(session.isRunning || session.isQueued) || session.isStopping)
            control("Restart", systemImage: "arrow.clockwise", action: session.restart)
                .disabled(session.isStopping)
        }
    }

    @ViewBuilder
    private func control(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        if compact {
            Button(action: action) {
                Image(systemName: systemImage).frame(width: 30, height: 30).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.white.opacity(0.8))
            .help(title)
            .accessibilityLabel(title)
        } else {
            Button(action: action) { Label(title, systemImage: systemImage) }
                .buttonStyle(.pill)
        }
    }
}
