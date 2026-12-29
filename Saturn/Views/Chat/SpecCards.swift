import SaturnCore
import SaturnUI
import SwiftUI

struct SpecTargetLabel: View {
    let project: String

    var body: some View {
        Label("in \(project)", systemImage: project.contains(" · SSH · ") ? "server.rack" : "folder")
            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.accent)
            .accessibilityLabel("Runs in project \(project)")
    }
}

struct SpecCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let card: ChatMessage
    let task: Chat
    let project: Project
    let spec: SpecDocument?
    let hasActiveRun: Bool
    let stoppedAt: Date?
    let crewOverride: SpecCrewInput?
    let initialPicker: SpecCrewPicker?
    @State private var isCriteriaOpen: Bool

    init(
        card: ChatMessage, task: Chat, project: Project, spec: SpecDocument?, hasActiveRun: Bool,
        stoppedAt: Date? = nil, crewOverride: SpecCrewInput? = nil, initialPicker: SpecCrewPicker? = nil, isCriteriaOpen: Bool = false
    ) {
        self.card = card
        self.task = task
        self.project = project
        self.spec = spec
        self.hasActiveRun = hasActiveRun
        self.stoppedAt = stoppedAt
        self.crewOverride = crewOverride
        self.initialPicker = initialPicker
        _isCriteriaOpen = State(initialValue: isCriteriaOpen)
    }

    static func approveHelp(hasActiveRun: Bool, isRequestClosed: Bool, spec: SpecDocument?) -> String? {
        if isRequestClosed { return "This request is closed. Send a message to reopen it first." }
        if hasActiveRun { return "Wait for the current run to end" }
        if let status = spec?.status, status == .inProgress || status == .done { return "The spec is already committed on a run branch" }
        return nil
    }

    private var roadmapTasks: [SpecDraftTask] { card.roadmapTasks }
    private var phase: CardPhase { CardPhase.spec(status: card.status ?? .open, stoppedAt: stoppedAt) }

    private func crew(_ info: SpecDraftInfo) -> SpecCrewInput? {
        if let crewOverride { return crewOverride }
        guard let workers = info.workers, !workers.isEmpty else { return nil }
        return .live(workers: workers, agents: workspace.config(for: project).agents)
    }

    var body: some View {
        let info = card.specDraft
        let crew = info.flatMap(crew)
        VStack(alignment: .leading, spacing: 0) {
            header(info)
            titleBlock(info, crew: crew)
            if let info {
                if let reason = info.reason, phase.isWaiting {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18).padding(.bottom, 10)
                }
                if let crew {
                    SpecCrewTable(
                        input: crew, phase: phase, initialPicker: initialPicker,
                        onPickAgent: { row, agent in
                            workspace.updateSpecWorker(for: task, draftId: info.draftId, index: row.index, role: agent.id)
                        },
                        onPickModel: { row, tier in
                            workspace.updateSpecWorker(for: task, draftId: info.draftId, index: row.index, model: tier.modelID)
                        }
                    )
                    .padding(.top, 12)
                }
                if !roadmapTasks.isEmpty {
                    RoadmapTaskList(tasks: roadmapTasks, openTask: { workspace.openChat(id: $0) }).padding(.horizontal, 18).padding(.vertical, 10)
                }
                if let criteria = info.criteriaText, !criteria.isEmpty {
                    criteriaSection(criteria)
                }
            }
            if let runID = card.runId, let expectations = workspace.effectiveExpectations(runID: runID) {
                ExpectationDowngradeNotice(expectations: expectations).padding(.horizontal, 18).padding(.bottom, 10)
            }
            footer(info, crew: crew)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.card, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            if !phase.isWaiting {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Tokens.hair2)
            }
        }
        .glowBorder(isActive: phase.isWaiting, cornerRadius: 18)
        .opacity(phase == .closed ? 0.6 : 1)
    }

    private func header(_ info: SpecDraftInfo?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(Tokens.text2)
            Text("Spec").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text2)
            if let info {
                Text("v\(info.version)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Tokens.fill, in: Capsule())
            }
            Spacer(minLength: 0)
            statusPill
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 0, trailing: 18))
    }

    private func titleBlock(_ info: SpecDraftInfo?, crew: SpecCrewInput?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.title ?? "Spec").font(.system(size: 19, weight: .semibold)).tracking(-0.2).fixedSize(horizontal: false, vertical: true)
            if let target = info?.targetLabel { SpecTargetLabel(project: target) }
            if let majorTaskId = info?.majorTaskId {
                Button { workspace.openChat(id: majorTaskId) } label: {
                    Label("Open major task ↗", systemImage: "square.stack.3d.up")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.link)
                }
                .buttonStyle(.plain)
                .help("Open the major task’s Pilot chat")
            }
            if let info {
                metaRow(info, crew: crew)
                if let brief = info.brief {
                    Text(brief).font(.system(size: 14)).foregroundStyle(Tokens.text).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 18, bottom: 0, trailing: 18))
    }

    private func metaRow(_ info: SpecDraftInfo, crew: SpecCrewInput?) -> some View {
        var items = ["\(info.criteria) acceptance criteri\(info.criteria == 1 ? "on" : "a")"]
        if let crew {
            let builders = crew.rows.filter { $0.kind == .builder }.count
            items.append("\(crew.rows.count) agent\(crew.rows.count == 1 ? "" : "s")")
            items.append("\(builders) worktree\(builders == 1 ? "" : "s")")
            items.append(SpecCrewSummary.metaEstimate(crew.rows))
        }
        return Text(items.joined(separator: "  ·  ")).font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
    }

    private func criteriaSection(_ criteria: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.15)) { isCriteriaOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(isCriteriaOpen ? 90 : 0))
                    Text("Acceptance criteria").font(.system(size: 13, weight: .semibold))
                    Text("\(criteria.count)").font(.system(size: 12)).foregroundStyle(Tokens.text3)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Tokens.text2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isCriteriaOpen ? "Expanded" : "Collapsed")
            if isCriteriaOpen {
                ForEach(Array(criteria.enumerated()), id: \.offset) { offset, text in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(offset + 1)").font(Tokens.mono(11.5)).foregroundStyle(Tokens.text3).frame(width: 22, alignment: .leading)
                        Text(text).font(.system(size: 13)).foregroundStyle(Tokens.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }

    private func footer(_ info: SpecDraftInfo?, crew: SpecCrewInput?) -> some View {
        let blocked = Self.approveHelp(hasActiveRun: hasActiveRun, isRequestClosed: task.isClosed, spec: spec)
        return HStack(spacing: 8) {
            Button("Open spec ↗") { workspace.openSpecTab(for: task, draftId: info?.draftId, in: project) }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Tokens.link)
                .help("Open the spec’s review page")
            Spacer(minLength: 0)
            switch phase {
            case .waiting:
                if let crew { Text(SpecCrewSummary.footerEstimate(crew.rows)).font(.system(size: 12)).foregroundStyle(Tokens.text3) }
                ActionButton(key: ActionKey.stopTask(task)) { workspace.stopTask(task) } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(Tokens.stuck).frame(width: 9, height: 9)
                        Text("Stop")
                    }
                }
                .buttonStyle(SecondaryPillStyle())
                .help("Stop everything on this task until you send a message")
                Button("Request changes") { workspace.openSpecTab(for: task, draftId: info?.draftId, in: project) }
                    .buttonStyle(SecondaryPillStyle())
                    .help("Annotate the spec page; your notes go to the chat’s agent")
                ActionButton("Deny", key: ActionKey.denySpec(task)) { workspace.denySpec(for: task, draftId: info?.draftId) }
                    .buttonStyle(SecondaryPillStyle())
                    .help("Close this spec without starting a task")
                ActionButton("Approve", key: ActionKey.approveSpec(task)) { workspace.approveSpec(for: task, draftId: info?.draftId) }
                    .buttonStyle(PrimaryPillStyle())
                    .disabled(blocked != nil)
                    .help(blocked ?? (task.isMainChat ? "Approve the spec and start it as a task" : "Approve the spec and start the run"))
            case .started:
                Label("Crew locked · change it from the Task tab", systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(Tokens.text3)
            case .stopped:
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Tokens.idle).frame(width: 9, height: 9)
                    Text("Stopped\(stoppedAt.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? ""). Nothing runs until you send a message.")
                    Text("Reply below ↓").foregroundStyle(Tokens.link)
                }
                .font(.system(size: 12)).foregroundStyle(Tokens.text2)
            case .allowed, .closed:
                EmptyView()
            }
        }
        .padding(EdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18))
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch card.status {
        case .dismissed:
            Text("Superseded").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
        case .denied:
            Text("Denied").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
        default:
            switch phase {
            case .stopped:
                StatusPill(text: "Stopped · waiting for your message", color: Tokens.idle, background: Tokens.fill)
            case .started:
                StatusPill(text: task.isMainChat ? "Task started" : card.runId.map { "Run \($0) started" } ?? "Run started", color: Tokens.done, background: Tokens.doneBackground)
            default:
                StatusPill(text: "Waiting for your approval", color: Tokens.accent, background: Tokens.selection)
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    let background: Color

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(background, in: Capsule())
    }
}

struct SpecWorkerTable: View {
    @Environment(AppModel.self) private var appModel: AppModel?
    let workers: [SpecWorker]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                header("Worker")
                header("Model")
                header("Why this model")
            }
            ForEach(Array(workers.enumerated()), id: \.offset) { _, worker in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(worker.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.text)
                        Text(worker.role).font(.system(size: 11)).foregroundStyle(Tokens.text2)
                    }
                    Text(worker.model.map { appModel?.modelTitle($0) ?? ModelCatalog.title(for: $0) } ?? "Default")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(worker.model == nil ? Tokens.text2 : Tokens.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Tokens.fill, in: Capsule())
                    Text(worker.modelReason ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityLabel("Crew and models")
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.text2)
    }
}

struct SpecQuickView: View {
    let brief: String?
    let criteria: [String]
    @State private var isExpanded: Bool

    init(brief: String?, criteria: [String], isExpanded: Bool = false) {
        self.brief = brief
        self.criteria = criteria
        _isExpanded = State(initialValue: isExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy(duration: 0.15)) { isExpanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text("Quick view").font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Tokens.text2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .help(isExpanded ? "Hide the brief and criteria" : "Show the brief and criteria")
            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let brief {
                        Text(brief).font(.system(size: 13)).foregroundStyle(Tokens.text)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    ForEach(Array(criteria.enumerated()), id: \.offset) { _, criterion in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(Tokens.text2)
                            Text(criterion).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text)
                    }
                }
                .padding(.leading, 14)
            }
        }
    }
}

struct SpecFeedbackBubble: View {
    let message: ChatMessage
    let openSpec: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button(action: openSpec) {
                Label("Spec feedback", systemImage: "text.bubble")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Tokens.link)
            }
            .buttonStyle(.plain)
            .help("Open the spec review page these notes came from")
            RequestBubble(text: message.text, date: message.createdAt)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
