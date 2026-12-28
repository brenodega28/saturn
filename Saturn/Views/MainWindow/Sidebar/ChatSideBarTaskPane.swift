import SaturnCore
import SaturnUI
import SwiftUI

struct TaskPane: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    let stage: ChatStage
    var waitingOn: [String] = []
    @State private var data = TaskPaneData()

    var body: some View {
        let run = workspace.latestRun(of: chat)
        let workers = workspace.workerLines(chat, in: project)
        var live = data
        live.workers = workers
        live.hasPlanned = data.hasPlanned || !workers.isEmpty
        return TaskPaneContent(
            project: project, chat: chat, stage: stage, waitingOn: waitingOn, owner: workspace.ownerName(of: chat, in: project), machineName: workspace.machineLabel(of: chat),
            hasRun: run != nil, data: live,
            openChanges: { workspace.open(.changes, in: project) },
            openFile: { path in
                if let run { workspace.openChanges(for: run, file: path) } else { workspace.open(.changes, in: project) }
            },
            openRun: run.map { run in { workspace.openRunDetail(run) } },
            openWorker: { id in
                if let agent = workspace.chatWorkers(chat, in: project).first(where: { $0.agent.id == id })?.agent {
                    workspace.openAgentSession(agent, in: project)
                }
            }
        )
        .task(id: reloadKey(run)) {
            data = await workspace.taskPaneData(chat: chat, run: run, in: project)
        }
    }

    private func reloadKey(_ run: Run?) -> String {
        [chat.id.map(String.init), run?.id.map(String.init), run?.currentStep, run?.status.rawValue, "\(workspace.chatWorkers(chat, in: project).count)"]
            .map { $0 ?? "-" }
            .joined(separator: "|")
    }
}

struct TaskPaneContent: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    let stage: ChatStage
    var waitingOn: [String] = []
    let owner: String
    var machineName: String?
    let hasRun: Bool
    let data: TaskPaneData
    let openChanges: () -> Void
    var openFile: (String?) -> Void = { _ in }
    let openRun: (() -> Void)?
    var openWorker: (Int64) -> Void = { _ in }
    var expandedCriteria: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TaskHeading(chat: chat, stage: stage, owner: owner, providers: chat.badgeProviders, machineName: machineName, waitingOn: waitingOn)
                    StageBar(current: StageBar.current(stage, hasRun: hasRun), color: stage.color)
                    CriteriaSection(criteria: data.criteria, expanded: expandedCriteria)
                    LiveWorkersSection(workers: data.workers, hasPlanned: data.hasPlanned, open: openWorker)
                    FileChangesSection(changes: data.changes, open: openFile)
                    TaskChecksSection(pins: data.openPins, checks: data.checks, screenshots: data.screenshots, openPin: openChanges, openRun: openRun)
                    AppCard(project: project)
                }
                .padding(EdgeInsets(top: 18, leading: 16, bottom: 20, trailing: 16))
            }
            .scrollIndicators(.never)
            Button(action: openChanges) {
                Text("Review changes").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPillStyle())
            .accessibilityLabel("Review changes")
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .hairlineAbove()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Task")
    }
}

struct TaskHeading: View {
    let chat: Chat
    let stage: ChatStage
    let owner: String
    var providers: [BadgeProvider] = []
    var machineName: String?
    var waitingOn: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(pillColor).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(pillTitle)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(pillColor)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(chat.isMainChat ? Tokens.fill : stage.background, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Status: \(pillTitle)")
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("Started \(ChatTime.label(chat.createdAt, now: context.date)) · \(ElapsedTime.label(since: chat.createdAt, now: context.date))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text3)
                        .lineLimit(1)
                }
            }
            if !providers.isEmpty { ProviderBadges(providers) }
            if let machineName { TaskMachineLabel(name: machineName, size: 12) }
            Text(chat.title)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(Tokens.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let goal = Self.goal(of: chat) {
                Text(goal)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.text2)
                    .lineSpacing(2)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var pillTitle: String {
        guard chat.isMainChat else { return "\(owner) · \(ChatStage.waitingDetail(waitingOn) ?? stage.title)" }
        return chat.isArchived ? "\(owner) chat · history" : "\(owner) chat"
    }

    private var pillColor: Color { chat.isMainChat ? Tokens.text2 : stage.color }

    static func goal(of chat: Chat) -> String? {
        let body = chat.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body != chat.title else { return nil }
        return body
    }
}

struct StageBar: View {
    static let names = ["Plan", "Build", "Review", "Merge"]

    let current: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(Self.names.enumerated()), id: \.offset) { index, name in
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(bar(index)).frame(height: 4)
                    Text(name)
                        .font(.system(size: 11.5, weight: index == current ? .semibold : .regular))
                        .foregroundStyle(index == current ? Tokens.text : index < current ? Tokens.text2 : Tokens.text3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name), \(index < current ? "done" : index == current ? "current" : "not started")")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stages")
    }

    private func bar(_ index: Int) -> Color {
        index < current ? Tokens.done : index == current ? color : Tokens.fill2
    }

    static func current(_ stage: ChatStage, hasRun: Bool) -> Int {
        switch stage {
        case .idle, .dropped, .waiting: 0
        case .needsYou, .stuck: hasRun ? 1 : 0
        case .building: 1
        case .inReview: 2
        case .readyToMerge, .queuedToMerge: 3
        case .finished, .done: names.count
        }
    }
}

struct AppCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    @State private var isOutputOpen = false

    var body: some View {
        let lines = workspace.appOutput(in: project)
        VStack(alignment: .leading, spacing: 0) {
            WorktreeButton(project: project)
            RunRow(project: project, isFlat: true).hairlineAbove()
            OutputRow(project: project, isOpen: $isOutputOpen).hairlineAbove()
            if isOutputOpen {
                Group {
                    if lines.isEmpty {
                        Text("Nothing yet. Start the app to see its output.")
                            .font(.system(size: 12))
                            .foregroundStyle(Tokens.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        AppOutputLines(lines: lines).frame(height: 170)
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
                .background(Tokens.code, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Tokens.hair))
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
            }
        }
        .font(.system(size: 13))
        .sideCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Branch and app")
    }
}

struct CheckLine: View {
    let row: ChatChecks.Row

    var body: some View {
        HStack(spacing: 10) {
            Text(ChecksRow.mark(row.status))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(ChecksRow.color(row.status))
                .frame(width: 16, height: 16)
                .background(Self.background(row.status), in: Circle())
                .accessibilityHidden(true)
            Text(row.name).foregroundStyle(Tokens.text).lineLimit(1)
            Spacer(minLength: 4)
            Text(Self.result(row.status)).font(.system(size: 11.5)).foregroundStyle(Tokens.text2)
            Text(row.durationSeconds > 0 ? String(format: "%.1f s", row.durationSeconds) : "")
                .font(Tokens.mono(11))
                .foregroundStyle(Tokens.text3)
                .frame(minWidth: 40, alignment: .trailing)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .accessibilityElement(children: .combine)
    }

    static func result(_ status: ChatChecks.Row.Status) -> String {
        switch status {
        case .passed: "Passed"
        case .failed: "Failed"
        case .running: "Running"
        }
    }

    static func background(_ status: ChatChecks.Row.Status) -> Color {
        switch status {
        case .passed: Tokens.doneBackground
        case .failed: Tokens.stuckBackground
        case .running: Tokens.buildBackground
        }
    }
}

