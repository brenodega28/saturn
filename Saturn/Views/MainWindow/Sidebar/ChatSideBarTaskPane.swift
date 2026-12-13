import SaturnCore
import SaturnUI
import SwiftUI

struct TaskPane: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    let stage: ChatStage
    @State private var diff: DiffInfo?

    var body: some View {
        let run = workspace.latestRun(of: chat)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TaskHeading(chat: chat, stage: stage, owner: workspace.ownerName(of: chat, in: project), providers: chat.isTask ? workspace.providers(of: chat, in: project) : [])
                    if chat.isTask {
                        StageBar(current: StageBar.current(stage, hasRun: run != nil), color: stage.color)
                    }
                    AppCard(project: project)
                    ChangesSection(project: project, diff: diff)
                    ChecksSection(project: project, chat: chat, run: run)
                    WorkersSection(project: project, chat: chat)
                }
                .padding(EdgeInsets(top: 18, leading: 16, bottom: 20, trailing: 16))
            }
            .scrollIndicators(.never)
            Button { workspace.open(.changes, in: project) } label: {
                Text("Review changes").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPillStyle())
            .accessibilityLabel("Review changes")
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .hairlineAbove()
        }
        .task(id: ChangesRow.diffKey(run)) {
            if let run {
                diff = await workspace.diffInfo(run)
            } else {
                diff = nil
            }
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
        guard chat.isMainChat else { return "\(owner) · \(stage.title)" }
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
        case .idle, .dropped: 0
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

struct ChangesSection: View {
    static let fileLimit = 8

    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let diff: DiffInfo?

    var body: some View {
        let paths = diff?.paths ?? []
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Changes") {
                if let diff, diff.lines > 0 {
                    Text("+\(diff.added.formatted())").font(Tokens.mono(12, weight: .medium)).foregroundStyle(Tokens.done)
                    Text("−\(diff.deleted.formatted())").font(Tokens.mono(12, weight: .medium)).foregroundStyle(Tokens.danger)
                }
                if !paths.isEmpty {
                    Text("· \(paths.count) file\(paths.count == 1 ? "" : "s")").fontWeight(.regular).foregroundStyle(Tokens.text3)
                }
                Spacer(minLength: 4)
                LinkButton(title: "Open diff", label: "Open diff in Changes") { workspace.open(.changes, in: project) }
            }
            if paths.isEmpty {
                Text("No changes yet.").font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
            } else {
                VStack(spacing: 0) {
                    ForEach(paths.prefix(Self.fileLimit), id: \.self) { path in
                        HoverRow(radius: 0, action: { workspace.open(.changes, in: project) }) {
                            Text(path)
                                .font(Tokens.mono(11.5))
                                .foregroundStyle(Tokens.text)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                        }
                        .help(path)
                        .accessibilityLabel("Open \(path) in Changes")
                    }
                    if paths.count > Self.fileLimit {
                        HoverRow(radius: 0, action: { workspace.open(.changes, in: project) }) {
                            Text("\(paths.count - Self.fileLimit) more")
                                .font(.system(size: 12))
                                .foregroundStyle(Tokens.link)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                        }
                        .accessibilityLabel("Show all \(paths.count) files in Changes")
                    }
                }
                .padding(.vertical, 4)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .sideCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changes")
    }
}

struct ChecksSection: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    let run: Run?
    @State private var isOpen = true

    var body: some View {
        let checks = workspace.chatChecks(for: chat, run: run)
        VStack(alignment: .leading, spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .heavy))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text("Checks")
                    Spacer(minLength: 4)
                    Text(ChecksRow.summary(checks.state)).fontWeight(.medium).foregroundStyle(ChecksRow.color(checks.state))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Checks, \(ChecksRow.summary(checks.state))")
            .accessibilityValue(isOpen ? "expanded" : "collapsed")
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(checks.rows) { row in
                        CheckLine(row: row)
                    }
                    if checks.rows.isEmpty {
                        Text(ChecksRow.note(checks.state))
                            .font(.system(size: 12))
                            .foregroundStyle(Tokens.text2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                    if let run {
                        LinkButton(title: "Open run details →", label: "Open run details") { workspace.openRunDetail(run) }
                            .padding(EdgeInsets(top: 6, leading: 12, bottom: 8, trailing: 12))
                            .hairlineAbove(!checks.rows.isEmpty)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .sideCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Checks")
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

struct WorkersSection: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat

    var body: some View {
        let workers = workspace.chatWorkers(chat, in: project)
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: "Workers") {
                if !workers.isEmpty { Text("\(workers.count)").fontWeight(.regular).foregroundStyle(Tokens.text3) }
            }
            .padding(.bottom, 4)
            if workers.isEmpty {
                Text("No workers on this chat yet.").font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
            }
            ForEach(workers, id: \.agent.id) { worker in
                SideBarWorkerRow(worker: worker, project: project)
            }
            .padding(.horizontal, -6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workers on this chat")
    }
}

struct SideBarWorkerRow: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let worker: ChatWorker
    let project: Project

    var body: some View {
        let name = workspace.displayName(of: worker.agent, in: project)
        let doing = Self.doing(worker.agent)
        HoverRow(action: { workspace.openAgentSession(worker.agent, in: project) }) {
            HStack(spacing: 10) {
                AgentAvatar(
                    size: 26, appearance: RoleAppearance(role: workspace.role(for: worker.agent, in: project)),
                    isFailing: worker.state == .failed || worker.state == .stuck
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13)).foregroundStyle(Tokens.text).lineLimit(1)
                    if let doing {
                        Text(doing).font(.system(size: 11.5)).foregroundStyle(Tokens.text2).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    if worker.state == .working { ProgressView().controlSize(.mini) }
                    Text(WorkerRow.label(worker.state))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(WorkerRow.color(worker.state))
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 40)
        }
        .help("Open \(name)’s session")
        .accessibilityLabel("\(name), \(WorkerRow.label(worker.state))\(doing.map { ", \($0)" } ?? "")")
    }

    static func doing(_ agent: Agent) -> String? {
        let task = agent.task.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces)
        if let task, !task.isEmpty { return task }
        return agent.branch
    }
}
