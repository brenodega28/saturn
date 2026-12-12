import SaturnCore
import SaturnUI
import SwiftUI

struct TaskGateCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let taskId: Int64
    let runId: Int64
    let stepId: Int64
    @State private var snapshot: Snapshot?

    struct Snapshot: Equatable {
        var task: Chat?
        var run: Run
        var hold: RunHold?
        var timeline: RunTimeline
        var state: TaskGateState
    }

    var body: some View {
        Group {
            if let snapshot {
                if snapshot.state == .waiting {
                    TaskApprovalFrame(taskTitle: taskTitle(snapshot), openTask: openTask) {
                        TaskGateCardContent(
                            title: snapshot.hold?.message ?? "Gate findings need your decision",
                            detail: snapshot.timeline.holdItem?.body ?? snapshot.hold?.body,
                            run: snapshot.run,
                            resolve: { proceed in
                                workspace.resolveGates(snapshot.run, proceed: proceed)
                                refresh()
                            }
                        )
                    }
                } else {
                    TaskGateOutcomeRow(title: taskTitle(snapshot), state: snapshot.state, openTask: openTask)
                }
            }
        }
        .task(id: runId) {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: workspace.connection.revision) { refresh() }
    }

    private func taskTitle(_ snapshot: Snapshot) -> String {
        snapshot.task?.title ?? snapshot.run.title
    }

    private func openTask() {
        workspace.openChat(id: taskId)
    }

    private func refresh() {
        guard let run = workspace.connection.run(id: runId), let timeline = workspace.timeline(for: run) else { return }
        let hold = workspace.connection.hold(runID: runId)
        let latest = Snapshot(
            task: try? workspace.database.task(id: taskId), run: run, hold: hold, timeline: timeline,
            state: TaskGateState.of(run: run, hold: hold, timeline: timeline, stepId: stepId)
        )
        if latest != snapshot { snapshot = latest }
    }
}

struct TaskGateCardContent: View {
    let title: String
    let detail: String?
    let run: Run
    let resolve: (_ proceed: Bool) -> Void

    var body: some View {
        let keys = (accept: ActionKey.gates(run, proceed: true), sendBack: ActionKey.gates(run, proceed: false))
        DecisionCard(title: title, detail: detail) {
            HStack(spacing: 8) {
                ActionButton("Allow and continue", key: keys.accept, blockedBy: [keys.accept, keys.sendBack]) { resolve(true) }
                    .buttonStyle(PrimaryPillStyle())
                    .help("Accept these findings, including any new dependencies, and carry on")
                ActionButton("Ask for an alternative", key: keys.sendBack, blockedBy: [keys.accept, keys.sendBack]) { resolve(false) }
                    .buttonStyle(SecondaryPillStyle())
                    .help("Send the findings back to the authors to fix")
            }
        }
    }
}

struct TaskGateOutcomeRow: View {
    let title: String
    let state: TaskGateState
    let openTask: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(state == .sentBack ? "↩" : "✓").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.idle).accessibilityHidden(true)
            Text("\(Text(title).fontWeight(.semibold).foregroundStyle(Tokens.text))  \(Text(label).foregroundStyle(Tokens.idle))")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            OpenTaskButton(action: openTask)
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair))
    }

    var label: String {
        switch state {
        case .waiting: "Waiting for you"
        case .accepted: "Accepted"
        case .sentBack: "Sent back"
        }
    }
}
