import Foundation
import GRDB

public struct ChildTaskCards: Sendable, Hashable {
    public var task: Chat
    public var items: [RequestThread.Item]
    public var raisedAt: Date

    public init(task: Chat, items: [RequestThread.Item], raisedAt: Date? = nil) {
        self.task = task
        self.items = items
        self.raisedAt = raisedAt ?? items.compactMap(\.raisedAt).min() ?? task.createdAt
    }

    public static func of(
        _ task: Chat,
        ownerChatId: Int64,
        messages: [ChatMessage],
        runs: [Run],
        timelines: [Int64: RunTimeline],
        requests: [ChatRequest],
        heldRunIDs: Set<Int64>,
        ownedMajorTaskIds: Set<Int64> = []
    ) -> ChildTaskCards? {
        let owned = task.parentChatId == ownerChatId || task.majorTaskId.map(ownedMajorTaskIds.contains) == true
        guard task.isTask, !task.isClosed, owned else { return nil }
        let mirrored = requests.filter { !ChatSpendWarning.isSpendNotice($0) }
        let thread = RequestThread(task: task, messages: [], runs: runs, timelines: timelines, requests: mirrored, heldRunIDs: heldRunIDs)
        let permissions = messages
            .filter { $0.kind == .permission && ($0.permissionStatus ?? .pending) == .pending }
            .sorted { $0.createdAt < $1.createdAt }
            .map(RequestThread.Item.message)
        let items = permissions + thread.items.filter(\.isLive)
        guard !items.isEmpty else { return nil }
        let dates = items.compactMap { item in
            if case .hold(let run) = item { return holdRaisedAt(run, timeline: run.id.flatMap { timelines[$0] }) }
            return item.raisedAt
        }
        return ChildTaskCards(task: task, items: items, raisedAt: dates.min())
    }

    static func ordered(_ groups: [ChildTaskCards]) -> [ChildTaskCards] {
        groups.filter { !$0.items.isEmpty }.sorted { ($0.raisedAt, $0.task.id ?? 0) < ($1.raisedAt, $1.task.id ?? 0) }
    }

    static func holdRaisedAt(_ run: Run, timeline: RunTimeline?) -> Date {
        timeline?.holdItem?.createdAt
            ?? timeline?.entries.last(where: { $0.status == .waitingOnYou })?.startedAt
            ?? timeline?.approvedEntry?.endedAt
            ?? run.startedAt
    }
}

extension RequestThread.Item {
    var raisedAt: Date? {
        switch self {
        case .openQuestion(let request), .notice(let request): request.createdAt
        case .message(let message): message.createdAt
        case .hold(let run): run.startedAt
        case .taskCard(_, let item): item.raisedAt
        default: nil
        }
    }
}

extension AppDatabase {
    private static let holdingRunStatuses: Set<RunStatus> = [.waitingOnYou, .running, .paused, .pending, .interrupted]

    public func childTaskCards(ownerChatId: Int64) -> [ChildTaskCards] {
        (try? writer.read { db -> [ChildTaskCards] in
            let children = try Chat
                .filter(Chat.Columns.parentChatId == ownerChatId && Chat.Columns.kind == RequestKind.task.rawValue)
                .order(Column("id"))
                .fetchAll(db)
            let majorIds = Set(children.filter(\.isMajorTask).compactMap(\.id))
            let childIds = Set(children.compactMap(\.id))
            var members: [Chat] = []
            if !majorIds.isEmpty {
                for chunk in Self.chunkedIDs(majorIds.sorted()) {
                    members += try Chat
                        .filter(chunk.contains(Chat.Columns.majorTaskId))
                        .order(Chat.Columns.majorTaskId, Column("id"))
                        .fetchAll(db)
                }
                members = members.filter { !childIds.contains($0.id ?? -1) }
                    .sorted { ($0.majorTaskId ?? 0, $0.id ?? 0) < ($1.majorTaskId ?? 0, $1.id ?? 0) }
            }
            let openTasks = (children + members).filter { $0.id != nil && !$0.isClosed }
            guard !openTasks.isEmpty else { return [] }
            let openTaskIds = openTasks.compactMap(\.id)

            let decoder = JSONDecoder()
            var runsByTask: [Int64: [Run]] = [:]
            var statesByRun: [Int64: RunEngineState] = [:]
            var allRuns: [Run] = []
            for chunk in Self.chunkedIDs(openTaskIds) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let rows = try Row.fetchAll(db, sql: """
                    SELECT * FROM run WHERE taskId IN (\(placeholders)) ORDER BY startedAt, id
                    """, arguments: StatementArguments(chunk))
                for row in rows {
                    let run = try Run(row: row)
                    allRuns.append(run)
                    runsByTask[run.taskId, default: []].append(run)
                    if let runId = run.id {
                        let text: String? = row["engineState"]
                        statesByRun[runId] = Self.decodeEngineState(text, decoder: decoder)
                    }
                }
            }

            let timelineRuns = allRuns.filter { run in
                run.isActive || run.id.flatMap { statesByRun[$0]?.hold } != nil
            }
            let timelineRunIds = timelineRuns.compactMap(\.id)
            var stepsByRun: [Int64: [RunStep]] = [:]
            var requestsByRun: [Int64: [ChatRequest]] = [:]
            for chunk in Self.chunkedIDs(timelineRunIds) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let steps = try RunStep.fetchAll(db, sql: """
                    SELECT id, runId, stepId, iteration, status, outcome, NULL AS output, NULL AS input, costUSD, startedAt, endedAt
                    FROM runStep WHERE runId IN (\(placeholders)) ORDER BY id
                    """, arguments: StatementArguments(chunk))
                for step in steps { stepsByRun[step.runId, default: []].append(step) }

                let runRequests = try ChatRequest
                    .filter(chunk.contains(ChatRequest.Columns.runId))
                    .order(ChatRequest.Columns.createdAt, Column("id"))
                    .fetchAll(db)
                for request in runRequests {
                    if let runId = request.runId { requestsByRun[runId, default: []].append(request) }
                }
            }

            var requestsByTask: [Int64: [ChatRequest]] = [:]
            var permissionsByTask: [Int64: [ChatMessage]] = [:]
            for chunk in Self.chunkedIDs(openTaskIds) {
                let requests = try ChatRequest
                    .filter(chunk.contains(ChatRequest.Columns.taskId))
                    .order(ChatRequest.Columns.createdAt, Column("id"))
                    .fetchAll(db)
                for request in requests {
                    if let taskId = request.taskId { requestsByTask[taskId, default: []].append(request) }
                }

                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                let permissions = try ChatMessage.fetchAll(db, sql: """
                    SELECT * FROM chatMessage
                    WHERE permissionStatus = 'pending' AND kind = 'permission' AND clearedAt IS NULL AND taskId IN (\(placeholders))
                    UNION ALL
                    SELECT * FROM chatMessage
                    WHERE permissionStatus IS NULL AND kind = 'permission' AND clearedAt IS NULL AND taskId IN (\(placeholders))
                    """, arguments: StatementArguments(chunk + chunk))
                for message in permissions {
                    permissionsByTask[message.taskId, default: []].append(message)
                }
            }

            let allTimelines = Self.buildTimelines(
                for: timelineRuns, states: statesByRun, stepsByRun: stepsByRun, requestsByRun: requestsByRun, decodeOutputs: false
            )
            let allHeldRunIDs = Set(allRuns.compactMap { run -> Int64? in
                guard Self.holdingRunStatuses.contains(run.status),
                      let id = run.id,
                      let hold = statesByRun[id]?.hold,
                      !hold.isPilotFixing else { return nil }
                return id
            })

            return openTasks.compactMap { task in
                guard let id = task.id else { return nil }
                let taskRuns = runsByTask[id] ?? []
                let taskRunIds = Set(taskRuns.compactMap(\.id))
                var taskTimelines: [Int64: RunTimeline] = [:]
                for runId in taskRunIds {
                    if let timeline = allTimelines[runId] { taskTimelines[runId] = timeline }
                }
                let taskHeld = taskRunIds.intersection(allHeldRunIDs)
                return ChildTaskCards.of(
                    task, ownerChatId: ownerChatId, messages: permissionsByTask[id] ?? [], runs: taskRuns,
                    timelines: taskTimelines, requests: requestsByTask[id] ?? [], heldRunIDs: taskHeld,
                    ownedMajorTaskIds: majorIds
                )
            }
        }) ?? []
    }

    public func runTimelines(_ runs: [Run]) -> [Int64: RunTimeline] {
        let runIds = runs.compactMap(\.id)
        guard !runIds.isEmpty else { return [:] }
        return (try? writer.read { db in
            let states = try Self.fetchEngineStates(db, runIds: runIds)
            var stepsByRun: [Int64: [RunStep]] = [:]
            var requestsByRun: [Int64: [ChatRequest]] = [:]
            for chunk in Self.chunkedIDs(runIds) {
                for step in try RunStep.filter(chunk.contains(RunStep.Columns.runId)).order(Column("id")).fetchAll(db) {
                    stepsByRun[step.runId, default: []].append(step)
                }
                for request in try ChatRequest.filter(chunk.contains(ChatRequest.Columns.runId)).order(ChatRequest.Columns.createdAt, Column("id")).fetchAll(db) {
                    if let runId = request.runId { requestsByRun[runId, default: []].append(request) }
                }
            }
            return Self.buildTimelines(for: runs, states: states, stepsByRun: stepsByRun, requestsByRun: requestsByRun)
        }) ?? [:]
    }

    public func heldRunIDs(_ runs: [Run]) -> Set<Int64> {
        let candidateIds = runs.filter { Self.holdingRunStatuses.contains($0.status) }.compactMap(\.id)
        guard !candidateIds.isEmpty else { return [] }
        return (try? writer.read { db in
            let states = try Self.fetchEngineStates(db, runIds: candidateIds)
            return Set(candidateIds.filter { id in
                guard let hold = states[id]?.hold else { return false }
                return !hold.isPilotFixing
            })
        }) ?? []
    }
}
