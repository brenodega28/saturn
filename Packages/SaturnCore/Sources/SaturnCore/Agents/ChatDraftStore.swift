import Foundation
import Observation

@MainActor
@Observable
public final class ChatDraftStore {
    private struct StoredMessage: Codable {
        var text: String
        var attachments: [ChatAttachment]
    }

    private enum Key: Hashable {
        case newDraft(UUID)
        case chat(Int64)
    }

    public let directory: URL
    private var drafts: [UUID: ChatDraft] = [:]
    @ObservationIgnored private var editing: [UUID: EditingDraft] = [:]
    private var chatDrafts: [Int64: PendingMessage] = [:]
    @ObservationIgnored private var unsaved: Set<Key> = []
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private let saveDelay: Duration

    public init(directory: URL, saveDelay: Duration = .milliseconds(400)) {
        self.directory = directory
        self.saveDelay = saveDelay
        load()
    }

    public func newDrafts() -> [ChatDraft] {
        drafts.values.sorted { ($0.number, $0.createdAt) < ($1.number, $1.createdAt) }
    }

    public func newDraft(id: UUID) -> ChatDraft? {
        guard drafts[id] != nil else { return nil }
        return editing[id]?.draft
    }

    @discardableResult
    public func createNewDraft(projectID: Int64) -> ChatDraft {
        let draft = ChatDraft(projectID: projectID, number: ChatDraft.lowestUnusedNumber(among: Array(drafts.values)))
        insert(draft)
        write(.newDraft(draft.id))
        return draft
    }

    /// Text edits reach `newDrafts()` observers only when the debounced save publishes them, so typing never re-renders the sidebar per keystroke.
    public func save(_ draft: ChatDraft) {
        guard let box = editing[draft.id] else {
            insert(draft)
            markUnsaved(.newDraft(draft.id))
            return
        }
        guard box.draft != draft else { return }
        let renamed = box.draft.number != draft.number || box.draft.projectID != draft.projectID
        box.draft = draft
        if renamed { drafts[draft.id] = draft }
        markUnsaved(.newDraft(draft.id))
    }

    public func updateNewDraft(id: UUID, with message: PendingMessage) {
        guard var draft = editing[id]?.draft, draft.message != message else { return }
        draft.text = message.text
        draft.attachments = message.attachments
        draft.updatedAt = .now
        save(draft)
    }

    public func deleteNewDraft(id: UUID) {
        drafts[id] = nil
        editing[id] = nil
        unsaved.remove(.newDraft(id))
        try? FileManager.default.removeItem(at: url(for: .newDraft(id)))
    }

    public func chatDraft(chatID: Int64) -> PendingMessage? {
        chatDrafts[chatID]
    }

    public func setChatDraft(_ message: PendingMessage, chatID: Int64) {
        guard !message.text.isEmpty || !message.attachments.isEmpty else {
            clearChatDraft(chatID: chatID)
            return
        }
        guard chatDrafts[chatID] != message else { return }
        chatDrafts[chatID] = message
        markUnsaved(.chat(chatID))
    }

    public func clearChatDraft(chatID: Int64) {
        guard chatDrafts.removeValue(forKey: chatID) != nil || unsaved.contains(.chat(chatID)) else { return }
        markUnsaved(.chat(chatID))
    }

    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        let keys = unsaved
        unsaved = []
        keys.forEach(publish)
        keys.forEach(write)
    }

    private func insert(_ draft: ChatDraft) {
        drafts[draft.id] = draft
        editing[draft.id] = EditingDraft(draft)
    }

    private func publish(_ key: Key) {
        guard case .newDraft(let id) = key, let latest = editing[id]?.draft, drafts[id] != nil, drafts[id] != latest else { return }
        drafts[id] = latest
    }

    private func markUnsaved(_ key: Key) {
        unsaved.insert(key)
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.pendingSave = nil
            self?.flush()
        }
    }

    private func write(_ key: Key) {
        let url = url(for: key)
        let data: Data?
        switch key {
        case .newDraft(let id): data = (editing[id]?.draft).flatMap { try? Self.encoder.encode($0) }
        case .chat(let chatID): data = chatDrafts[chatID].flatMap { try? Self.encoder.encode(StoredMessage(text: $0.text, attachments: $0.attachments)) }
        }
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func load() {
        for url in files(in: newDraftsDirectory) {
            if let draft = try? Self.decoder.decode(ChatDraft.self, from: Data(contentsOf: url)) { insert(draft) }
        }
        for url in files(in: chatDraftsDirectory) {
            guard let chatID = Int64(url.deletingPathExtension().lastPathComponent),
                  let stored = try? Self.decoder.decode(StoredMessage.self, from: Data(contentsOf: url)) else { continue }
            chatDrafts[chatID] = PendingMessage(text: stored.text, attachments: stored.attachments)
        }
    }

    private func files(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { $0.pathExtension == "json" }
    }

    private var newDraftsDirectory: URL { directory.appending(path: "new", directoryHint: .isDirectory) }

    private var chatDraftsDirectory: URL { directory.appending(path: "chats", directoryHint: .isDirectory) }

    private func url(for key: Key) -> URL {
        switch key {
        case .newDraft(let id): newDraftsDirectory.appending(path: "\(id.uuidString.lowercased()).json")
        case .chat(let chatID): chatDraftsDirectory.appending(path: "\(chatID).json")
        }
    }

    private static let encoder = JSONEncoder()

    private static let decoder = JSONDecoder()
}

@MainActor
@Observable
private final class EditingDraft {
    var draft: ChatDraft

    init(_ draft: ChatDraft) {
        self.draft = draft
    }
}
