import Foundation

public enum SpecWorkerEditError: Error, LocalizedError, Equatable {
    case notOpen
    case unknownTask(String)
    case noWorker(Int)
    case unknownModel(String)
    case wrongRole(role: String, kind: AgentKind, allowed: [String])
    case fixedRole(String)

    public var errorDescription: String? {
        switch self {
        case .notOpen: "spec is not open"
        case .unknownTask(let key): "The spec has no task “\(key)”."
        case .noWorker(let index): "The spec has no worker at position \(index)."
        case .unknownModel(let model): "Unknown model “\(model)”."
        case .wrongRole(let role, let kind, let allowed):
            "“\(role)” isn’t a \(kind.rawValue) profile in this project. Use one of: \(allowed.isEmpty ? "none" : allowed.joined(separator: ", "))."
        case .fixedRole(let role): "The role of “\(role)” can’t be changed."
        }
    }
}

public struct SpecWorkerEdit: Sendable, Hashable {
    public var chatId: Int64
    public var draftId: String?
    public var taskKey: String?
    public var index: Int
    public var role: String?
    public var model: String?

    public init(chatId: Int64, draftId: String? = nil, taskKey: String? = nil, index: Int, role: String? = nil, model: String? = nil) {
        self.chatId = chatId
        self.draftId = draftId
        self.taskKey = taskKey
        self.index = index
        self.role = role
        self.model = model
    }
}

public struct SpecWorkerEditor: Sendable {
    public let database: AppDatabase
    public let paths: AppPaths

    public init(database: AppDatabase, paths: AppPaths) {
        self.database = database
        self.paths = paths
    }

    public func apply(_ edit: SpecWorkerEdit) throws -> SpecDraftInfo {
        guard let chat = try database.task(id: edit.chatId) else { throw SpecWorkerEditError.notOpen }
        let draftId = SpecKey.normalized(edit.draftId)
        guard var message = try openCard(chatId: edit.chatId, draftId: draftId), var info = message.specDraft else { throw SpecWorkerEditError.notOpen }
        let store = SpecStore(paths: paths, database: database)
        let url = store.draftURL(projectId: chat.projectId, taskId: edit.chatId, draftId: draftId)
        guard var document = try store.draft(projectId: chat.projectId, taskId: edit.chatId, draftId: draftId),
              [.draft, .rejected].contains(document.status) else { throw SpecWorkerEditError.notOpen }
        let config = ProjectConfigLoader.load(repository: try targetProject(of: chat, info: info).filesRoot)
        try change(&document, edit, config: config)
        try store.write(document, to: url)
        info.workers = document.workers.isEmpty ? nil : document.workers
        info.tasks = document.tasks.isEmpty ? nil : document.tasks.map(SpecDraftTask.init)
        message.text = info.json
        try database.save(message)
        return info
    }

    private func openCard(chatId: Int64, draftId: String?) throws -> ChatMessage? {
        try database.chatMessages(taskId: chatId).last {
            $0.kind == .specDraft && $0.status == .open && SpecKey.normalized($0.specDraft?.draftId) == draftId
        }
    }

    private func targetProject(of chat: Chat, info: SpecDraftInfo) throws -> Project {
        if let id = info.projectId, let target = try database.project(id: id) { return target }
        guard let home = try database.project(id: chat.projectId) else { throw SpecWorkerEditError.notOpen }
        return home
    }

    private func change(_ document: inout SpecDocument, _ edit: SpecWorkerEdit, config: ProjectConfig) throws {
        if let key = edit.taskKey {
            guard let task = document.tasks.firstIndex(where: { $0.key == key }) else { throw SpecWorkerEditError.unknownTask(key) }
            document.tasks[task].workers = try edited(document.tasks[task].workers, edit, config: config)
        } else {
            document.workers = try edited(document.workers, edit, config: config)
        }
    }

    private func edited(_ workers: [SpecWorker], _ edit: SpecWorkerEdit, config: ProjectConfig) throws -> [SpecWorker] {
        guard workers.indices.contains(edit.index) else { throw SpecWorkerEditError.noWorker(edit.index) }
        let worker = workers[edit.index]
        let role = edit.role?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let model = edit.model?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let role, role != worker.role { try Self.checkRole(role, replacing: worker, config: config) }
        if let model, !ModelCatalog.isValid(model) { throw SpecWorkerEditError.unknownModel(model) }
        guard role != nil || model != nil else { return workers }
        var updated = workers
        updated[edit.index] = worker.editing(role: role, model: model)
        return updated
    }

    static func checkRole(_ role: String, replacing worker: SpecWorker, config: ProjectConfig) throws {
        let kind = config.agentProfile(worker.role)?.kind ?? worker.kind
        guard AgentKind.spawnable.contains(kind) else { throw SpecWorkerEditError.fixedRole(worker.name) }
        let allowed = roles(of: kind, config: config)
        guard allowed.contains(role) else { throw SpecWorkerEditError.wrongRole(role: role, kind: kind, allowed: allowed) }
    }

    static func roles(of kind: AgentKind, config: ProjectConfig) -> [String] {
        let plain = config.replacedKinds.contains(kind) ? [] : [kind.rawValue]
        return config.profileIDs(of: kind) + plain
    }
}
