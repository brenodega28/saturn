import Foundation
import SaturnCore

typealias DependentTask = ChatCommands.DependentTasks.Task

struct DependentsPrompt: Identifiable {
    enum Action {
        case close(RequestCloseReason, Project)
        case delete
    }

    let id = UUID()
    let daemon: DaemonID
    let chat: Chat
    let action: Action
    let dependents: [DependentTask]

    var title: String {
        switch action {
        case .close: "Close “\(chat.title)”?"
        case .delete: "Delete “\(chat.title)”?"
        }
    }

    var message: String {
        let noun = dependents.count == 1 ? "task waits" : "tasks wait"
        let verb = dependents.count == 1 ? "It is" : "They are"
        let list = dependents.map { "• \($0.title)" }.joined(separator: "\n")
        return "\(dependents.count) \(noun) on this one, directly or through other tasks. \(verb) deleted too.\n\(list)"
    }

    var confirmTitle: String {
        let count = dependents.count
        let tail = "and Delete \(count) Dependent\(count == 1 ? "" : "s")"
        switch action {
        case .close: return "Close \(tail)"
        case .delete: return "Delete \(tail)"
        }
    }
}

extension DependentTask: Identifiable {}

extension SpecDraftTask: Identifiable {
    public var id: String { key }
}

extension ChatMessage {
    var roadmapTasks: [SpecDraftTask] {
        guard kind == .specDraft, let data = text.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode(SpecDraftInfo.self, from: data))?.tasks ?? []
    }
}
