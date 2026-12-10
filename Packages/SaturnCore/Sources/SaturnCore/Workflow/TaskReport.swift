import Foundation
import GRDB

public enum TaskReportState: String, Sendable, Hashable, CaseIterable {
    case readyToMerge = "ready-to-merge"
    case needsYou = "needs-you"
    case finished
    case failed

    public static func of(_ facts: ChatStage.Facts) -> TaskReportState? {
        switch ChatStage.of(facts) {
        case .finished, .done: .finished
        case .stuck: facts.latestRun?.status == .failed ? .failed : .needsYou
        case .needsYou: .needsYou
        case .readyToMerge: .readyToMerge
        case .building, .inReview, .idle, .dropped: nil
        }
    }

    var phrase: String {
        switch self {
        case .readyToMerge: "is ready to merge"
        case .needsYou: "needs you"
        case .finished: "finished"
        case .failed: "failed"
        }
    }
}

@MainActor
public final class TaskReport {
    static let marker = "task-report"
    private weak var chat: LeadChat?
    private let startedAt: Date
    private var observed: [Int64: TaskReportState?] = [:]
    private var observation: AnyDatabaseCancellable?
    private var pending: Task<Void, Never>?
    var debounce: Duration = .milliseconds(300)

    init(chat: LeadChat, now: Date = .now) {
        self.chat = chat
        self.startedAt = now
    }

    func start() {
        guard let database = chat?.database, !database.isReplica, observation == nil else { return }
        observation = DatabaseRegionObservation(tracking: Table("task"), Table("run"), Table("chatRequest"), Table("permissionRequest"), Table("leadMessage")).start(
            in: database.writer,
            onError: { _ in },
            onChange: { [weak self] _ in Task { @MainActor in self?.schedule() } }
        )
    }

    private func schedule() {
        guard pending == nil else { return }
        pending = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            self?.pending = nil
            self?.check()
        }
    }

    public func check(now: Date = .now) {
        guard let chat, let tasks = try? chat.database.childTasks() else { return }
        for task in tasks where task.closedAt.map({ now.timeIntervalSince($0) < 86_400 }) ?? true {
            check(task, chat: chat)
        }
    }

    private func check(_ task: Chat, chat: LeadChat) {
        guard let taskId = task.id, let parentId = task.parentChatId else { return }
        let state = TaskReportState.of(chat.driver.taskFacts(task))
        guard let previous = observed[taskId] else {
            let last = lastReported(taskId: taskId, parentId: parentId, database: chat.database)
            observed[taskId] = .some(state)
            if last == nil, task.createdAt < startedAt { return }
            if let state, state != last { post(state, for: task, parentId: parentId, chat: chat) }
            return
        }
        guard state != previous else { return }
        observed[taskId] = .some(state)
        if let state { post(state, for: task, parentId: parentId, chat: chat) }
    }

    private func lastReported(taskId: Int64, parentId: Int64, database: AppDatabase) -> TaskReportState? {
        let prefix = "\(Self.marker):\(taskId):"
        let notes = (try? database.leadMessages(taskId: parentId)) ?? []
        return notes.last { $0.kind == .note && $0.title?.hasPrefix(prefix) == true }
            .flatMap { $0.title.map { String($0.dropFirst(prefix.count)) } }
            .flatMap(TaskReportState.init(rawValue:))
    }

    private func post(_ state: TaskReportState, for task: Chat, parentId: Int64, chat: LeadChat) {
        guard let taskId = task.id, let parent = try? chat.database.task(id: parentId) else { return }
        let text = Self.note(task, state: state)
        _ = try? chat.database.insert(LeadMessage(
            projectId: parent.projectId, taskId: parentId, kind: .note, text: text, title: "\(Self.marker):\(taskId):\(state.rawValue)", createdAt: .now
        ))
        chat.wakeMainLead(parent, with: Self.leadPrompt(task, state: state))
    }

    static func link(_ taskId: Int64) -> String { "saturn://chat/\(taskId)" }

    static func note(_ task: Chat, state: TaskReportState) -> String {
        "Task “\(task.title)” \(state.phrase) — \(link(task.id ?? 0))"
    }

    static func createdNote(_ task: Chat) -> String {
        "Created task “\(task.title)” — \(link(task.id ?? 0))"
    }

    static func leadPrompt(_ task: Chat, state: TaskReportState) -> String {
        """
        Saturn task update (not written by the user): task \(task.id ?? 0) “\(task.title)” \(state.phrase). Link: \(link(task.id ?? 0))
        Its sub-lead handles the work. Check it with `\(HandoffTool.listTasks.qualifiedName)` or `\(HandoffTool.readChat.qualifiedName)`, pass instructions with `\(HandoffTool.messageTask.qualifiedName)`, and tell the user briefly when it matters to them.
        """
    }
}

extension LeadChat {
    func wakeMainLead(_ chat: Chat, with prompt: String) {
        if chat.isArchived {
            guard let session = leadSession(for: chat) else { return }
            session.send(prompt)
            return
        }
        guard let project = try? database.project(id: chat.projectId) else { return }
        Task { [weak self] in
            guard let self else { return }
            try? await driver.ensureServer()
            guard let session = try? leadSession(for: chat, in: project) else { return }
            session.send(prompt)
        }
    }
}
