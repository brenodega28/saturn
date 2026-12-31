import Foundation
import GRDB
import Observation
import Synchronization

public enum ChatNotificationEvent: String, CaseIterable, Sendable {
    case permissionCard
    case runProposal
    case chatReply
    case runFinished

    public var title: String {
        switch self {
        case .permissionCard: "Permission request"
        case .runProposal: "Run proposal"
        case .chatReply: "Chat reply"
        case .runFinished: "Run finished"
        }
    }
}

public struct ChatNotification: Sendable, Hashable {
    public static let excerptLength = 140

    public var event: ChatNotificationEvent
    public var projectId: Int64
    public var taskId: Int64
    public var title: String
    public var body: String
    public var dedupeKey: String
    public var messageId: Int64?

    public init(event: ChatNotificationEvent, projectId: Int64, taskId: Int64, title: String, body: String, dedupeKey: String, messageId: Int64? = nil) {
        self.messageId = messageId
        self.event = event
        self.projectId = projectId
        self.taskId = taskId
        self.title = title
        self.body = body
        self.dedupeKey = dedupeKey
    }

    public init?(message: ChatMessage) {
        guard let id = message.id else { return nil }
        let key = "chat-message-\(id)"
        switch message.kind {
        case .permission:
            let agent = message.title.flatMap { $0.isEmpty ? nil : $0 } ?? "An agent"
            self.init(
                event: .permissionCard, projectId: message.projectId, taskId: message.taskId,
                title: "\(agent) needs your OK", body: Self.excerpt(message.text), dedupeKey: key, messageId: id
            )
        case .proposal:
            guard message.status == .open else { return nil }
            self.init(
                event: .runProposal, projectId: message.projectId, taskId: message.taskId,
                title: "Run proposed: \(message.title ?? "Untitled")", body: Self.excerpt(message.text), dedupeKey: key, messageId: id
            )
        case .agent:
            self.init(
                event: .chatReply, projectId: message.projectId, taskId: message.taskId,
                title: "New reply", body: Self.excerpt(message.text), dedupeKey: key
            )
        case .repoRating:
            guard let card = message.repoRating else { return nil }
            self.init(
                event: .chatReply, projectId: message.projectId, taskId: message.taskId,
                title: "Repo rated \(card.score) · \(card.band)", body: Self.excerpt(card.summary), dedupeKey: key, messageId: id
            )
        case .user, .note, .specFeedback, .specDraft, .setupProposal:
            return nil
        }
    }

    public init?(run: Run) {
        guard let id = run.id, let outcome = Self.outcome(of: run.status) else { return nil }
        self.init(
            event: .runFinished, projectId: run.projectId, taskId: run.taskId,
            title: run.title.isEmpty ? run.workflow : run.title, body: "Run \(outcome)", dedupeKey: "run-\(id)"
        )
    }

    public static func outcome(of status: RunStatus) -> String? {
        switch status {
        case .succeeded: "succeeded"
        case .failed: "failed"
        case .cancelled: "cancelled"
        case .pending, .running, .waitingOnYou, .paused, .interrupted, .queuedToMerge: nil
        }
    }

    public static func excerpt(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > excerptLength else { return trimmed }
        return String(trimmed.prefix(excerptLength)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    public static func projectLabel(_ name: String, machine: String?) -> String {
        machine.map { "\(name) · \($0)" } ?? name
    }

    public static func subtitle(projectLabel: String?, detail: String) -> String {
        [projectLabel, detail].compactMap(\.self).joined(separator: " · ")
    }

    public func subtitle(projectLabel: String?) -> String {
        Self.subtitle(projectLabel: projectLabel, detail: event.title)
    }
}

public enum NotificationTarget: Equatable, Sendable {
    case chat(projectId: Int64, taskId: Int64)
    case chatRequest(id: Int64)

    static let kindKey = "target"
    static let projectKey = "projectId"
    static let taskKey = "taskId"
    static let itemKey = "requestId"
    public static let daemonKey = "daemonId"

    public var userInfo: [String: Any] {
        switch self {
        case .chat(let projectId, let taskId):
            [Self.kindKey: "chat", Self.projectKey: projectId, Self.taskKey: taskId]
        case .chatRequest(let id):
            [Self.kindKey: "chatRequest", Self.itemKey: id]
        }
    }

    public func userInfo(on daemon: DaemonID) -> [String: Any] {
        var info = userInfo
        info[Self.daemonKey] = daemon.uuidString
        return info
    }

    public static func daemon(in userInfo: [AnyHashable: Any]) -> DaemonID? {
        (userInfo[daemonKey] as? String).flatMap(UUID.init(uuidString:))
    }

    public init?(userInfo: [AnyHashable: Any]) {
        switch userInfo[Self.kindKey] as? String {
        case "chat":
            guard let projectId = Self.int64(userInfo[Self.projectKey]), let taskId = Self.int64(userInfo[Self.taskKey]) else { return nil }
            self = .chat(projectId: projectId, taskId: taskId)
        case "chatRequest":
            guard let id = Self.int64(userInfo[Self.itemKey]) else { return nil }
            self = .chatRequest(id: id)
        default:
            return nil
        }
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let value as Int64: value
        case let value as Int: Int64(value)
        case let value as NSNumber: value.int64Value
        default: nil
        }
    }
}

public enum NotificationSuppression {
    public static func shouldSuppress(
        appActive: Bool, visibleChat: (projectId: Int64, taskId: Int64)?, target: (projectId: Int64, taskId: Int64?)
    ) -> Bool {
        guard appActive, let visibleChat, let taskId = target.taskId else { return false }
        return visibleChat.projectId == target.projectId && visibleChat.taskId == taskId
    }
}

public struct NotificationGate: Sendable {
    public enum Step: Equatable, Sendable {
        case pause
        case resume(announcing: Bool)
    }

    private enum State { case waiting, live, away }
    private var state = State.waiting

    public init() {}

    public mutating func update(connected: Bool) -> Step? {
        switch (state, connected) {
        case (.waiting, false): return .pause
        case (.waiting, true): state = .live; return .resume(announcing: false)
        case (.live, false): state = .away; return .pause
        case (.away, true): state = .live; return .resume(announcing: true)
        case (.live, true), (.away, false): return nil
        }
    }
}

public struct ChatNotificationBaseline: Sendable, Equatable {
    public var lastMessageId: Int64
    public var lastRunId: Int64
    public var unfinishedRunIds: Set<Int64>
    public var lastReplies: [Int64: Int64]

    public init(lastMessageId: Int64 = 0, lastRunId: Int64 = 0, unfinishedRunIds: Set<Int64> = [], lastReplies: [Int64: Int64] = [:]) {
        self.lastMessageId = lastMessageId
        self.lastRunId = lastRunId
        self.unfinishedRunIds = unfinishedRunIds
        self.lastReplies = lastReplies
    }

    public func isNew(_ message: ChatMessage) -> Bool {
        (message.id ?? 0) > lastMessageId
    }

    public func isNew(_ run: Run) -> Bool {
        guard let id = run.id else { return false }
        return id > lastRunId || unfinishedRunIds.contains(id)
    }

    static func fetch(_ db: Database) throws -> ChatNotificationBaseline {
        let finished = AppDatabase.finishedRunStatuses.map(\.rawValue)
        return ChatNotificationBaseline(
            lastMessageId: try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM chatMessage") ?? 0,
            lastRunId: try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM run") ?? 0,
            unfinishedRunIds: try Int64.fetchSet(db, Run.select(Column("id")).filter(!finished.contains(Column("status")) || Column("endedAt") == nil)),
            lastReplies: try AppDatabase.fetchLatestReplies(db, after: 0)
        )
    }
}

struct ChatNotificationWatermark: Sendable, Equatable {
    var lastMessageId: Int64
    var lastRunId: Int64
    var unfinishedRunIds: Set<Int64>

    init(baseline: ChatNotificationBaseline = ChatNotificationBaseline()) {
        self.lastMessageId = baseline.lastMessageId
        self.lastRunId = baseline.lastRunId
        self.unfinishedRunIds = baseline.unfinishedRunIds
    }
}

struct ChatNotificationSources: Sendable {
    var messages: [ChatMessage]
    var runs: [Run]
    var replies: [Int64: Int64]
}

struct ChatNotificationDelta: Sendable {
    var sources: ChatNotificationSources
    var nextLastMessageId: Int64
    var nextLastRunId: Int64
    var newUnfinishedRunIds: Set<Int64>
    var finishedRunIds: Set<Int64>
}

extension AppDatabase {
    static let notifiedMessageKinds: [ChatMessageKind] = [.permission, .proposal]
    static let finishedRunStatuses: [RunStatus] = [.succeeded, .failed, .cancelled]
    static let turnWindow = 200

    static func fetchOwnerTurnSources(_ db: Database, taskId: Int64) throws -> (messages: [ChatMessage], runs: [Run]) {
        let latest = try ChatMessage
            .filter(ChatMessage.Columns.taskId == taskId)
            .order(ChatMessage.Columns.createdAt.desc, Column("id").desc)
            .limit(turnWindow)
            .fetchAll(db)
        let runs = try Run.filter(Column("taskId") == taskId).fetchAll(db)
        return (latest.reversed(), runs)
    }

    static func fetchLatestReplies(_ db: Database, after messageId: Int64) throws -> [Int64: Int64] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT taskId, MAX(id) AS id FROM chatMessage WHERE kind = ? AND id > ? GROUP BY taskId
            """, arguments: [ChatMessageKind.agent.rawValue, messageId])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["taskId"], $0["id"]) })
    }

    static func fetchChatNotificationSources(_ db: Database, after baseline: ChatNotificationBaseline) throws -> ChatNotificationSources {
        let messages = try ChatMessage
            .filter(Column("id") > baseline.lastMessageId)
            .filter(notifiedMessageKinds.map(\.rawValue).contains(Column("kind")))
            .order(Column("id"))
            .fetchAll(db)
        let runs = try Run
            .filter(Column("id") > baseline.lastRunId || baseline.unfinishedRunIds.contains(Column("id")))
            .filter(finishedRunStatuses.map(\.rawValue).contains(Column("status")))
            .order(Column("id"))
            .fetchAll(db)
        return ChatNotificationSources(messages: messages, runs: runs, replies: try fetchLatestReplies(db, after: baseline.lastMessageId))
    }

    static func fetchChatNotificationDelta(_ db: Database, after watermark: ChatNotificationWatermark) throws -> ChatNotificationDelta {
        let maxMessageId = try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM chatMessage") ?? 0
        let messages: [ChatMessage]
        let replies: [Int64: Int64]
        if maxMessageId > watermark.lastMessageId {
            messages = try ChatMessage
                .filter(Column("id") > watermark.lastMessageId)
                .filter(notifiedMessageKinds.map(\.rawValue).contains(Column("kind")))
                .order(Column("id"))
                .fetchAll(db)
            replies = try fetchLatestReplies(db, after: watermark.lastMessageId)
        } else {
            messages = []
            replies = [:]
        }

        let maxRunId = try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM run") ?? 0
        var finishedRuns: [Run] = []
        var newUnfinishedRunIds: Set<Int64> = []
        var finishedRunIds: Set<Int64> = []

        if !watermark.unfinishedRunIds.isEmpty {
            let sorted = watermark.unfinishedRunIds.sorted()
            for start in stride(from: 0, to: sorted.count, by: 400) {
                let chunk = Array(sorted[start..<min(start + 400, sorted.count)])
                let done = try Run
                    .filter(chunk.contains(Column("id")))
                    .filter(finishedRunStatuses.map(\.rawValue).contains(Column("status")))
                    .filter(Column("endedAt") != nil)
                    .order(Column("id"))
                    .fetchAll(db)
                for run in done {
                    finishedRuns.append(run)
                    if let id = run.id { finishedRunIds.insert(id) }
                }
            }
        }

        if maxRunId > watermark.lastRunId {
            let newRuns = try Run
                .filter(Column("id") > watermark.lastRunId)
                .order(Column("id"))
                .fetchAll(db)
            let finishedSet = Set(finishedRunStatuses)
            for run in newRuns {
                guard let id = run.id else { continue }
                if finishedSet.contains(run.status), run.endedAt != nil {
                    finishedRuns.append(run)
                    finishedRunIds.insert(id)
                } else {
                    newUnfinishedRunIds.insert(id)
                }
            }
        }

        if finishedRuns.count > 1 {
            finishedRuns.sort { ($0.id ?? 0) < ($1.id ?? 0) }
        }

        return ChatNotificationDelta(
            sources: ChatNotificationSources(messages: messages, runs: finishedRuns, replies: replies),
            nextLastMessageId: max(watermark.lastMessageId, maxMessageId),
            nextLastRunId: max(watermark.lastRunId, maxRunId),
            newUnfinishedRunIds: newUnfinishedRunIds,
            finishedRunIds: finishedRunIds
        )
    }
}

@MainActor
@Observable
public final class ChatNotificationFeed {
    public private(set) var lastError: String?

    @ObservationIgnored public var onNew: (@MainActor ([ChatNotification]) -> Void)?
    @ObservationIgnored public private(set) var baseline = ChatNotificationBaseline()
    @ObservationIgnored public private(set) var isPaused = false
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private let turnEndWait: Duration
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var watermark = ChatNotificationWatermark()
    @ObservationIgnored private var observationWatermark: WatermarkBox?
    @ObservationIgnored private var seenMessages: Set<Int64> = []
    @ObservationIgnored private var seenRuns: Set<Int64> = []
    @ObservationIgnored private var lastReplies: [Int64: Int64] = [:]
    @ObservationIgnored private var observedReplies: [Int64: Int64] = [:]
    @ObservationIgnored private var pendingTurnEnds: [Int64: PendingTurnEnd] = [:]
    @ObservationIgnored private var cancellable: AnyDatabaseCancellable?

    private final class WatermarkBox: Sendable {
        private let state: Mutex<ChatNotificationWatermark>

        init(_ initial: ChatNotificationWatermark) {
            self.state = Mutex(initial)
        }

        func get() -> ChatNotificationWatermark {
            state.withLock { $0 }
        }

        func set(_ next: ChatNotificationWatermark) {
            state.withLock { $0 = next }
        }
    }

    private struct PendingTurnEnd {
        var liveRun: (Run) -> Run
        var expiry: Task<Void, Never>
    }

    public init(database: AppDatabase, turnEndWait: Duration = .seconds(30)) {
        self.database = database
        self.turnEndWait = turnEndWait
    }

    public var pendingTurnEndTaskIds: Set<Int64> { Set(pendingTurnEnds.keys) }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        isPaused = false
        do {
            adopt(try database.writer.read(ChatNotificationBaseline.fetch))
        } catch {
            lastError = error.localizedDescription
        }
        observe()
    }

    public func stop() {
        isStarted = false
        cancellable?.cancel()
        cancellable = nil
        observationWatermark = nil
        dropPendingTurnEnds()
    }

    public func pause() {
        guard isStarted else { return }
        isPaused = true
        cancellable?.cancel()
        cancellable = nil
        observationWatermark = nil
        dropPendingTurnEnds()
    }

    public func rebaseline(announcing: Bool = true) {
        guard isStarted else { return }
        cancellable?.cancel()
        cancellable = nil
        observationWatermark = nil
        dropPendingTurnEnds()
        var missed: [Dated] = []
        do {
            let (away, fresh) = try database.writer.read { db in
                (try fetchMissed(db), try ChatNotificationBaseline.fetch(db))
            }
            missed = notifications(missed: away)
            adopt(fresh)
        } catch {
            lastError = error.localizedDescription
        }
        isPaused = false
        observe()
        let latest = Self.latestPerTask(missed)
        if announcing, !latest.isEmpty {
            onNew?(latest)
        }
    }

    public func follow(_ step: NotificationGate.Step) {
        switch step {
        case .pause: pause()
        case .resume(let announcing): rebaseline(announcing: announcing)
        }
    }

    public static func isWaitingOnUser(_ status: RunStatus) -> Bool {
        status == .waitingOnYou || ChatNotification.outcome(of: status) != nil
    }

    public static func finalReply(in messages: [ChatMessage], runs: [Run]) -> ChatMessage? {
        guard runs.allSatisfy({ isWaitingOnUser($0.status) }) else { return nil }
        let conversation = messages.filter { $0.kind == .agent || $0.kind == .user }
        guard let reply = conversation.last, reply.kind == .agent,
              let replyIndex = messages.lastIndex(where: { $0.id == reply.id }) else { return nil }
        let turnStart = messages[..<replyIndex].lastIndex { $0.kind == .agent || $0.kind == .user }.map { $0 + 1 } ?? messages.startIndex
        let turn = messages[turnStart..<replyIndex]
        let turnRaisedCard = turn.contains { $0.kind == .proposal || $0.kind == .permission }
        return turnRaisedCard || RecoveryNote.isHandledQuietly(turn: turn) ? nil : reply
    }

    public func chatTurnEnded(taskId: Int64, liveRun: @escaping (Run) -> Run = { $0 }) {
        guard !isPaused else { return }
        if !considerTurnEnd(taskId: taskId, liveRun: liveRun) {
            deferTurnEnd(taskId: taskId, liveRun: liveRun)
        }
    }

    func workingWhilePilotFixes(_ run: Run) -> Run {
        guard run.status == .waitingOnYou, let id = run.id, (try? database.engineState(runId: id))?.hold?.isPilotFixing == true else { return run }
        var working = run
        working.status = .running
        return working
    }

    @discardableResult
    public func receiveChatTurnEnd(messages: [ChatMessage], runs: [Run]) -> Bool {
        guard let latest = messages.last(where: { $0.kind == .agent }), let latestID = latest.id,
              latestID > lastReplies[latest.taskId, default: 0] else { return false }
        lastReplies[latest.taskId] = latestID
        if let observed = observedReplies[latest.taskId], observed <= latestID {
            observedReplies.removeValue(forKey: latest.taskId)
        }
        if let reply = Self.finalReply(in: messages, runs: runs), let notification = ChatNotification(message: reply) {
            onNew?([notification])
        }
        return true
    }

    public func receive(messages: [ChatMessage], runs: [Run]) {
        var fresh: [ChatNotification] = []
        for message in messages where message.kind != .agent && baseline.isNew(message) {
            guard let id = message.id, !seenMessages.contains(id), let notification = ChatNotification(message: message) else { continue }
            seenMessages.insert(id)
            fresh.append(notification)
        }
        for run in runs where run.endedAt != nil && baseline.isNew(run) {
            guard let id = run.id, !seenRuns.contains(id), let notification = ChatNotification(run: run) else { continue }
            seenRuns.insert(id)
            fresh.append(notification)
        }
        if !fresh.isEmpty {
            onNew?(fresh)
        }
    }

    private func receive(_ delta: ChatNotificationDelta, box: WatermarkBox) {
        guard observationWatermark === box else { return }
        receive(messages: delta.sources.messages, runs: delta.sources.runs)
        for (taskId, replyId) in delta.sources.replies where replyId > lastReplies[taskId, default: 0] {
            observedReplies[taskId] = max(observedReplies[taskId] ?? 0, replyId)
            guard let pending = pendingTurnEnds.removeValue(forKey: taskId) else { continue }
            pending.expiry.cancel()
            considerTurnEnd(taskId: taskId, liveRun: pending.liveRun)
        }
        watermark.lastMessageId = max(watermark.lastMessageId, delta.nextLastMessageId)
        watermark.lastRunId = max(watermark.lastRunId, delta.nextLastRunId)
        watermark.unfinishedRunIds.formUnion(delta.newUnfinishedRunIds.subtracting(seenRuns))
        watermark.unfinishedRunIds.subtract(delta.finishedRunIds)
        box.set(watermark)
    }

    private func observe() {
        let box = WatermarkBox(watermark)
        observationWatermark = box
        let observation = ValueObservation.tracking { db in
            try AppDatabase.fetchChatNotificationDelta(db, after: box.get())
        }
        cancellable = observation.start(
            in: database.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.lastError = error.localizedDescription },
            onChange: { [weak self] delta in self?.receive(delta, box: box) }
        )
    }

    private func adopt(_ fresh: ChatNotificationBaseline) {
        baseline = fresh
        watermark = ChatNotificationWatermark(baseline: fresh)
        lastReplies = fresh.lastReplies
        observedReplies = [:]
        seenMessages = []
        seenRuns = []
    }

    @discardableResult
    private func considerTurnEnd(taskId: Int64, liveRun: (Run) -> Run) -> Bool {
        do {
            let sources = try database.writer.read { db in try AppDatabase.fetchOwnerTurnSources(db, taskId: taskId) }
            return receiveChatTurnEnd(messages: sources.messages, runs: sources.runs.map(liveRun).map(workingWhilePilotFixes))
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func deferTurnEnd(taskId: Int64, liveRun: @escaping (Run) -> Run) {
        pendingTurnEnds[taskId]?.expiry.cancel()
        let wait = turnEndWait
        let expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, let pending = pendingTurnEnds.removeValue(forKey: taskId) else { return }
            considerTurnEnd(taskId: taskId, liveRun: pending.liveRun)
        }
        pendingTurnEnds[taskId] = PendingTurnEnd(liveRun: liveRun, expiry: expiry)
    }

    private func dropPendingTurnEnds() {
        pendingTurnEnds.values.forEach { $0.expiry.cancel() }
        pendingTurnEnds = [:]
    }

    private struct Missed {
        var sources: ChatNotificationSources
        var turns: [(messages: [ChatMessage], runs: [Run])]
    }

    private struct Dated {
        var date: Date
        var notification: ChatNotification
    }

    private func fetchMissed(_ db: Database) throws -> Missed {
        let sources = try AppDatabase.fetchChatNotificationSources(
            db,
            after: ChatNotificationBaseline(
                lastMessageId: watermark.lastMessageId,
                lastRunId: watermark.lastRunId,
                unfinishedRunIds: watermark.unfinishedRunIds,
                lastReplies: lastReplies
            )
        )
        var replies = observedReplies
        for (taskId, replyId) in sources.replies {
            replies[taskId] = max(replies[taskId] ?? 0, replyId)
        }
        let turns = try replies
            .filter { $0.value > lastReplies[$0.key, default: 0] }
            .keys.sorted()
            .map { try AppDatabase.fetchOwnerTurnSources(db, taskId: $0) }
        return Missed(sources: sources, turns: turns)
    }

    private func notifications(missed: Missed) -> [Dated] {
        var dated: [Dated] = []
        for message in missed.sources.messages where !seenMessages.contains(message.id ?? 0) {
            if let notification = ChatNotification(message: message) { dated.append(Dated(date: message.createdAt, notification: notification)) }
        }
        for run in missed.sources.runs where !seenRuns.contains(run.id ?? 0) {
            if let endedAt = run.endedAt, let notification = ChatNotification(run: run) { dated.append(Dated(date: endedAt, notification: notification)) }
        }
        for turn in missed.turns {
            let runs = turn.runs.map(workingWhilePilotFixes)
            if let reply = Self.finalReply(in: turn.messages, runs: runs), let notification = ChatNotification(message: reply) {
                dated.append(Dated(date: reply.createdAt, notification: notification))
            }
        }
        return dated
    }

    private static func latestPerTask(_ dated: [Dated]) -> [ChatNotification] {
        let latest = Dictionary(dated.map { ($0.notification.taskId, $0) }) { current, next in next.date >= current.date ? next : current }
        return latest.values.sorted { $0.date < $1.date }.map(\.notification)
    }
}
