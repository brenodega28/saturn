import SaturnCore
import SaturnUI
import SwiftUI

struct MachineProjectsTable: View {
    let projects: [MachineProject]
    let open: (Int64) -> Void
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MachineSectionTitle(title: "Projects on this machine", count: projects.count) {
                Button(action: add) {
                    Label("Add a project here", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.link)
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                header
                if projects.isEmpty {
                    Text("No projects on this machine yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                ForEach(projects) { project in
                    MachineProjectRow(project: project) { open(project.id) }
                        .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
                }
            }
            .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        }
    }

    private var header: some View {
        ProjectColumns {
            Text("Project")
        } branch: {
            Text("Branch")
        } chats: {
            Text("Chats")
        } workers: {
            Text("Workers")
        } disk: {
            Text("On disk")
        } action: {
            EmptyView()
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Tokens.text3)
        .frame(height: 34)
    }
}

struct ProjectColumns<Project: View, Branch: View, Chats: View, Workers: View, Disk: View, Action: View>: View {
    @ViewBuilder var project: Project
    @ViewBuilder var branch: Branch
    @ViewBuilder var chats: Chats
    @ViewBuilder var workers: Workers
    @ViewBuilder var disk: Disk
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            project.frame(maxWidth: .infinity, alignment: .leading)
            branch.frame(width: 150, alignment: .leading)
            chats.frame(width: 110, alignment: .leading)
            workers.frame(width: 110, alignment: .leading)
            disk.frame(width: 80, alignment: .trailing)
            action.frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
    }
}

struct MachineProjectRow: View {
    let project: MachineProject
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            ProjectColumns {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ProjectTile.gradient(for: project.name))
                        .frame(width: 32, height: 32)
                        .overlay { Text(project.letter).font(.system(size: 14, weight: .bold)).foregroundStyle(.white) }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text)
                        Text((project.path as NSString).abbreviatingWithTildeInPath)
                            .font(Tokens.mono(11.5))
                            .foregroundStyle(Tokens.text2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } branch: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 11)).accessibilityHidden(true)
                    Text(project.branch.isEmpty ? "—" : project.branch).font(Tokens.mono(12)).lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(Tokens.text2)
            } chats: {
                HStack(spacing: 6) {
                    ForEach(Array(project.chats.prefix(4).enumerated()), id: \.offset) { _, chat in
                        Circle().fill(ChatStage(rawValue: chat.stage)?.color ?? Tokens.idle).frame(width: 7, height: 7)
                    }
                    Text(project.chatsText)
                        .foregroundStyle(project.chats.first.flatMap { ChatStage(rawValue: $0.stage)?.color } ?? Tokens.text3)
                        .lineLimit(1)
                }
                .font(.system(size: 12.5))
            } workers: {
                HStack(spacing: 4) {
                    ForEach(Array(project.workers.prefix(3).enumerated()), id: \.offset) { _, worker in
                        RobotFace(kind: RobotFace.Kind(icon: worker.role), size: 18)
                    }
                    Text(project.workersText).lineLimit(1)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text2)
            } disk: {
                Text(project.diskBytes > 0 ? MachineFormat.bytes(project.diskBytes) : "—")
                    .font(Tokens.mono(12))
                    .foregroundStyle(Tokens.text2)
            } action: {
                Text("Open")
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.text)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .overlay { Capsule().stroke(Tokens.hair2) }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .background(isHovered ? Tokens.hover : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(project.name), \(project.chatsText), \(project.workersText)")
        .accessibilityHint("Opens the project page")
    }
}

struct RunningNowList: View {
    let agents: [MachineAgent]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MachineSectionTitle(title: "Running now", count: agents.count) { EmptyView() }
            VStack(spacing: 0) {
                if agents.isEmpty {
                    Text("Nothing running on this machine right now.")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                    row(agent)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Tokens.hair).frame(height: 1) } }
                }
            }
            .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        }
    }

    private func row(_ agent: MachineAgent) -> some View {
        HStack(spacing: 12) {
            RobotFace(kind: RobotFace.Kind(icon: agent.role), size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(agent.name) · \(agent.project)").font(.system(size: 13.5)).foregroundStyle(Tokens.text)
                Text(agent.activity).font(.system(size: 12)).foregroundStyle(Tokens.text2).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(agent.cpuText).font(Tokens.mono(12)).foregroundStyle(Tokens.text2).frame(width: 70, alignment: .trailing)
            Text(agent.memoryText).font(Tokens.mono(12)).foregroundStyle(Tokens.text2).frame(width: 80, alignment: .trailing)
            Text(agent.runningFor(now: now)).font(.system(size: 12)).foregroundStyle(Tokens.text3).frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}
