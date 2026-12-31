import Foundation

public enum MajorTaskSeed {
    static let specNoteTitle = "major-task-spec"

    static func spec(_ roadmap: SpecDocument) -> String {
        var parts = ["Roadmap “\(roadmap.title)”"]
        let summary = roadmap.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty { parts.append("Summary:\n\(summary)") }
        if !roadmap.interfaces.isEmpty { parts.append("Interfaces:\n" + roadmap.interfaces.map { "- \($0)" }.joined(separator: "\n")) }
        if !roadmap.outOfScope.isEmpty { parts.append("Out of scope:\n" + roadmap.outOfScope.map { "- \($0)" }.joined(separator: "\n")) }
        if !roadmap.acceptanceCriteria.isEmpty {
            parts.append("Acceptance criteria:\n" + roadmap.acceptanceCriteria.map { "- \($0.text)" }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    static func taskList(_ tasks: [Chat]) -> String {
        let lines = tasks.map { task in
            let after = task.dependsOnTaskIds.flatMap { $0.isEmpty ? nil : $0 }.map { "; after \($0.map { "task \($0)" }.joined(separator: ", "))" } ?? ""
            return "- task \(task.id ?? 0) “\(task.title)”\(after) — \(TaskReport.link(task.id ?? 0))"
        }
        return "Tasks:\n" + lines.joined(separator: "\n")
    }

    static func prompt(for major: Chat, commanderTitle: String?, spec: String?, tasks: [Chat]) -> String {
        let summary = major.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let roadmap = spec ?? (summary.isEmpty ? "Roadmap “\(major.title)”" : "Roadmap “\(major.title)”\n\nSummary:\n\(summary)")
        return """
        Saturn note (not written by the user): you are the Pilot of the major task “\(major.title)”\(commanderTitle.map { ", created from the Commander chat “\($0)”" } ?? ""). The user approved this roadmap; its tasks run on their own, each with its own Pilot, and they don't start runs of their own here.

        \(roadmap)

        \(taskList(tasks))

        You oversee these tasks. Saturn sends you their updates (finished, failed, needs you, ready to merge) instead of the Commander. Check a task with `\(HandoffTool.listTasks.qualifiedName)` or `\(HandoffTool.readChat.qualifiedName)` and pass direction with `\(HandoffTool.messageTask.qualifiedName)`. Step in only when a task fails or needs direction; otherwise stay quiet. Task cards (questions, holds, gate decisions and approvals) already reach the user in the Commander chat, so don't relay them.

        Report to the Commander once: Saturn finishes this major task and tells the Commander when every task has merged, so you don't need to. When a task fails, find the cause and try different fixes with its Pilot first. If you still need help the tasks' Pilots can't give, ask with `\(HandoffTool.askHuman.qualifiedName)`, saying what you tried and exactly what you need; that reaches the Commander and the user.
        """
    }

    static func update(_ task: Chat, state: TaskReportState) -> String {
        let update = "Saturn task update (not written by the user): task \(task.id ?? 0) “\(task.title)” of your major task \(state.phrase). Link: \(TaskReport.link(task.id ?? 0))"
        switch state {
        case .finished:
            return update + "\nNothing to do unless it changes the plan for the other tasks; Saturn starts tasks that waited on it."
        case .readyToMerge:
            return update + "\nThe user approves the merge from its card; nothing to do unless something looks wrong."
        case .failed:
            return update + "\n" + TaskReport.failedFollowUp(readChat: "`\(HandoffTool.readChat.qualifiedName)`", messageTask: "`\(HandoffTool.messageTask.qualifiedName)`")
        case .needsYou, .gateDecision:
            return update + "\nRead its chat with `\(HandoffTool.readChat.qualifiedName)` and step in with `\(HandoffTool.messageTask.qualifiedName)` if its Pilot needs direction. Its cards already reach the user; if you still need help after trying to settle it yourself, ask with `\(HandoffTool.askHuman.qualifiedName)`."
        }
    }
}
