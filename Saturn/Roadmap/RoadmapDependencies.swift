import Foundation
import GRDB
import SaturnCore

struct DependentTask: Codable, Sendable, Hashable, Identifiable {
    var id: Int64
    var title: String
}

struct DependentsResponse: Codable, Sendable {
    var dependents: [DependentTask]
}

struct ChatDependents: DaemonCommand {
    static let name = "chat.dependents"
    typealias Response = DependentsResponse
    var chatID: Int64
}

struct CloseChatWithDependents: DaemonCommand {
    static let name = "chat.close"
    typealias Response = Chat
    var chatID: Int64
    var reason: RequestCloseReason
    var withDependents: Bool
}

struct DeleteChatWithDependents: DaemonCommand {
    static let name = "chat.delete"
    var chatID: Int64
    var withDependents: Bool
}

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

enum WaitingOn {
    static func titles(dependsOn: [Int64], chats: [Int64: Chat]) -> [String] {
        dependsOn.compactMap { id in chats[id].flatMap { isMerged($0) ? nil : $0.title } }
    }

    static func isMerged(_ chat: Chat) -> Bool {
        chat.isClosed && chat.closeReason == .done
    }

    static func detail(_ titles: [String]) -> String? {
        guard let first = titles.first else { return nil }
        return titles.count > 1 ? "Waiting on \(first) +\(titles.count - 1)" : "Waiting on \(first)"
    }

    static func dependencies(in database: AppDatabase, projectID: Int64) -> [Int64: [Int64]] {
        let rows = try? database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, dependsOnTaskIds FROM task WHERE projectId = ? AND dependsOnTaskIds IS NOT NULL", arguments: [projectID])
        }
        var result: [Int64: [Int64]] = [:]
        for row in rows ?? [] {
            let id: Int64 = row["id"]
            let json: String = row["dependsOnTaskIds"]
            if let ids = try? JSONDecoder().decode([Int64].self, from: Data(json.utf8)), !ids.isEmpty { result[id] = ids }
        }
        return result
    }
}

struct RoadmapTask: Codable, Sendable, Hashable, Identifiable {
    var key: String
    var title: String
    var brief: String
    var dependsOn: [String]
    var workers: [SpecWorker]

    var id: String { key }
}

extension ChatMessage {
    var roadmapTasks: [RoadmapTask] {
        struct Payload: Decodable { var tasks: [RoadmapTask]? }
        guard kind == .specDraft else { return [] }
        return (try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)))?.tasks ?? []
    }
}
