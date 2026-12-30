import Foundation
import GRDB
import Observation
import Testing
@testable import SaturnCore

@Suite("SidebarSnapshot and scoped DaemonConnection revisions")
struct SidebarSnapshotTests {
    @Test func snapshotMatchesLegacyQueriesAcrossProjectsAndDependencies() throws {
        let db = try AppDatabase.inMemory()
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let p1 = try db.openProject(at: URL(fileURLWithPath: "/tmp/p1"), now: now)
        let p2 = try db.openProject(at: URL(fileURLWithPath: "/tmp/p2"), now: now)
        let p1ID = try #require(p1.id)
        let p2ID = try #require(p2.id)

        // Open task 1 with active run, approval hold, owner, active worker, archived worker, hidden merger, and open proposal.
        let openTask = try db.insert(Chat(
            projectId: p1ID, title: "Build auth", body: "Add OAuth", source: .chat,
            status: .running, kind: .task, createdAt: now, updatedAt: now
        ))
        let openTaskID = try #require(openTask.id)
        let openMsg = try db.insert(ChatMessage(
            projectId: p1ID, taskId: openTaskID, kind: .proposal, text: "Plan", status: .open,
            createdAt: now.addingTimeInterval(60)
        ))
        _ = openMsg

        let hold = RunHold(reason: .approval, stepId: DeliveryPipeline.planID, message: "Ready")
        let crew = PipelineCrew()
        let runState = RunEngineState(cursor: RunCursor(stepId: DeliveryPipeline.planID, iteration: 1), hold: hold, crew: crew)
        let openRun = try db.insert(
            Run(projectId: p1ID, taskId: openTaskID, currentStep: DeliveryPipeline.planID, status: .waitingOnYou, startedAt: now.addingTimeInterval(10), title: "Auth run"),
            state: runState
        )
        let openRunID = try #require(openRun.id)

        let owner = try db.insert(Agent(
            projectId: p1ID, role: AgentKind.pilot.rawValue, name: "pilot-1", status: .idle,
            taskId: openTaskID, createdAt: now, updatedAt: now
        ))
        let activeWorker = try db.insert(Agent(
            projectId: p1ID, runId: openRunID, role: AgentKind.builder.rawValue, name: "builder-1", status: .working,
            taskId: openTaskID, createdAt: now.addingTimeInterval(5), updatedAt: now
        ))
        // Archived worker must be excluded from workersByChat
        _ = try db.insert(Agent(
            projectId: p1ID, runId: openRunID, role: AgentKind.builder.rawValue, name: "builder-old", status: .idle,
            archivedAt: now, taskId: openTaskID, createdAt: now.addingTimeInterval(6), updatedAt: now
        ))
        // Hidden merger agent must be excluded
        _ = try db.insert(Agent(
            projectId: p1ID, runId: openRunID, role: AgentKind.merger.rawValue, name: "merger-1", status: .working,
            taskId: openTaskID, createdAt: now.addingTimeInterval(7), updatedAt: now
        ))
        // Worker linked only by runId (taskId == nil) must still be included
        let runOnlyWorker = try db.insert(Agent(
            projectId: p1ID, runId: openRunID, role: AgentKind.checker.rawValue, name: "checker-1", status: .working,
            taskId: nil, createdAt: now.addingTimeInterval(8), updatedAt: now
        ))

        // Task 2 depends on openTask (unmerged) and mergedTask (merged).
        let mergedTask = try db.insert(Chat(
            projectId: p1ID, title: "Merged dep", body: "", source: .chat, status: .done,
            closedAt: now, closeReason: .done, kind: .task, createdAt: now, updatedAt: now
        ))
        let mergedTaskID = try #require(mergedTask.id)
        _ = try db.insert(ChatMessage(projectId: p1ID, taskId: mergedTaskID, kind: .user, text: "done", createdAt: now))
        _ = try db.insert(
            Run(projectId: p1ID, taskId: mergedTaskID, status: .succeeded, startedAt: now, endedAt: now, mergedAt: now),
            state: RunEngineState()
        )

        let waitingTask = try db.insert(Chat(
            projectId: p1ID, title: "Waiting task", body: "", source: .chat, status: .incoming,
            kind: .task, dependsOnTaskIds: [openTaskID, mergedTaskID], createdAt: now, updatedAt: now
        ))
        let waitingTaskID = try #require(waitingTask.id)
        _ = try db.insert(ChatMessage(projectId: p1ID, taskId: waitingTaskID, kind: .user, text: "wait", createdAt: now))

        // Project 2 closed chat
        let closedP2 = try db.insert(Chat(
            projectId: p2ID, title: "Dropped", body: "", source: .chat, status: .dismissed,
            closedAt: now, closeReason: .dropped, kind: .task, createdAt: now, updatedAt: now
        ))
        let closedP2ID = try #require(closedP2.id)
        _ = try db.insert(ChatMessage(projectId: p2ID, taskId: closedP2ID, kind: .agent, text: "bye", createdAt: now.addingTimeInterval(30)))
        _ = (openTask, mergedTask, waitingTask, closedP2)

        let snapshot = try db.sidebarSnapshot(projectIds: [p1ID, p2ID])
        let d1 = try #require(snapshot.byProject[p1ID])
        let d2 = try #require(snapshot.byProject[p2ID])

        // Parity checks against legacy queries
        #expect(d1.chats.map(\.id) == (try db.chats(projectId: p1ID)).map(\.id))
        #expect(d2.chats.map(\.id) == (try db.chats(projectId: p2ID)).map(\.id))
        #expect(d1.lastActivity == (try db.lastActivity(projectId: p1ID)))
        #expect(d2.lastActivity == (try db.lastActivity(projectId: p2ID)))
        #expect(d1.openProposalChatIDs == (try db.openProposalChatIDs(projectId: p1ID)))
        #expect(d1.ownerAgentsByChat[openTaskID]?.id == owner.id)
        #expect(d1.workersByChat[openTaskID]?.compactMap(\.id) == [activeWorker.id, runOnlyWorker.id].compactMap(\.self))
        #expect(d1.latestRunByChat[openTaskID]?.id == openRunID)
        #expect(d1.latestRunHoldByChat[openTaskID] == hold)
        #expect(d1.latestRunCurrentStepByChat[openTaskID]?.id == DeliveryPipeline.planID)
        #expect(d1.waitingOnByChat[waitingTaskID] == ["Build auth"])
        // Closed chats skip engineState decoding
        #expect(d1.latestRunHoldByChat[mergedTaskID] == nil)
        #expect(d2.latestRunByChat[closedP2ID] == nil)
    }

    @Test func snapshotUsesBoundedQueryCountAtScale() throws {
        let sqlCount = SQLCounter()
        var config = Configuration()
        config.prepareDatabase { db in
            db.trace { _ in sqlCount.inc() }
        }
        let queue = try DatabaseQueue(configuration: config)
        let db = try AppDatabase(queue)
        let now = Date()

        var projectIDs: [Int64] = []
        try db.writer.write { raw in
            var chatID: Int64 = 1
            var runID: Int64 = 1
            var agentID: Int64 = 1
            var msgID: Int64 = 1
            for p in 1...30 {
                let pid = Int64(p)
                projectIDs.append(pid)
                try raw.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt, settings, kind) VALUES (?, ?, ?, 1, ?, ?, '{}', 'project')",
                                arguments: [pid, "P\(p)", "/tmp/p\(p)", now, now])
                for c in 0..<20 {
                    let cid = chatID; chatID += 1
                    let isClosed = c >= 10
                    try raw.execute(sql: """
                        INSERT INTO task (id, projectId, title, body, source, status, labels, closedAt, closeReason, kind, createdAt, updatedAt)
                        VALUES (?, ?, ?, '', 'chat', 'running', '[]', ?, ?, 'task', ?, ?)
                        """, arguments: [cid, pid, "Task \(cid)", isClosed ? now : nil, isClosed ? "done" : nil, now, now])
                    try raw.execute(sql: "INSERT INTO chatMessage (id, projectId, taskId, kind, text, createdAt) VALUES (?, ?, ?, 'agent', 'hi', ?)",
                                    arguments: [msgID, pid, cid, now]); msgID += 1
                    try raw.execute(sql: "INSERT INTO run (id, projectId, taskId, workflow, currentStep, status, costUSD, startedAt, title, workflowSnapshot, engineState) VALUES (?, ?, ?, 'delivery', 'plan', ?, 0, ?, 'R', '', '{}')",
                                    arguments: [runID, pid, cid, isClosed ? "succeeded" : "running", now])
                    try raw.execute(sql: "INSERT INTO agent (id, projectId, taskId, name, role, model, status, isPinned, task, createdAt, updatedAt) VALUES (?, ?, ?, ?, 'pilot', 'sonnet', 'idle', 0, '', ?, ?)",
                                    arguments: [agentID, pid, cid, "pilot-\(cid)", now, now]); agentID += 1
                    try raw.execute(sql: "INSERT INTO agent (id, projectId, taskId, runId, name, role, model, status, isPinned, task, archivedAt, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, 'builder', 'sonnet', 'working', 0, 'work', ?, ?, ?)",
                                    arguments: [agentID, pid, cid, runID, "builder-\(agentID)", isClosed ? now : nil, now, now]); agentID += 1
                    runID += 1
                }
            }
        }

        sqlCount.reset()
        let snapshot = try db.sidebarSnapshot(projectIds: projectIDs)
        let batchedSQLCount = sqlCount.value
        #expect(snapshot.byProject.count == 30)
        // 30 projects, 600 chats (300 open, 300 closed) must execute in <= 12 SQL statements total (vs ~3,000+ N+1 queries)
        #expect(batchedSQLCount <= 12)

        // Compare against legacy N+1 query pattern on the exact same database
        sqlCount.reset()
        for pid in projectIDs {
            let chats = try db.chats(projectId: pid)
            _ = try db.lastActivity(projectId: pid)
            _ = try db.openProposalChatIDs(projectId: pid)
            let runs = try db.runs(projectId: pid)
            let runsByChat = Dictionary(grouping: runs, by: \.taskId)
            _ = try db.agents(inProject: pid)
            for chat in chats {
                guard let cid = chat.id else { continue }
                let latest = runsByChat[cid]?.max { ($0.startedAt, $0.id ?? 0) < ($1.startedAt, $1.id ?? 0) }
                if let rid = latest?.id {
                    _ = try? db.engineState(runId: rid)
                }
                if let latest, latest.currentStep != nil {
                    _ = db.pipeline(for: latest)
                }
                _ = try? db.chatOwner(taskId: cid)
                if !chat.isClosed { _ = db.waitingOn(chat) }
            }
        }
        let legacySQLCount = sqlCount.value
        print("BENCH_SQL_COUNT: projects=30 chats=600 legacy_sql=\(legacySQLCount) batched_sql=\(batchedSQLCount)")
        #expect(legacySQLCount > 1000)
    }

    @MainActor
    @Test func daemonConnectionCachesHoldsPerRunsRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "holds-cache-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let replica = try ReplicaDatabase(url: root.appending(path: "replica.sqlite"), stateURL: root.appending(path: "state.json"), daemonID: UUID())
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        let userHoldJSON = String(decoding: try JSONEncoder().encode(RunEngineState(
            hold: RunHold(reason: .approval, stepId: "approve", message: "Approve me")
        )), as: UTF8.self)
        let pilotHoldJSON = String(decoding: try JSONEncoder().encode(RunEngineState(
            hold: RunHold(reason: .stepFailed, stepId: "build", message: "Fixing", handledBy: .pilot)
        )), as: UTF8.self)
        try replica.apply([
            RowChange(seq: 1, table: "project", op: .upsert, rowID: 1, row: ["id": .integer(1), "name": .text("P1"), "path": .text("/p1"), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp]),
            RowChange(seq: 2, table: "task", op: .upsert, rowID: 1, row: ["id": .integer(1), "projectId": .integer(1), "title": .text("T1"), "body": .text(""), "source": .text("chat"), "status": .text("running"), "kind": .text("task"), "createdAt": stamp, "updatedAt": stamp]),
            RowChange(seq: 3, table: "run", op: .upsert, rowID: 10, row: ["id": .integer(10), "projectId": .integer(1), "taskId": .integer(1), "workflow": .text("delivery"), "status": .text("waitingOnYou"), "costUSD": .real(0), "startedAt": stamp, "title": .text("R1"), "workflowSnapshot": .text(""), "engineState": .text(userHoldJSON)]),
            RowChange(seq: 4, table: "run", op: .upsert, rowID: 11, row: ["id": .integer(11), "projectId": .integer(1), "taskId": .integer(1), "workflow": .text("delivery"), "status": .text("waitingOnYou"), "costUSD": .real(0), "startedAt": stamp, "title": .text("R2"), "workflowSnapshot": .text(""), "engineState": .text(pilotHoldJSON)]),
        ], seq: 4)

        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        connection.revisionWindow = .milliseconds(1)

        #expect(connection.holds.count == 1)
        #expect(connection.holds[10]?.reason == .approval)
        #expect(connection.pilotHolds.count == 1)
        #expect(connection.pilotHolds[11]?.isPilotFixing == true)
        #expect(connection.hold(runID: 10)?.message == "Approve me")
        #expect(connection.hold(runID: 11)?.isPilotFixing == true)

        // Updating run 10 to succeeded invalidates runsRevision and clears hold 10
        let rev0 = connection.runsRevision
        try replica.apply([
            RowChange(seq: 5, table: "run", op: .upsert, rowID: 10, row: ["id": .integer(10), "projectId": .integer(1), "taskId": .integer(1), "workflow": .text("delivery"), "status": .text("succeeded"), "costUSD": .real(0), "startedAt": stamp, "title": .text("R1"), "workflowSnapshot": .text(""), "engineState": .text("{}")])
        ], seq: 5)
        let deadline = ContinuousClock.now + .seconds(5)
        while connection.runsRevision == rev0 {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(connection.holds.isEmpty)
        #expect(connection.pilotHolds.count == 1)
    }

    @MainActor
    @Test func daemonConnectionScopedRevisionsIsolateProjectsTasksAndDomains() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scoped-rev-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let replica = try ReplicaDatabase(url: root.appending(path: "replica.sqlite"), stateURL: root.appending(path: "state.json"), daemonID: UUID())
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        try replica.apply([
            RowChange(seq: 1, table: "project", op: .upsert, rowID: 1, row: ["id": .integer(1), "name": .text("P1"), "path": .text("/p1"), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp]),
            RowChange(seq: 2, table: "project", op: .upsert, rowID: 2, row: ["id": .integer(2), "name": .text("P2"), "path": .text("/p2"), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp]),
            RowChange(seq: 3, table: "task", op: .upsert, rowID: 10, row: ["id": .integer(10), "projectId": .integer(1), "title": .text("Commander 1"), "body": .text(""), "source": .text("chat"), "status": .text("running"), "kind": .text("chat"), "createdAt": stamp, "updatedAt": stamp]),
            RowChange(seq: 4, table: "task", op: .upsert, rowID: 11, row: ["id": .integer(11), "projectId": .integer(1), "title": .text("Child 11"), "body": .text(""), "source": .text("chat"), "status": .text("running"), "kind": .text("task"), "parentChatId": .integer(10), "createdAt": stamp, "updatedAt": stamp]),
            RowChange(seq: 5, table: "task", op: .upsert, rowID: 20, row: ["id": .integer(20), "projectId": .integer(2), "title": .text("Task 20"), "body": .text(""), "source": .text("chat"), "status": .text("running"), "kind": .text("task"), "createdAt": stamp, "updatedAt": stamp]),
        ], seq: 5)

        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        connection.revisionWindow = .milliseconds(1)

        // Register counters for P1, P2, T10 (parent), T11 (child), T20 (unrelated)
        let p1Start = connection.projectRevision(for: 1)
        let p2Start = connection.projectRevision(for: 2)
        let t10Start = connection.taskRevision(for: 10)
        let t11Start = connection.taskRevision(for: 11)
        let t20Start = connection.taskRevision(for: 20)
        let projectsStart = connection.projectsRevision
        let machinesStart = connection.machinesRevision
        let runsStart = connection.runsRevision
        let usageStart = connection.usageRevision

        // Track observation on unrelated Task 20 & Project 2
        let p2Fired = Flag()
        let t20Fired = Flag()
        let projectsFired = Flag()
        withObservationTracking { _ = connection.projectRevision(for: 2) } onChange: { p2Fired.set() }
        withObservationTracking { _ = connection.taskRevision(for: 20) } onChange: { t20Fired.set() }
        withObservationTracking { _ = connection.projectsRevision } onChange: { projectsFired.set() }

        // Insert a chatMessage on Child Task 11 in Project 1
        let rev0 = connection.revision
        try replica.apply([
            RowChange(seq: 6, table: "chatMessage", op: .upsert, rowID: 100, row: [
                "id": .integer(100), "projectId": .integer(1), "taskId": .integer(11),
                "kind": .text("agent"), "text": .text("Update"), "createdAt": stamp,
            ])
        ], seq: 6)
        try await waitForRevision(connection, above: rev0)

        // Project 1, Child Task 11, and Parent Commander Chat 10 MUST bump
        #expect(connection.projectRevision(for: 1) != p1Start)
        #expect(connection.taskRevision(for: 11) != t11Start)
        #expect(connection.taskRevision(for: 10) != t10Start)
        // Project 2, Task 20, projectsRevision, machinesRevision, runsRevision, usageRevision MUST NOT bump
        #expect(connection.projectRevision(for: 2) == p2Start)
        #expect(connection.taskRevision(for: 20) == t20Start)
        #expect(connection.projectsRevision == projectsStart)
        #expect(connection.machinesRevision == machinesStart)
        #expect(connection.runsRevision == runsStart)
        #expect(connection.usageRevision == usageStart)
        #expect(!p2Fired.value)
        #expect(!t20Fired.value)
        #expect(!projectsFired.value)

        // Insert usage row -> bumps usageRevision ONLY, not projectsRevision or runsRevision
        let rev1 = connection.revision
        try replica.apply([
            RowChange(seq: 7, table: "usage", op: .upsert, rowID: 1, row: [
                "id": .integer(1), "projectId": .integer(1), "model": .text("sonnet"),
                "inputTokens": .integer(10), "outputTokens": .integer(5), "cacheReadTokens": .integer(0),
                "cacheWriteTokens": .integer(0), "costUSD": .real(0.12), "recordedAt": stamp,
            ])
        ], seq: 7)
        try await waitForRevision(connection, above: rev1)
        #expect(connection.usageRevision != usageStart)
        #expect(connection.projectsRevision == projectsStart)
        #expect(connection.runsRevision == runsStart)

        // Delete a task -> broad invalidation notifies Task 20 and Project 2
        let rev2 = connection.revision
        try replica.apply([RowChange(seq: 8, table: "task", op: .delete, rowID: 11, row: nil)], seq: 8)
        try await waitForRevision(connection, above: rev2)
        #expect(connection.projectRevision(for: 2) != p2Start)
        #expect(connection.taskRevision(for: 20) != t20Start)
        #expect(p2Fired.value)
        #expect(t20Fired.value)
    }

    @MainActor
    private func waitForRevision(_ connection: DaemonConnection, above start: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while connection.revision <= start {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool { lock.withLock { _value } }
    func set() { lock.withLock { _value = true } }
}

private final class SQLCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func inc() { lock.withLock { _value += 1 } }
    func reset() { lock.withLock { _value = 0 } }
}
