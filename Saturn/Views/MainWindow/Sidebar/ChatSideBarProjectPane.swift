import SaturnCore
import SaturnUI
import SwiftUI

struct ProjectPane: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    @State private var facts: [RepositoryFact] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProjectIdentity(project: project)
                SideBarProjectStats(project: project)
                ProjectAgents(project: project)
                if !facts.isEmpty { RepositoryCard(project: project, facts: facts) }
            }
            .padding(EdgeInsets(top: 18, leading: 16, bottom: 20, trailing: 16))
        }
        .scrollIndicators(.never)
        .task(id: project.id) { facts = await RepositoryFact.load(project, in: workspace) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project")
    }
}

struct ProjectIdentity: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        HStack(spacing: 12) {
            ProjectTile(project: project, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    MachineLabel(workspace: workspace, size: 12, showsLocal: true).layoutPriority(1)
                    Text("·").foregroundStyle(Tokens.text3)
                    Text((project.path as NSString).abbreviatingWithTildeInPath)
                        .font(Tokens.mono(11.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(project.location)
                }
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text2)
            }
        }
    }
}

struct ProjectStatCounts: Equatable {
    var active = 0
    var workersRunning = 0
    var needsYou = 0
    var finished = 0

    init(active: Int = 0, workersRunning: Int = 0, needsYou: Int = 0, finished: Int = 0) {
        self.active = active
        self.workersRunning = workersRunning
        self.needsYou = needsYou
        self.finished = finished
    }

    init(open: [ChatStage], closed: [ChatStage], workersRunning: Int) {
        self.active = open.count { $0 != .finished }
        self.workersRunning = workersRunning
        self.needsYou = open.count(where: \.needsAttention)
        self.finished = open.count { $0 == .finished } + closed.count { $0 == .done }
    }
}

struct SideBarProjectStats: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        let summaries = workspace.chatSummaries()
        let isMine = { (summary: ChatSummary) in summary.project.id == project.id }
        let running = workspace.agentSessions(in: project).count { !$0.agent.ownsChat && $0.isRunning }
        let counts = ProjectStatCounts(
            open: summaries.open.filter(isMine).map(\.stage), closed: summaries.closed.filter(isMine).map(\.stage), workersRunning: running
        )
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                tile(counts.active, "Active chats", Tokens.text)
                tile(counts.workersRunning, "Workers running", Tokens.build)
            }
            GridRow {
                tile(counts.needsYou, "Needs you", Tokens.need)
                tile(counts.finished, "Finished", Tokens.done)
            }
        }
    }

    private func tile(_ value: Int, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(value)").font(.system(size: 20, weight: .semibold)).foregroundStyle(color)
            Text(title).font(.system(size: 11.5)).foregroundStyle(Tokens.text2)
        }
        .padding(EdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .sideCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}

struct ProjectAgents: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        let agents = workspace.definedAgents(in: project)
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Agents") {
                Text("\(agents.count)").fontWeight(.regular).foregroundStyle(Tokens.text3)
                Spacer(minLength: 4)
                LinkButton(title: "Manage", label: "Manage agents", action: manage)
            }
            VStack(spacing: 0) {
                ForEach(agents) { agent in
                    DefinedAgentRow(agent: agent, action: manage)
                }
            }
            .padding(.horizontal, -6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents in this project")
    }

    private func manage() {
        workspace.open(.agents, in: project)
    }
}

struct DefinedAgentRow: View {
    let agent: DefinedAgent
    let action: () -> Void

    var body: some View {
        HoverRow(radius: 10, action: action) {
            HStack(spacing: 11) {
                AgentAvatar(size: 38, appearance: agent.appearance, isFailing: false)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(agent.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text).lineLimit(1)
                        Text(agent.model).font(Tokens.mono(10.5)).foregroundStyle(Tokens.text3).lineLimit(1)
                    }
                    Text(agent.summary).font(.system(size: 11.5)).foregroundStyle(Tokens.text2).lineLimit(1)
                }
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 48)
        }
        .help("Open the Agents page")
        .accessibilityLabel("\(agent.name), \(agent.model), \(agent.summary)")
    }
}

struct RepositoryFact: Hashable {
    let title: String
    let value: String
    var path: String?

    @MainActor
    static func load(_ project: Project, in workspace: DaemonWorkspace) async -> [RepositoryFact] {
        var facts: [RepositoryFact] = []
        let git = workspace.git(for: project)
        if let branch = try? await git?.baseBranch(of: project.url), !branch.isEmpty {
            facts.append(RepositoryFact(title: "Default branch", value: branch))
        }
        if let remote = try? await git?.run(["remote", "get-url", "origin"], in: project.url) {
            let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { facts.append(RepositoryFact(title: "Remote", value: shortRemote(trimmed))) }
        }
        if let command = workspace.runCommand(for: project) {
            facts.append(RepositoryFact(title: "Run command", value: command.command))
        }
        if let file = [AgentInstructions.fileName, AgentInstructions.claudeFileName].first(where: {
            FileManager.default.fileExists(atPath: project.filesRoot.appending(path: $0).path)
        }) {
            facts.append(RepositoryFact(title: "Instructions", value: file, path: file))
        }
        return facts
    }

    static func shortRemote(_ url: String) -> String {
        var value = url
        for prefix in ["https://", "http://", "ssh://", "git@"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        if value.hasSuffix(".git") { value.removeLast(4) }
        return value.replacingOccurrences(of: ":", with: "/")
    }
}

struct RepositoryCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let facts: [RepositoryFact]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Repository")
            VStack(spacing: 0) {
                ForEach(Array(facts.enumerated()), id: \.element) { index, fact in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(fact.title).foregroundStyle(Tokens.text2).frame(width: 104, alignment: .leading)
                        value(fact)
                    }
                    .font(.system(size: 12.5))
                    .padding(.vertical, 8)
                    .hairlineAbove(index > 0)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .sideCard()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Repository")
    }

    @ViewBuilder
    private func value(_ fact: RepositoryFact) -> some View {
        if let path = fact.path {
            Button(fact.value) { workspace.openFile(path, in: project) }
                .buttonStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.link)
                .accessibilityLabel("Open \(fact.value)")
            Spacer(minLength: 0)
        } else {
            Text(fact.value)
                .font(Tokens.mono(11.5))
                .foregroundStyle(Tokens.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
