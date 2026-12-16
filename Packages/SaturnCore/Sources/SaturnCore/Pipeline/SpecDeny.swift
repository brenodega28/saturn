import Foundation
import GRDB

public enum SpecDenyError: Error, LocalizedError, Equatable {
    case noOpenSpec
    case denied

    public var errorDescription: String? {
        switch self {
        case .noOpenSpec: "This chat has no open spec to deny."
        case .denied: "This spec was denied; draft a new one to start a task."
        }
    }
}

extension AppDatabase {
    public func openSpecDrafts(chatId: Int64) throws -> [ChatMessage] {
        try chatMessages(taskId: chatId).filter { $0.kind == .specDraft && ($0.status == .open || $0.status == .starting) }
    }

    public func isSpecDenied(chatId: Int64, draftId: String?) throws -> Bool {
        let key = SpecKey.normalized(draftId)
        let latest = try allChatMessages(taskId: chatId).last { $0.kind == .specDraft && SpecKey.normalized($0.specDraft?.draftId) == key }
        return latest?.status == .denied
    }

    static func denyOpenSpecDrafts(chatId: Int64, db: Database) throws {
        try db.execute(
            sql: "UPDATE chatMessage SET status = ? WHERE taskId = ? AND kind = ? AND status IN (?, ?) AND clearedAt IS NULL",
            arguments: [
                ProposalStatus.denied.rawValue, chatId, ChatMessageKind.specDraft.rawValue,
                ProposalStatus.open.rawValue, ProposalStatus.starting.rawValue,
            ]
        )
    }
}

extension ChatSession {
    static func specDeniedNote(title: String) -> String {
        "Saturn note (not written by the user): The user denied the spec “\(title)”. Don't create a task from it."
    }

    public func denySpec(chatId: Int64, draftId: String?) async throws {
        guard try database.task(id: chatId) != nil else { throw ChatActionError.notFound }
        let open = try database.openSpecDrafts(chatId: chatId)
        let key = SpecKey.normalized(draftId)
        let match = draftId == nil ? open.last : open.last { SpecKey.normalized($0.specDraft?.draftId) == key }
        guard var card = match else { throw SpecDenyError.noOpenSpec }
        card.status = .denied
        try database.save(card)
        await closeDraft(of: card)
        let title = card.title ?? "Untitled spec"
        pendingSpecNotes[chatId, default: []].append(Self.specDeniedNote(title: title))
    }

    func closeDraft(of card: ChatMessage) async {
        let draftId = card.specDraft?.draftId
        let store = SpecStore(paths: runtime.paths, database: database)
        let url = store.draftURL(projectId: card.projectId, taskId: card.taskId, draftId: draftId)
        logged("rejecting the denied spec") {
            guard var document = try store.draft(projectId: card.projectId, taskId: card.taskId, draftId: draftId),
                  [.draft, .approved, .rejected].contains(document.status) else { return }
            document.status = .rejected
            try store.write(document, to: url)
        }
        await driver.specReviews?.endSpecReview(key: SpecKey(taskId: card.taskId, draftId: draftId))
    }

    func takeSpecNotes(chatId: Int64) -> String? {
        pendingSpecNotes.removeValue(forKey: chatId).map { $0.joined(separator: "\n\n") }
    }

    func refuseDeniedSpec(chatId: Int64, draftId: String?) throws {
        if try database.isSpecDenied(chatId: chatId, draftId: draftId) { throw SpecDenyError.denied }
    }
}
