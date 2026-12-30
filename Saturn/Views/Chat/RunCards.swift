import SaturnCore
import SaturnUI
import SwiftUI

struct PipelineRunCard: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    let timeline: RunTimeline?
    let agentCount: Int

    var body: some View {
        let step = run.isActive ? workspace.currentStepTitle(of: run) : nil
        let meta = [
            step, agentCount > 0 ? "\(agentCount) agent\(agentCount == 1 ? "" : "s")" : nil,
            run.costUSD.formatted(.currency(code: "USD")),
            run.elapsedDescription,
        ].compactMap(\.self)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(workspace.statusColor(of: run), size: 8)
                Text(run.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                Text(meta.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(workspace.statusLabel(of: run))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(workspace.statusColor(of: run))
                Button("Details") { workspace.openRunDetail(run) }
                    .buttonStyle(PillButtonStyle(height: 24))
                    .font(.system(size: 11.5))
                    .fixedSize()
                    .help("Show the pipeline graph, timeline, agents and logs for this run")
            }
            if let stages = timeline?.stages, !stages.isEmpty {
                HStack(spacing: 4) {
                    ForEach(stages) { stage in
                        Capsule()
                            .fill(stage.state.color)
                            .frame(height: 5)
                            .help("\(stage.title) — \(stage.state.label)")
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Progress: " + stages.map { "\($0.title) \($0.state.label)" }.joined(separator: ", "))
            }
            if run.isActive {
                RunControls(run: run)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .card(cornerRadius: 16)
    }
}

struct RunControls: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    @State private var isConfirmingCancel = false

    var body: some View {
        let hold = run.id.flatMap { workspace.connection.holds[$0] }
        let canRetry = hold.map { [.stepFailed, .timedOut].contains($0.reason) } == true
        HStack(spacing: 8) {
            if run.status == .running || run.status == .pending {
                ActionButton(key: ActionKey.pause(run)) {
                    workspace.pauseRun(run)
                } label: { Label("Pause", systemImage: "pause.fill") }
                    .help("Stop after interrupting the current step; resume later")
            } else if [.paused, .interrupted].contains(run.status) {
                ActionButton(key: ActionKey.resume(run)) {
                    workspace.resumeRun(run)
                } label: { Label("Resume", systemImage: "play.fill") }
                    .help("Continue the run from where it stopped")
            }
            if canRetry {
                ActionButton(key: ActionKey.retryStep(run)) {
                    workspace.retryStep(run)
                } label: { Label("Retry Step", systemImage: "arrow.clockwise") }
                    .help("Run the failed step again")
            }
            Spacer()
            ActionButton(key: ActionKey.cancel(run), role: .destructive) {
                isConfirmingCancel = true
            } label: { Label("Cancel Run", systemImage: "xmark") }
                .help("Stop the run and dismiss what it’s waiting on")
        }
        .buttonStyle(PillButtonStyle(height: 28))
        .font(.system(size: 12))
        .confirmationDialog("Cancel “\(run.title)”?", isPresented: $isConfirmingCancel) {
            Button("Cancel Run", role: .destructive) {
                workspace.cancelRun(run)
            }
            Button("Keep Running", role: .cancel) {}
        } message: {
            Text("Agents stop and open questions are dismissed. Branches and worktrees stay.")
        }
    }
}

struct FinalStateCard: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    let reload: () -> Void
    @State private var isChoosingMergeMethod = false
    @State private var isMerging = false
    @State private var isPushing = false
    @State private var ahead: Int?

    var body: some View {
        let color = workspace.statusColor(of: run)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusDot(color, size: 8)
                Text(headline).font(.system(size: 14, weight: .semibold))
                if let ended = run.endedAt {
                    Text(ended.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if let outcome = run.outcome, !outcome.isEmpty {
                Text(outcome).font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
            }
            if run.status == .failed, let error = run.lastError {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
            }
            if canPush, let ahead, ahead > 0 {
                Text("\(baseName) is \(ahead) commit\(ahead == 1 ? "" : "s") ahead of origin")
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text2)
            }
            HStack(spacing: 8) {
                if canMerge, let delivery = run.deliveryBranch {
                    Button { isChoosingMergeMethod = true } label: {
                        if isMerging {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Merging…")
                            }
                        } else {
                            Label("Merge Now", systemImage: "arrow.triangle.merge")
                        }
                    }
                    .buttonStyle(.pill)
                    .disabled(isMerging)
                    .help("Merge \(delivery) into \(baseName) on this Mac")
                    .confirmationDialog("Merge \(delivery) into \(baseName)?", isPresented: $isChoosingMergeMethod, titleVisibility: .visible) {
                        ForEach(MergeMethod.allCases, id: \.self) { method in
                            Button(method.title) { merge(method) }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Saturn merges \(delivery) into \(baseName) on this Mac and deletes \(delivery). You can push \(baseName) afterwards.")
                    }
                }
                if canPush {
                    Button(action: push) {
                        if isPushing {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Pushing…")
                            }
                        } else {
                            Label("Push to origin", systemImage: "arrow.up.circle")
                        }
                    }
                    .buttonStyle(.primaryPill)
                    .disabled(isPushing)
                    .help("Push \(baseName) to origin")
                }
                if run.pushedAt != nil {
                    Label("Pushed \(baseName) to origin", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                } else if run.mergedAt != nil {
                    Label("Merged into \(baseName) on this Mac", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
                if run.mergedAt != nil, let chat = workspace.requestTask(for: run), !chat.isClosed, let project = workspace.project(withID: run.projectId) {
                    Button(run.pushedAt != nil ? "Close chat as done" : "Close chat") {
                        Task { await workspace.closeRequest(chat, as: .done, in: project) }
                    }
                    .buttonStyle(SecondaryPillStyle())
                }
                if run.status == .failed {
                    ActionButton(key: ActionKey.retryStep(run)) {
                        workspace.retryStep(run)
                        reload()
                    } label: { Label("Retry Step", systemImage: "arrow.clockwise") }
                        .buttonStyle(.pill)
                        .help("Run the failed step again")
                }
            }
        }
        .task(id: "\(run.mergedAt?.timeIntervalSince1970 ?? 0)-\(run.pushedAt?.timeIntervalSince1970 ?? 0)") {
            ahead = canPush ? await workspace.commitsAhead(of: run) : nil
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.09), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(0.3)))
    }

    private var canMerge: Bool {
        run.status == .succeeded && run.deliveryBranch != nil && run.mergedAt == nil
    }

    private var canPush: Bool {
        run.mergedAt != nil && run.pushedAt == nil
    }

    private func push() {
        isPushing = true
        Task {
            await workspace.pushRun(run, baseName: baseName)
            isPushing = false
            reload()
        }
    }

    private var baseName: String {
        run.baseBranch ?? "the base branch"
    }

    private func merge(_ method: MergeMethod) {
        isMerging = true
        Task {
            await workspace.mergeRun(run, method: method)
            isMerging = false
            reload()
        }
    }

    private var headline: String {
        switch run.status {
        case .succeeded where run.pushedAt != nil: "Run finished, merged and pushed"
        case .succeeded where run.mergedAt != nil: "Run finished and merged"
        case .succeeded where run.deliveryBranch != nil: "Run finished, ready to merge"
        case .succeeded: "Run finished"
        case .failed: "Run failed"
        case .cancelled: "Run cancelled"
        default: workspace.statusLabel(of: run)
        }
    }
}

private extension MergeMethod {
    var title: String {
        switch self {
        case .mergeCommit: "Merge commit"
        case .squash: "Squash and merge"
        case .rebase: "Rebase and merge"
        }
    }
}

struct StepRow: View {
    let entry: RunTimeline.Entry
    let needsYou: Bool

    var body: some View {
        let statusColor = entry.status.displayColor(needsYou: needsYou)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StatusDot(statusColor)
                Text(entry.title).font(.system(size: 13, weight: .medium))
                if entry.iteration > 1 {
                    Text("pass \(entry.iteration)").font(.system(size: 11.5)).foregroundStyle(Theme.tertiaryText)
                }
                if let outcome = entry.outcomeTitle {
                    Chip(text: outcome, foreground: outcomeColor, background: outcomeColor.opacity(0.14))
                } else {
                    Chip(text: entry.status.displayLabel(needsYou: needsYou), foreground: statusColor, background: statusColor.opacity(0.14))
                }
                Spacer(minLength: 8)
                if entry.costUSD > 0 {
                    Text(entry.costUSD.formatted(.currency(code: "USD")))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                }
                Text(entry.startedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiaryText)
            }
            if let summary = entry.summary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .padding(.leading, 15)
            }
            ForEach(entry.issues.indices, id: \.self) { index in
                let issue = entry.issues[index]
                Text("• " + [issue.agent, issue.file].compactMap(\.self).joined(separator: " · ") + (issue.agent == nil && issue.file == nil ? "" : ": ") + issue.description)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.leading, 15)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var outcomeColor: Color {
        switch entry.outcome {
        case _ where needsYou: Theme.warning
        case StepOutcome.changesRequested, StepOutcome.failed, "rejected": Theme.warning
        default: entry.status == .failed ? Theme.danger : Theme.successText
        }
    }
}
