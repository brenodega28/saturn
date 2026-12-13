import SaturnCore
import SaturnUI
import SwiftUI

struct HoldCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    let project: Project
    let hold: RunHold
    let timeline: RunTimeline
    let reload: () -> Void

    var body: some View {
        switch hold.reason {
        case .planLimit:
            PlanLimitHoldCard(title: hold.planLimit.map { PlanLimitNotice.paused($0) } ?? hold.message, detail: nil, run: run, reload: reload)
        case _ where RunEngine.isFailedFinish(hold) && timeline.approvedEntry != nil:
            ApprovalCard(run: run, title: timeline.approvedEntry?.title ?? hold.message, detail: nil, reload: reload)
        case .approval:
            ApprovalCard(run: run, title: hold.message, detail: timeline.holdItem?.body, reload: reload)
        case .loopLimit:
            DecisionCard(title: hold.message, detail: timeline.holdItem?.body, isStuck: true) {
                DecisionButtons(
                    primary: ("Allow another round", "Allow one more loop back, then ask again"),
                    secondary: ("Stop here", "Stop the run here"),
                    failureTitle: "Couldn’t resolve the loop limit",
                    keys: (ActionKey.loopLimit(run, continueOnce: true), ActionKey.loopLimit(run, continueOnce: false)),
                    reload: reload
                ) { model, continueOnce in workspace.resolveLoopLimit(run, continueOnce: continueOnce) }
            }
        case .gates:
            DecisionCard(title: hold.message, detail: timeline.holdItem?.body) {
                DecisionButtons(
                    primary: ("Allow and continue", "Accept these findings, including any new dependencies, and carry on"),
                    secondary: ("Ask for an alternative", "Send the findings back to the authors to fix"),
                    failureTitle: "Couldn’t resolve the gate findings",
                    keys: (ActionKey.gates(run, proceed: true), ActionKey.gates(run, proceed: false)),
                    reload: reload
                ) { model, proceed in workspace.resolveGates(run, proceed: proceed) }
            }
        case .stepFailed where hold.isChecksExhausted(in: workspace.runPipeline(run)):
            ChecksExhaustedCard(run: run, project: project, rounds: run.checkRounds(in: project), reload: reload)
        case .stepFailed, .timedOut:
            DecisionCard(title: hold.message, detail: timeline.holdItem?.body, isStuck: true) {
                DecisionButtons(
                    primary: ("Retry", "Run the step again"),
                    secondary: ("Stop here", "Stop the run here"),
                    failureTitle: "Couldn’t resolve the failure",
                    keys: (ActionKey.failure(run, retry: true), ActionKey.failure(run, retry: false)),
                    reload: reload
                ) { model, retry in workspace.resolveFailure(run, retry: retry) }
            }
        }
    }
}

struct PlanLimitHoldCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let title: String
    let detail: String?
    let run: Run
    let reload: () -> Void

    var body: some View {
        PlanLimitHoldContent(
            title: title, detail: detail,
            resume: { workspace.resumePlanLimitHold(run, anyway: true); reload() },
            fail: { workspace.resumePlanLimitHold(run, anyway: false); reload() },
            resumeKey: ActionKey.planLimit(run, resume: true), failKey: ActionKey.planLimit(run, resume: false)
        )
    }
}

struct PlanLimitHoldContent: View {
    let title: String
    let detail: String?
    let resume: () -> Void
    let fail: () -> Void
    var resumeKey = "planLimit:resume"
    var failKey = "planLimit:fail"

    var body: some View {
        DecisionCard(title: title, detail: detail ?? "Saturn resumes this run on its own when the limit resets.") {
            HStack(spacing: 8) {
                ActionButton("Resume anyway", key: resumeKey, blockedBy: [resumeKey, failKey], action: resume)
                    .buttonStyle(PrimaryPillStyle())
                    .help("Ignore the limit guard for this run and continue now")
                ActionButton("Fail", key: failKey, blockedBy: [resumeKey, failKey], action: fail)
                    .buttonStyle(SecondaryPillStyle())
                    .help("Stop the run here")
            }
        }
    }
}

struct DecisionCard<Actions: View>: View {
    let title: String
    let detail: String?
    var isStuck = false
    var isReady = false
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Tokens.text).fixedSize(horizontal: false, vertical: true)
            if let detail, !detail.isEmpty, detail != title {
                Text(detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Tokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            actions
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(line))
    }

    private var background: Color {
        isStuck ? Tokens.stuckBackground : isReady ? Tokens.readyBackground : Tokens.needBackground
    }

    private var line: Color {
        isStuck ? Tokens.stuckLine : isReady ? Tokens.readyLine : Tokens.needLine
    }
}

private struct DecisionButtons: View {
    @Environment(AppModel.self) private var model
    let primary: (title: String, help: String)
    let secondary: (title: String, help: String)
    let failureTitle: String
    let keys: (primary: String, secondary: String)
    let reload: () -> Void
    let resolve: (AppModel, Bool) -> Void

    var body: some View {
        let both = [keys.primary, keys.secondary]
        HStack(spacing: 8) {
            ActionButton(primary.title, key: keys.primary, blockedBy: both) { decide(true) }
                .buttonStyle(PrimaryPillStyle())
                .help(primary.help)
            ActionButton(secondary.title, key: keys.secondary, blockedBy: both) { decide(false) }
                .buttonStyle(SecondaryPillStyle())
                .help(secondary.help)
        }
    }

    private func decide(_ choice: Bool) {
        resolve(model, choice)
        reload()
    }
}

struct ApprovalCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    let title: String
    let detail: String?
    let reload: () -> Void
    @State private var pendingHold: RunHold??

    var body: some View {
        ApprovalCardContent(
            title: title, detail: detail, baseBranch: run.baseBranch ?? "main", progress: progress,
            keyGroup: ActionKey.approvalGroup(run), resolve: resolve, openChanges: { workspace.openChanges(for: run) }, openMergeQueue: openMergeQueue
        )
        .task(id: pendingHold) {
            guard pendingHold != nil else { return }
            try? await Task.sleep(for: .seconds(15))
            pendingHold = nil
        }
    }

    private var hold: RunHold? {
        run.id.flatMap { workspace.connection.holds[$0] }
    }

    private var progress: FinishProgress? {
        if let pendingHold, pendingHold == hold, let id = run.id { return FinishProgress(runId: id, phase: .preparingDelivery) }
        return FinishProgress.shown(run: run, hold: hold, live: workspace.live)
    }

    private func resolve(approved: Bool, note: String?) {
        if approved { pendingHold = .some(hold) }
        workspace.resolveApproval(run, approved: approved, note: note)
        reload()
    }

    private func openMergeQueue() {
        let owner = workspace.live.mergeQueue?.first { $0.runId == run.id }?.ownerChatId
        if let owner {
            workspace.openChat(id: owner)
        } else if let main = try? workspace.database.mainChat(projectId: run.projectId) {
            workspace.openChat(main)
        }
    }
}

struct ApprovalCardContent: View {
    let title: String
    let detail: String?
    let baseBranch: String
    let progress: FinishProgress?
    let keyGroup: String
    let resolve: (_ approved: Bool, _ note: String?) -> Void
    let openChanges: () -> Void
    let openMergeQueue: () -> Void
    @State private var isRequestingChanges = false
    @State private var note = ""

    var body: some View {
        DecisionCard(title: title, detail: detail, isStuck: progress?.isFailed == true, isReady: true) {
            if let progress, !progress.isFailed {
                FinishProgressRow(progress: progress, openMergeQueue: openMergeQueue)
            } else {
                if let progress {
                    Text(progress.label)
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.stuck)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel("Couldn’t deliver: \(progress.label)")
                }
                decision
            }
        }
    }

    @ViewBuilder private var decision: some View {
        if isRequestingChanges {
            NoteField(prompt: "What should change?", note: $note, sendTitle: "Request Changes", sendKey: keyGroup + "changes", cancel: { isRequestingChanges = false }) {
                let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                resolve(false, trimmed.isEmpty ? nil : trimmed)
            }
        } else {
            HStack(spacing: 8) {
                ActionButton("Approve & merge into \(baseBranch)", key: keyGroup + "approve", blockedBy: [keyGroup]) { resolve(true, nil) }
                    .buttonStyle(PrimaryPillStyle())
                    .help("Approve the work; the run then merges it on this Mac")
                ActionButton("Request changes", key: keyGroup + "changes", blockedBy: [keyGroup]) { isRequestingChanges = true }
                    .buttonStyle(SecondaryPillStyle())
                    .help("Send the work back with a note")
                Button("Open in Changes →", action: openChanges)
                    .buttonStyle(.plain)
                    .foregroundStyle(Tokens.link)
                    .font(.system(size: 13.5))
                    .help("Open the run’s diffs in Changes")
            }
        }
    }
}

struct FinishProgressRow: View {
    let progress: FinishProgress
    let openMergeQueue: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if progress.phase == .queued {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Tokens.done).accessibilityHidden(true)
                Button(progress.label, action: openMergeQueue)
                    .buttonStyle(.plain)
                    .foregroundStyle(Tokens.link)
                    .help("Open the Merge queue")
            } else {
                ProgressView().controlSize(.small)
                Text(progress.label).foregroundStyle(Tokens.text2)
            }
        }
        .font(.system(size: 13.5))
        .accessibilityElement(children: .combine)
    }
}

struct NoteField: View {
    let prompt: String
    @Binding var note: String
    let sendTitle: String
    var sendKey: String?
    let cancel: () -> Void
    let send: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(prompt, text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(2...6)
                .focused($isFocused)
                .padding(10)
                .background(Color.black.opacity(0.25), in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityLabel(prompt)
                .onAppear { isFocused = true }
            HStack(spacing: 8) {
                ActionButton(sendTitle, key: sendKey ?? "note:\(sendTitle)", action: send)
                    .buttonStyle(PillButtonStyle(.primary, height: 30))
                    .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", action: cancel)
                    .buttonStyle(PillButtonStyle(height: 30))
            }
        }
    }
}
