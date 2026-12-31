import Foundation
import GRDB

public enum TaskReportState: String, Sendable, Hashable, CaseIterable {
    case readyToMerge = "ready-to-merge"
    case needsYou = "needs-you"
    case gateDecision = "gate-decision"
    case finished
    case failed

    public static func of(_ facts: ChatStage.Facts) -> TaskReportState? {
        switch ChatStage.of(facts) {
        case .finished, .done: .finished
        case .stuck: facts.latestRun?.status == .failed ? .failed : .needsYou
        case .needsYou: .needsYou
        case .readyToMerge: .readyToMerge
        case .building, .inReview, .queuedToMerge, .idle, .waiting, .dropped: nil
        }
    }

    var phrase: String {
        switch self {
        case .readyToMerge: "is ready to merge"
        case .needsYou: "needs you"
        case .gateDecision: "needs your decision on gate findings"
        case .finished: "finished"
        case .failed: "failed"
        }
    }

    public var wakesCommander: Bool { self == .failed || self == .finished }

    public var wakesCommanderForRemoteTask: Bool {
        switch self {
        case .needsYou, .gateDecision, .failed, .finished: true
        case .readyToMerge: false
        }
    }
}

@MainActor
public final class TaskReport {
    public struct Title: Sendable, Hashable {
        public var taskId: Int64
        public var state: TaskReportState
        public var runId: Int64?
        public var stepId: Int64?

        public init(taskId: Int64, state: TaskReportState, runId: Int64? = nil, stepId: Int64? = nil) {
            self.taskId = taskId
            self.state = state
            self.runId = runId
            self.stepId = stepId
        }

        public var approval: (runId: Int64, stepId: Int64)? {
            guard state == .readyToMerge, let runId, let stepId else { return nil }
            return (runId, stepId)
        }

        public var gate: (runId: Int64, stepId: Int64)? {
            guard state == .gateDecision, let runId, let stepId else { return nil }
            return (runId, stepId)
        }

        var heldStep: (runId: Int64, stepId: Int64)? { approval ?? gate }

        public var text: String {
            let ids = heldStep.map { ":\($0.runId):\($0.stepId)" } ?? ""
            return "\(TaskReport.marker):\(taskId):\(state.rawValue)\(ids)"
        }

        public static func parse(_ title: String) -> Title? {
            let parts = title.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3 || parts.count == 5, parts[0] == TaskReport.marker,
                  let taskId = Int64(parts[1]), let state = TaskReportState(rawValue: parts[2]) else { return nil }
            guard parts.count == 5 else { return Title(taskId: taskId, state: state) }
            guard let runId = Int64(parts[3]), let stepId = Int64(parts[4]) else { return nil }
            return Title(taskId: taskId, state: state, runId: runId, stepId: stepId)
        }

        func repeats(_ last: Title?) -> Bool {
            guard let last, last.state == state else { return false }
            return last.heldStep == nil || (last.runId == runId && last.stepId == stepId)
        }
    }

    nonisolated static let marker = "task-report"
    private weak var chat: ChatSession?
    private let startedAt: Date
    private var observed: [Int64: Title?] = [:]
    private var observation: AnyDatabaseCancellable?
    private var pending: Task<Void, Never>?
    var debounce: Duration = .milliseconds(300)

    init(chat: ChatSession, now: Date = .now) {
        self.chat = chat
        self.startedAt = now
    }

    func start() {
        guard let database = chat?.database, !database.isReplica, observation == nil else { return }
        observation = DatabaseRegionObservation(tracking: Table("task"), Table("run"), Table("chatRequest"), Table("permissionRequest"), Table("chatMessage")).start(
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

    private struct ParentTaskKey: Hashable {
        var parentId: Int64
        var taskId: Int64
    }

    public func check(now: Date = .now) {
        guard let chat else { return }
        finishMergedMajorTasks(chat: chat, now: now)
        guard let tasks = try? chat.database.childTasks() else { return }
        let recent = tasks.filter { $0.closedAt.map { now.timeIntervalSince($0) < 86_400 } ?? true }
        let factsByTask = chat.driver.taskFactsBatch(for: recent)
        let unseenParents = Set(recent.compactMap { task -> Int64? in
            guard let taskId = task.id, observed[taskId] == nil else { return nil }
            return task.parentChatId
        })
        let lastReportedByKey = lastReportedBatch(parentIds: Array(unseenParents), database: chat.database)
        for task in recent {
            guard let taskId = task.id else { continue }
            check(task, facts: factsByTask[taskId] ?? ChatStage.Facts(), lastReportedByKey: lastReportedByKey, chat: chat)
        }
        let knownTasks = Dictionary(recent.compactMap { task in task.id.map { ($0, task) } }, uniquingKeysWith: { _, new in new })
        refreshSpecDrafts(chat: chat, knownTasks: knownTasks, knownFacts: factsByTask)
    }

    private func finishMergedMajorTasks(chat: ChatSession, now: Date) {
        let database = chat.database
        let readyIds: [Int64] = (try? database.writer.read { db in
            try Int64.fetchAll(db, sql: """
                SELECT major.id FROM task AS major
                WHERE major.isMajorTask = 1 AND major.closedAt IS NULL AND major.finishedAt IS NULL
                  AND EXISTS (
                    SELECT 1 FROM task AS member
                    WHERE member.majorTaskId = major.id
                      AND (member.closeReason IS NULL OR member.closeReason NOT IN ('dropped', 'archived'))
                  )
                  AND NOT EXISTS (
                    SELECT 1 FROM task AS member
                    WHERE member.majorTaskId = major.id
                      AND (member.closeReason IS NULL OR member.closeReason NOT IN ('dropped', 'archived'))
                      AND NOT EXISTS (SELECT 1 FROM run WHERE run.taskId = member.id AND run.mergedAt IS NOT NULL)
                  )
                ORDER BY major.id
                """)
        }) ?? []
        for majorId in readyIds {
            _ = try? database.setFinished(taskId: majorId, at: now)
        }
    }

    private func refreshSpecDrafts(chat: ChatSession, knownTasks: [Int64: Chat], knownFacts: [Int64: ChatStage.Facts]) {
        let database = chat.database
        let drafts = (try? database.majorTaskSpecDrafts()) ?? []
        guard !drafts.isEmpty else { return }
        let decoded: [(messageId: Int64, original: SpecDraftInfo, entries: [SpecDraftTask])] = drafts.compactMap { message in
            guard let messageId = message.id, let info = message.specDraft, let entries = info.tasks else { return nil }
            return (messageId, info, entries)
        }
        guard !decoded.isEmpty else { return }
        let allIds = Set(decoded.flatMap { $0.entries.compactMap(\.taskId) })
        let missingIds = allIds.filter { knownTasks[$0] == nil }.sorted()
        var tasksById = knownTasks
        var factsById = knownFacts
        if !missingIds.isEmpty {
            let fetched: [Chat] = (try? database.writer.read { db in
                var result: [Chat] = []
                for start in stride(from: 0, to: missingIds.count, by: 400) {
                    let chunk = Array(missingIds[start..<min(start + 400, missingIds.count)])
                    result += try Chat.fetchAll(db, ids: chunk)
                }
                return result
            }) ?? []
            for task in fetched {
                if let id = task.id { tasksById[id] = task }
            }
            for (id, facts) in chat.driver.taskFactsBatch(for: fetched) {
                factsById[id] = facts
            }
        }
        for (messageId, original, entries) in decoded {
            var info = original
            info.tasks = entries.map { entry in
                var entry = entry
                guard let taskId = entry.taskId, let task = tasksById[taskId] else { return entry }
                entry.status = task.status
                entry.stage = ChatStage.of(factsById[taskId] ?? ChatStage.Facts()).rawValue
                return entry
            }
            guard info != original else { continue }
            try? database.updateSpecDraftText(messageId: messageId, info: info)
        }
    }

    private func check(_ task: Chat, facts: ChatStage.Facts, lastReportedByKey: [ParentTaskKey: Title], chat: ChatSession) {
        guard let taskId = task.id, let parentId = task.parentChatId else { return }
        var facts = facts
        if task.isMajorTask { facts.commanderIsWorking = false }
        let report = Self.report(taskId: taskId, facts: facts)
        guard let previous = observed[taskId] else {
            let last = lastReportedByKey[ParentTaskKey(parentId: parentId, taskId: taskId)]
            observed[taskId] = .some(report)
            if last == nil, task.createdAt < startedAt { return }
            if let report, !report.repeats(last) { post(report, for: task, parentId: parentId, chat: chat) }
            return
        }
        guard report != previous else { return }
        observed[taskId] = .some(report)
        if let report, !report.repeats(previous) { post(report, for: task, parentId: parentId, chat: chat) }
    }

    nonisolated static func report(taskId: Int64, facts: ChatStage.Facts) -> Title? {
        guard let state = TaskReportState.of(facts) else { return nil }
        if state == .needsYou, let gate = gateHold(facts) {
            return Title(taskId: taskId, state: .gateDecision, runId: gate.runId, stepId: gate.stepId)
        }
        guard state == .readyToMerge, let runId = facts.latestRun?.id, let stepId = facts.hold?.runStepId else {
            return Title(taskId: taskId, state: state)
        }
        return Title(taskId: taskId, state: state, runId: runId, stepId: stepId)
    }

    nonisolated private static func gateHold(_ facts: ChatStage.Facts) -> (runId: Int64, stepId: Int64)? {
        guard let hold = facts.hold, hold.reason == .gates, !hold.isPilotFixing,
              let runId = facts.latestRun?.id, let stepId = hold.runStepId else { return nil }
        return (runId, stepId)
    }

    private func lastReportedBatch(parentIds: [Int64], database: AppDatabase) -> [ParentTaskKey: Title] {
        guard !parentIds.isEmpty else { return [:] }
        let sorted = parentIds.sorted()
        return (try? database.writer.read { db in
            var latest: [ParentTaskKey: Title] = [:]
            for start in stride(from: 0, to: sorted.count, by: 400) {
                let chunk = Array(sorted[start..<min(start + 400, sorted.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT taskId, title FROM chatMessage
                        WHERE taskId IN (\(placeholders))
                          AND clearedAt IS NULL
                          AND kind = ?
                          AND title LIKE ?
                        ORDER BY createdAt DESC, id DESC
                        """,
                    arguments: StatementArguments(chunk) + [ChatMessageKind.note.rawValue, "\(TaskReport.marker):%"]
                )
                for row in rows {
                    let parentId: Int64 = row["taskId"]
                    guard let rawTitle: String = row["title"], let parsed = Title.parse(rawTitle) else { continue }
                    let key = ParentTaskKey(parentId: parentId, taskId: parsed.taskId)
                    if latest[key] == nil {
                        latest[key] = parsed
                    }
                }
            }
            return latest
        }) ?? [:]
    }

    private func post(_ report: Title, for task: Chat, parentId: Int64, chat: ChatSession) {
        guard let parent = try? chat.database.task(id: parentId) else { return }
        _ = try? chat.database.insert(ChatMessage(
            projectId: parent.projectId, taskId: parentId, kind: .note, text: Self.note(task, state: report.state), title: report.text, createdAt: .now
        ))
        if let major = task.majorTaskId.flatMap({ try? chat.database.task(id: $0) }), major.isMajorTask {
            _ = try? chat.database.insert(ChatMessage(
                projectId: major.projectId, taskId: major.id ?? 0, kind: .note, text: Self.note(task, state: report.state), title: report.text, createdAt: .now
            ))
            chat.wakeCommander(major, with: MajorTaskSeed.update(task, state: report.state))
        } else if task.isMajorTask || report.state.wakesCommander {
            chat.wakeCommander(parent, with: Self.chatOwnerPrompt(task, state: report.state))
        }
    }

    static func wokeCommander(_ note: ChatMessage, database: AppDatabase) -> Bool? {
        guard let title = note.title else { return nil }
        guard let local = Title.parse(title) else { return reportWokeCommander(noteTitle: title) }
        guard let task = try? database.task(id: local.taskId) else { return local.state.wakesCommander }
        if task.isMajorTask { return true }
        if task.majorTaskId != nil { return false }
        return local.state.wakesCommander
    }

    nonisolated static func reportState(fromNoteTitle title: String?) -> TaskReportState? {
        guard let title else { return nil }
        if let local = Title.parse(title) { return local.state }
        return remoteState(fromNoteTitle: title)
    }

    nonisolated static func reportWokeCommander(noteTitle title: String?) -> Bool? {
        guard let title else { return nil }
        if let local = Title.parse(title) { return local.state.wakesCommander }
        if let merge = MergeReportTitle.parse(title) { return merge.state.wakesCommander }
        return remoteState(fromNoteTitle: title)?.wakesCommanderForRemoteTask
    }

    nonisolated private static func remoteState(fromNoteTitle title: String) -> TaskReportState? {
        let parts = title.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == marker, parts[1] == "remote" else { return nil }
        return TaskReportState(rawValue: parts[4])
    }

    nonisolated static func link(_ taskId: Int64) -> String { "saturn://chat/\(taskId)" }

    static func note(_ task: Chat, state: TaskReportState) -> String {
        "Task “\(task.title)” \(state.phrase) — \(link(task.id ?? 0))"
    }

    static func createdNote(_ task: Chat) -> String {
        "Created task “\(task.title)” — \(link(task.id ?? 0))"
    }

    static func chatOwnerPrompt(_ task: Chat, state: TaskReportState) -> String {
        if task.isMajorTask { return majorTaskPrompt(task, state: state) }
        let update = "Saturn task update (not written by the user): task \(task.id ?? 0) “\(task.title)” \(state.phrase). Link: \(link(task.id ?? 0))"
        guard state != .finished else { return update + "\n" + finishedFollowUp(readChat: "`\(HandoffTool.readChat.qualifiedName)`") }
        if state == .failed {
            return update + "\n" + failedFollowUp(readChat: "`\(HandoffTool.readChat.qualifiedName)`", messageTask: "`\(HandoffTool.messageTask.qualifiedName)`") + " " + taskCardsReachTheUser
        }
        return """
        \(update)
        Its Pilot handles the work. Check it with `\(HandoffTool.listTasks.qualifiedName)` or `\(HandoffTool.readChat.qualifiedName)`, pass instructions with `\(HandoffTool.messageTask.qualifiedName)`, and tell the user briefly when it matters to them. \(taskCardsReachTheUser)
        """
    }

    static func majorTaskPrompt(_ major: Chat, state: TaskReportState) -> String {
        let update = "Saturn task update (not written by the user): major task \(major.id ?? 0) “\(major.title)” \(state.phrase)"
        guard state != .finished else {
            return update + ": every one of its tasks has merged. Link: \(link(major.id ?? 0))\n" + finishedFollowUp(readChat: "`\(HandoffTool.readChat.qualifiedName)`")
        }
        return """
        \(update). Link: \(link(major.id ?? 0))
        Its Pilot oversees the roadmap's tasks and needs help. Read its chat with `\(HandoffTool.readChat.qualifiedName)`, check its tasks with `\(HandoffTool.listTasks.qualifiedName)`, answer it with `\(HandoffTool.messageTask.qualifiedName)`, and try different fixes before you go to the user. Tell them only what they need to know or decide, with what was tried. \(taskCardsReachTheUser)
        """
    }

    static func finishedFollowUp(readChat: String) -> String {
        "Follow up now: read the task's chat with \(readChat), check the project's merge queue with `\(HandoffTool.mergeQueue.qualifiedName)`, and decide whether anything must happen next: start a new task (draft its spec with `\(HandoffTool.draftSpec.qualifiedName)`), deal with a merge problem yourself, or, for a decision only the user can make, ask with `\(HandoffTool.askHuman.qualifiedName)`. Always end with a short message to the user saying the task finished and what happens next, or that nothing does. \(taskCardsReachTheUser)"
    }

    nonisolated static func failedFollowUp(readChat: String, messageTask: String) -> String {
        "Get it going again before you tell the user: read the task's chat with \(readChat), find the cause, and tell its Pilot what to do differently with \(messageTask). If it fails again, try a different fix. Involve the user only when it can't be fixed without them, or when \(RecoveryNote.quietLimit) different fixes have failed; then say what you tried and exactly what you need."
    }

    static let taskCardsReachTheUser = "Task cards (questions, permission requests, holds, gate decisions and approvals) already show in this chat, and the user answers them there directly: don't re-ask them with `\(HandoffTool.askHuman.qualifiedName)` or relay them with `\(HandoffTool.messageTask.qualifiedName)`."
}

extension ChatSession {
    func wakeCommander(_ chat: Chat, with prompt: String) {
        if chat.isArchived {
            guard let session = ownerSession(for: chat) else { return }
            session.send(prompt)
            return
        }
        guard let project = try? database.project(id: chat.projectId) else { return }
        Task { [weak self] in
            guard let self else { return }
            try? await driver.ensureServer()
            guard let session = try? ownerSession(for: chat, in: project) else { return }
            session.send(prompt)
        }
    }
}
