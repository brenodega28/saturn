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

    static func approveHelp(hasActiveRun: Bool, isRequestClosed: Bool, spec: SpecDocument?) -> String? {
        if isRequestClosed { return "This request is closed. Send a message to reopen it first." }
        if hasActiveRun { return "Wait for the current run to end" }
        if let status = spec?.status, status == .inProgress || status == .done { return "The spec is already committed on a run branch" }
        return nil
    }

    private var roadmapTasks: [SpecDraftTask] { card.roadmapTasks }

    var body: some View {
        let info = card.specDraft
        let blocked = Self.approveHelp(hasActiveRun: hasActiveRun, isRequestClosed: task.isClosed, spec: spec)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Spec", systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                if let info { Text("v\(info.version)").font(.system(size: 12)).foregroundStyle(Tokens.text2) }
                Spacer(minLength: 0)
                statusLabel
            }
            Text(card.title ?? "Spec").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let target = info?.targetLabel { SpecTargetLabel(project: target) }
            if let info {
                Text("\(info.criteria) acceptance criteri\(info.criteria == 1 ? "on" : "a")")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
                if let reason = info.reason, card.status == .open {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let workers = info.workers {
                    SpecWorkerTable(workers: workers)
                }
                if !roadmapTasks.isEmpty {
                    RoadmapTaskList(tasks: roadmapTasks)
                }
                if info.hasQuickView {
                    SpecQuickView(brief: info.brief, criteria: info.criteriaText ?? [])
                }
            }
            if let runID = card.runId, let expectations = workspace.effectiveExpectations(runID: runID) {
                ExpectationDowngradeNotice(expectations: expectations)
            }
            HStack(spacing: 8) {
                Button("Open spec") { workspace.openSpecTab(for: task, draftId: info?.draftId, in: project) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.link)
                    .help("Open the spec’s review page")
                Spacer(minLength: 0)
                if card.status == .open {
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
                }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(card.status == .open ? Tokens.hair2 : Tokens.hair))
        .opacity(card.status == .dismissed || card.status == .denied ? 0.6 : 1)
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch card.status {
        case .dismissed:
            Text("Superseded").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
        case .denied:
            Text("Denied").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
        case .started:
            Text(task.isMainChat ? "Task started" : card.runId.map { "Run \($0) started" } ?? "Run started").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.done)
        default:
            let status = spec?.status ?? .draft
            Text(status.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(status.color)
        }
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
