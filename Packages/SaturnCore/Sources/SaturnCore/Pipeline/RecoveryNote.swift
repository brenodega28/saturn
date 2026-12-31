import Foundation

enum RecoveryNote {
    static let prefix = "recovering:"
    static let quietLimit = 2

    static func failureTaskId(ofNoteTitle title: String?) -> Int64? {
        if let report = MergeReportTitle.parse(title) { return report.state.wakesCommander ? report.taskId : nil }
        guard TaskReport.reportState(fromNoteTitle: title) == .failed else { return nil }
        if let local = title.flatMap(TaskReport.Title.parse) { return local.taskId }
        return title?.split(separator: ":").dropLast().last.flatMap { Int64($0) }
    }

    static func openFailures(in messages: [ChatMessage]) -> [String] {
        if messages.last(where: { $0.kind == .agent || $0.kind == .user })?.kind == .user { return [] }
        let sinceUser = messages.lastIndex { $0.kind == .user }.map { $0 + 1 } ?? messages.startIndex
        return messages[sinceUser...].reduce(into: []) { open, message in
            guard message.kind == .note, let title = message.title else { return }
            if title.hasPrefix(prefix) {
                open.removeAll { $0 == String(title.dropFirst(prefix.count)) }
            } else if failureTaskId(ofNoteTitle: title) != nil {
                open.append(title)
            }
        }
    }

    static func isHandledQuietly(turn: ArraySlice<ChatMessage>) -> Bool {
        let notes = turn.filter { $0.kind == .note }.compactMap(\.title)
        let recovering = Set(notes.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
        guard !recovering.isEmpty else { return false }
        return notes.filter { TaskReport.reportWokeCommander(noteTitle: $0) == true }.allSatisfy(recovering.contains)
    }
}

extension AppDatabase {
    func noteRecovery(ofTask taskId: Int64, daemon: DaemonID? = nil, isMerge: Bool, in chat: Chat, alsoIn recovered: Chat? = nil) throws {
        guard let chatId = chat.id else { return }
        let messages = try chatMessages(taskId: chatId)
        let matches = { (title: String) in
            RecoveryNote.failureTaskId(ofNoteTitle: title) == taskId
                && (MergeReportTitle.parse(title) != nil) == isMerge
                && (daemon.map { title.contains($0.uuidString.lowercased()) } ?? true)
        }
        let spent = messages.count { message in
            message.title.map { $0.hasPrefix(RecoveryNote.prefix) && matches(String($0.dropFirst(RecoveryNote.prefix.count))) } ?? false
        }
        guard spent < RecoveryNote.quietLimit else { return }
        guard let failure = RecoveryNote.openFailures(in: messages).last(where: matches) else { return }
        for quieted in [chat, recovered].compactMap({ $0 }) {
            guard let quietedId = quieted.id else { continue }
            try insert(ChatMessage(
                projectId: quieted.projectId, taskId: quietedId, kind: .note,
                text: "Trying to fix task \(taskId) before telling the user.",
                title: RecoveryNote.prefix + failure, createdAt: .now
            ))
        }
    }
}
