import Foundation

struct CrossDaemonTask {
    static let reportMarker = "\(TaskReport.marker):remote"

    let daemon: String
    let taskID: Int64
    let originChatID: Int64
    let title: String
    let label: String
    let machine: String
    let runsOn: String
    let lastState: String?

    var link: String { ChatLink(requestID: taskID, daemon: DaemonID(uuidString: daemon)).url.absoluteString }
    var createdNote: String { "Created task “\(title)” \(label) — \(link)" }
    var lastReport: String { "last report \(lastState ?? "none")" }

    func line(_ status: String) -> String {
        "- task \(taskID) “\(title)” \(label), daemon \(daemon): \(status)"
    }

    func line(from summaries: [RemoteTaskSummary]?) -> String {
        guard let summaries else { return line("\(machine) is unreachable; \(lastReport)") }
        guard let summary = summaries.first(where: { $0.taskId == taskID }) else { return line("gone from \(machine)") }
        var fields = ["status \(summary.status)", "stage \(summary.stage)"]
        if let step = summary.step { fields.append("step “\(step)”") }
        fields.append("cost \(summary.cost.formatted(.currency(code: "USD")))")
        return line(fields.joined(separator: "; "))
    }

    @MainActor
    func report(_ state: TaskReportState, database: AppDatabase, chatSession: ChatSession?) {
        guard let chat = try? database.task(id: originChatID) else { return }
        _ = try? database.insert(ChatMessage(
            projectId: chat.projectId, taskId: originChatID, kind: .note, text: "Task “\(title)” \(label) \(state.phrase) — \(link)",
            title: "\(Self.reportMarker):\(daemon):\(taskID):\(state.rawValue)", createdAt: .now
        ))
        guard state.wakesCommanderForRemoteTask else { return }
        chatSession?.wakeCommander(chat, with: commanderPrompt(state))
    }

    @MainActor
    func commanderPrompt(_ state: TaskReportState) -> String {
        let update = "Saturn task update (not written by the user): task \(taskID) “\(title)” \(label) \(state.phrase). Link: \(link)"
        guard state != .finished else {
            return update + "\n" + TaskReport.finishedFollowUp(readChat: "`\(HandoffTool.readChat.qualifiedName)` (pass daemon \(daemon))")
        }
        if state == .failed {
            return update + "\nIt runs on \(runsOn) (daemon \(daemon)). " + TaskReport.failedFollowUp(
                readChat: "`\(HandoffTool.readChat.qualifiedName)` (pass daemon \(daemon))",
                messageTask: "`\(HandoffTool.messageTask.qualifiedName)` (pass daemon \(daemon))"
            )
        }
        return """
        \(update)
        It runs on \(runsOn) (daemon \(daemon)) and its Pilot handles the work. Check it with `\(HandoffTool.listTasks.qualifiedName)` or `\(HandoffTool.readChat.qualifiedName)` (pass that daemon), pass instructions with `\(HandoffTool.messageTask.qualifiedName)` (pass that daemon), and tell the user briefly when it matters to them.
        """
    }
}
