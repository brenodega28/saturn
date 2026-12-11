import SaturnCore
import SaturnUI
import SwiftUI

struct TaskApprovalCard: View {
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
        var state: TaskApprovalState
        var progress: FinishProgress?
    }

    var body: some View {
        Group {
            if let snapshot {
                switch snapshot.state {
                case .waiting:
                    live(snapshot)
                case .approved(merged: false, _) where snapshot.progress != nil:
                    live(snapshot)
                default:
                    TaskApprovalOutcomeRow(title: taskTitle(snapshot), state: snapshot.state, openTask: openTask)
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

    private func live(_ snapshot: Snapshot) -> some View {
        TaskApprovalLiveCard(
            taskTitle: taskTitle(snapshot), run: snapshot.run, title: title(snapshot),
            detail: snapshot.progress == nil ? snapshot.timeline.holdItem?.body ?? snapshot.hold?.body : nil, openTask: openTask, reload: refresh
        )
    }

    private func title(_ snapshot: Snapshot) -> String {
        let held = snapshot.hold?.reason == .approval ? snapshot.hold?.message : nil
        return held ?? snapshot.timeline.approvedEntry?.title ?? "Approve “\(taskTitle(snapshot))”"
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
            state: TaskApprovalState.of(run: run, hold: hold, timeline: timeline, stepId: stepId),
            progress: FinishProgress.shown(run: run, hold: hold, live: workspace.live)
        )
        if latest != snapshot { snapshot = latest }
    }
}

struct TaskApprovalLiveCard: View {
    let taskTitle: String
    let run: Run
    let title: String
    let detail: String?
    let openTask: () -> Void
    let reload: () -> Void

    var body: some View {
        TaskApprovalFrame(taskTitle: taskTitle, openTask: openTask) {
            ApprovalCard(run: run, title: title, detail: detail, reload: reload)
        }
    }
}

struct TaskApprovalFrame<Card: View>: View {
    let taskTitle: String
    let openTask: () -> Void
    @ViewBuilder let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(taskTitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text2).lineLimit(1)
                OpenTaskButton(action: openTask)
            }
            card
        }
    }
}

struct OpenTaskButton: View {
    let action: () -> Void

    var body: some View {
        Button("Open task", action: action)
            .buttonStyle(.plain)
            .foregroundStyle(Tokens.link)
            .font(.system(size: 12.5))
            .help("Open the task’s chat")
    }
}

struct TaskApprovalOutcomeRow: View {
    let title: String
    let state: TaskApprovalState
    let openTask: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).accessibilityHidden(true)
            Text("\(Text(title).fontWeight(.semibold).foregroundStyle(Tokens.text))  \(Text(label).foregroundStyle(color))")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            OpenTaskButton(action: openTask)
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(line))
    }

    private var symbol: String {
        switch state {
        case .waiting: "•"
        case .approved(let merged, let error): merged || error == nil ? "✓" : "✗"
        case .changesRequested: "↩"
        }
    }

    var label: String {
        switch state {
        case .waiting: "Waiting for you"
        case .approved(true, _): "Approved · merged"
        case .approved(false, let error?): "Merge failed: \(error)"
        case .approved(false, nil): "Approved · merging…"
        case .changesRequested: "Changes requested"
        }
    }

    private var color: Color {
        switch state {
        case .approved(true, _): Tokens.done
        case .approved(false, _?): Tokens.stuck
        case .approved(false, nil): Tokens.build
        case .waiting, .changesRequested: Tokens.idle
        }
    }

    private var background: Color {
        switch state {
        case .approved(true, _): Tokens.doneBackground
        case .approved(false, _?): Tokens.stuckBackground
        default: Color.clear
        }
    }

    private var line: Color {
        switch state {
        case .approved(true, _): Tokens.doneLine
        case .approved(false, _?): Tokens.stuckLine
        default: Tokens.hair
        }
    }
}
