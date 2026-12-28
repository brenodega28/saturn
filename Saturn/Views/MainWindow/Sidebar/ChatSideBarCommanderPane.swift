import SaturnCore
import SaturnUI
import SwiftUI

struct CommanderContent: View {
    let groups: [CommanderTaskGroup]
    var emptyMessage = CommanderTasks.emptyMessage([])
    var queue: [MergeQueueEntry]?
    var origin: CommanderOriginState?
    let spend: CommanderSpend
    let limits: CommanderLimits
    var runProject: Project?
    var open: (ChatSummary) -> Void = { _ in }
    var queueActions = QueueActions()
    var push: () -> Void = {}
    var refreshSpend: () async -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TasksSection(groups: groups, emptyMessage: emptyMessage, open: open)
                if let queue { QueueSection(entries: queue, actions: queueActions) }
                if let origin { OriginSection(state: origin, push: push) }
                SpendSection(spend: spend, limits: limits, refresh: refreshSpend)
                if let runProject {
                    RunRow(project: runProject, isFlat: true).sideCard()
                }
            }
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
        }
        .scrollIndicators(.never)
    }
}

struct CommanderPane: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    @State private var origin = CommanderOriginState()

    private var isGeneral: Bool { project.isGlobal }

    var body: some View {
        CommanderContent(
            groups: CommanderTasks.groups(scopedSummaries, showsProject: isGeneral, step: step),
            emptyMessage: CommanderTasks.emptyMessage(scopedSummaries),
            queue: isGeneral ? nil : queue,
            origin: isGeneral ? nil : origin,
            spend: spend,
            limits: CommanderLimits(model.planLimits),
            runProject: isGeneral ? nil : project,
            open: { summary in (model.workspace(for: summary.daemon) ?? workspace).openChat(summary.chat) },
            queueActions: QueueActions(remove: { workspace.removeFromMergeQueue($0) }, reorder: reorder),
            push: { Task { await pushMain() } },
            refreshSpend: { await model.refreshPlanLimits() }
        )
        .task(id: project.id) { await refreshOrigin() }
        .task { await model.refreshPlanLimits() }
    }

    private var scopedSummaries: [ChatSummary] {
        let open = model.chatSummaries().open
        guard !isGeneral else { return open }
        return open.filter { $0.project.id == project.id && $0.daemon == workspace.id }
    }

    private func step(_ summary: ChatSummary) -> String? {
        guard let id = summary.chat.id else { return nil }
        let owner = model.workspace(for: summary.daemon) ?? workspace
        return CommanderTasks.step(owner.connection.activity(taskId: id))
    }

    private var queue: [MergeQueueEntry] {
        (workspace.live.mergeQueue ?? [])
            .filter { $0.projectId == project.id && ChatGroup.queuedStates.contains($0.state) }
            .sorted { $0.position < $1.position }
    }

    private var spend: CommanderSpend {
        guard isGeneral else { return Self.spend(of: project, in: workspace) }
        return model.allOpenProjects.reduce(CommanderSpend()) { $0 + Self.spend(of: $1.project, in: $1.workspace) }
    }

    private static func spend(of project: Project, in workspace: DaemonWorkspace) -> CommanderSpend {
        guard let id = project.id, let start = UsagePeriod.week.start(at: .now) else { return CommanderSpend() }
        let costs = workspace.memoRead("usage-\(id)", extra: workspace.connection.usageRevision) { (try? workspace.database.usageCosts(projectId: id, since: start)) ?? [] }
        return CommanderSpend.of(costs: costs)
    }

    private func reorder(_ taskIds: [Int64]) {
        guard let id = project.id else { return }
        workspace.dispatch("Couldn’t reorder the merge queue", MergeQueueCommands.Reorder(projectId: id, taskIds: taskIds))
    }

    private func refreshOrigin() async {
        guard let id = project.id, !isGeneral else { return }
        do {
            origin.status = try await workspace.send(ProjectCommands.OriginStatus(projectId: id))
            origin.error = nil
        } catch {
            origin.error = error.localizedDescription
        }
    }

    private func pushMain() async {
        guard let id = project.id else { return }
        origin.isPushing = true
        origin.pushError = nil
        defer { origin.isPushing = false }
        do {
            let result = try await workspace.send(ProjectCommands.Push(projectId: id))
            origin.pushError = result.ok ? nil : result.output
        } catch {
            origin.pushError = error.localizedDescription
        }
        await refreshOrigin()
    }
}
