import Foundation

public enum TaskSeed {
    static func note(parentTitle: String, brief: String) -> String {
        let body = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Task started from “\(parentTitle)”" + (body.isEmpty ? "" : "\n\n\(body)")
    }

    static func prompt(for task: Chat, parentTitle: String?, specPath: String?) -> String {
        var parts = [
            "Saturn note (not written by the user): you are the Pilot of the task “\(task.title)”\(parentTitle.map { ", created from the Commander chat “\($0)”" } ?? ""). The user approved its spec; run this one task to done as its Pilot.",
        ]
        if let specPath { parts.append("Its approved spec is `\(specPath)` on the run branch.") }
        let brief = task.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !brief.isEmpty { parts.append("Brief and spec summary:\n\n\(brief)") }
        return parts.joined(separator: "\n\n")
    }
}
