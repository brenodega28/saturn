import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct QueryPerformanceTests {
    static let benchmarkNow = ISO8601DateFormatter().date(from: "2026-10-23T12:00:00Z")!

    static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    static let workflowSnapshot = """
        name: Feature
        steps:
          - {id: build, type: agent, agent: builder, next: checks}
          - {id: checks, type: check, next: gates}
          - {id: gates, type: gates, next: approve}
          - {id: approve, type: approval, routes: {approved: end, changes_requested: build}}
        """

    struct HugeFixture {
        let dir: URL
        let database: AppDatabase
        let project1Id: Int64
        let project2Id: Int64
        let mainChat6ChildrenId: Int64
        let mainChat30ChildrenId: Int64
        let sampleTaskId: Int64
        let samplePermissionRequestId: Int64
        let sampleChatRequestId: Int64
        let samplePinId: Int64
        let maxMessageId: Int64
        let dependencyTargetTaskId: Int64

        func cleanUp() {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    static func buildHugeWALDatabase() throws -> HugeFixture {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "saturn-perf-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dbURL = dir.appending(path: "saturn.sqlite")
        let database = try AppDatabase.open(at: dbURL)
        let now = benchmarkNow

        let checkOutput1 = String(decoding: try JSONEncoder().encode(StepOutput(checks: [
            CheckReport(round: 1, results: [CheckResult(name: "unit", kind: .test, command: "swift test", status: .passed)]),
        ])), as: UTF8.self)
        let checkOutput2 = String(decoding: try JSONEncoder().encode(StepOutput(checks: [
            CheckReport(round: 2, results: [
                CheckResult(name: "unit", kind: .test, command: "swift test", status: .failed),
                CheckResult(name: "lint", kind: .lint, command: "lint", status: .passed),
            ]),
        ])), as: UTF8.self)
        let gateOutput = String(decoding: try JSONEncoder().encode(StepOutput(gates: GateReport(findings: [
            GateFinding(kind: .duplication, severity: .warning, title: "dup", detail: "d"),
        ]))), as: UTF8.self)

        var mainChatIds: [Int64] = []
        var taskIds: [Int64] = []
        var taskProjectIds: [Int64] = []
        var runIds: [Int64] = []
        var runProjectIds: [Int64] = []
        var runTaskIds: [Int64] = []
        var agentIds: [Int64] = []
        var samplePermissionRequestId: Int64 = 1
        var sampleChatRequestId: Int64 = 1
        var samplePinId: Int64 = 1
        var maxMessageId: Int64 = 0
        var dependencyTargetTaskId: Int64 = 0

        try database.writer.write { db in
            // 1. 30 projects
            let insertProject = try db.makeStatement(sql: """
                INSERT INTO project (name, path, isOpen, createdAt, lastOpenedAt, settings, kind)
                VALUES (?, ?, 1, ?, ?, '{}', 'project')
                """)
            var projectIds: [Int64] = []
            for p in 1...30 {
                try insertProject.execute(arguments: ["project-\(p)", "/tmp/perf/project-\(p)", now, now])
                projectIds.append(db.lastInsertedRowID)
            }

            // 2. 1,500 tasks (30 main chats + 6 open children on p1 + 30 open children on p2 + 1,434 others)
            let insertTask = try db.makeStatement(sql: """
                INSERT INTO task (projectId, title, body, source, status, labels, closedAt, closeReason, kind, parentChatId, dependsOnTaskIds, createdAt, updatedAt)
                VALUES (?, ?, '', 'chat', ?, '[]', ?, ?, ?, ?, ?, ?, ?)
                """)
            for (idx, pid) in projectIds.enumerated() {
                let ts = now.addingTimeInterval(-Double(360 - idx) * 86400)
                try insertTask.execute(arguments: [pid, "Commander", "incoming", nil, nil, "chat", nil, nil, ts, ts])
                let tid = db.lastInsertedRowID
                mainChatIds.append(tid)
                taskIds.append(tid)
                taskProjectIds.append(pid)
            }

            // 6 open child tasks for project 1
            var p1Children: [Int64] = []
            for c in 1...6 {
                let ts = now.addingTimeInterval(-Double(c) * 3600)
                try insertTask.execute(arguments: [projectIds[0], "P1 Child \(c)", "waitingOnYou", nil, nil, "task", mainChatIds[0], nil, ts, ts])
                let tid = db.lastInsertedRowID
                p1Children.append(tid)
                taskIds.append(tid)
                taskProjectIds.append(projectIds[0])
            }

            // 30 open child tasks for project 2
            var p2Children: [Int64] = []
            for c in 1...30 {
                let ts = now.addingTimeInterval(-Double(c) * 3600)
                try insertTask.execute(arguments: [projectIds[1], "P2 Child \(c)", "waitingOnYou", nil, nil, "task", mainChatIds[1], nil, ts, ts])
                let tid = db.lastInsertedRowID
                p2Children.append(tid)
                taskIds.append(tid)
                taskProjectIds.append(projectIds[1])
            }

            dependencyTargetTaskId = p1Children[0]

            // Remaining 1,434 tasks across all 30 projects
            for i in 0..<1434 {
                let pIdx = i % 30
                let pid = projectIds[pIdx]
                let parentId = mainChatIds[pIdx]
                let ageDays = Double((i * 365) / 1434)
                let ts = now.addingTimeInterval(-ageDays * 86400)
                let closed: Date? = i >= 120 ? ts.addingTimeInterval(3600) : nil
                let closeReason: String? = closed != nil ? "done" : nil
                // 20 waiting tasks with dependsOnTaskIds
                let deps: String? = (i < 20) ? "[\(dependencyTargetTaskId)]" : nil
                try insertTask.execute(arguments: [pid, "Task \(i)", closed == nil ? "running" : "done", closed, closeReason, "task", parentId, deps, ts, ts])
                taskIds.append(db.lastInsertedRowID)
                taskProjectIds.append(pid)
            }

            // 3. 1,440 runs (12 for p1Children, 60 for p2Children, 1,368 spread across 365 days)
            let insertRun = try db.makeStatement(sql: """
                INSERT INTO run (projectId, taskId, workflow, currentStep, status, costUSD, startedAt, endedAt, title, workflowSnapshot, engineState, linesChanged, filesChanged)
                VALUES (?, ?, 'feature', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)

            let emptyState = "{}"
            let heldStateTemplate: (Int64) -> String = { reqId in
                #"{"cursor":{"stepId":"approve","iteration":1},"hold":{"reason":"approval","stepId":"approve","requestId":\#(reqId),"message":"Approve?"}}"#
            }

            // Insert 2,000 chatRequests first or alongside runs so hold requestIds exist!
            // Actually let's insert runs first, then update engineState for held runs after inserting chatRequests.
            for (idx, tid) in p1Children.enumerated() {
                let ts1 = now.addingTimeInterval(-Double(idx + 2) * 86400)
                try insertRun.execute(arguments: [projectIds[0], tid, nil, "succeeded", 2.5, ts1, ts1.addingTimeInterval(3600), "P1 Run Done \(idx)", workflowSnapshot, emptyState, 120, 3])
                runIds.append(db.lastInsertedRowID); runProjectIds.append(projectIds[0]); runTaskIds.append(tid)

                let ts2 = now.addingTimeInterval(-Double(idx + 1) * 3600)
                try insertRun.execute(arguments: [projectIds[0], tid, "approve", "waitingOnYou", 1.5, ts2, nil, "P1 Run Held \(idx)", workflowSnapshot, emptyState, 80, 2])
                runIds.append(db.lastInsertedRowID); runProjectIds.append(projectIds[0]); runTaskIds.append(tid)
            }
            for (idx, tid) in p2Children.enumerated() {
                let ts1 = now.addingTimeInterval(-Double(idx + 2) * 86400)
                try insertRun.execute(arguments: [projectIds[1], tid, nil, "succeeded", 2.0, ts1, ts1.addingTimeInterval(3600), "P2 Run Done \(idx)", workflowSnapshot, emptyState, 100, 2])
                runIds.append(db.lastInsertedRowID); runProjectIds.append(projectIds[1]); runTaskIds.append(tid)

                let ts2 = now.addingTimeInterval(-Double(idx + 1) * 3600)
                try insertRun.execute(arguments: [projectIds[1], tid, "approve", "waitingOnYou", 1.2, ts2, nil, "P2 Run Held \(idx)", workflowSnapshot, emptyState, 60, 2])
                runIds.append(db.lastInsertedRowID); runProjectIds.append(projectIds[1]); runTaskIds.append(tid)
            }
            // Remaining 1,368 runs (avoiding the 20 waiting tasks at taskIds[66..<86])
            for i in 0..<1368 {
                let tIdx = 86 + (i % (taskIds.count - 86))
                let tid = taskIds[tIdx]
                let pid = taskProjectIds[tIdx]
                let ageDays = Double((i * 365) / 1368)
                let started = now.addingTimeInterval(-ageDays * 86400 - 7200)
                let ended = now.addingTimeInterval(-ageDays * 86400)
                let status = (i % 10 == 0) ? "failed" : "succeeded"
                try insertRun.execute(arguments: [pid, tid, nil, status, Double(1 + (i % 8)) * 0.75, started, ended, "Run \(i)", workflowSnapshot, emptyState, 50 + (i % 300), 1 + (i % 10)])
                runIds.append(db.lastInsertedRowID); runProjectIds.append(pid); runTaskIds.append(tid)
            }

            // 4. 5,760 runSteps (4 per run)
            let insertStep = try db.makeStatement(sql: """
                INSERT INTO runStep (runId, stepId, iteration, status, outcome, output, costUSD, startedAt, endedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            for (idx, rid) in runIds.enumerated() {
                let ageDays = Double((idx * 365) / runIds.count)
                let ts = now.addingTimeInterval(-ageDays * 86400)
                let rework = (idx % 5 == 0)
                try insertStep.execute(arguments: [rid, "build", 1, "succeeded", "done", nil, 0.5, ts.addingTimeInterval(-3600), ts.addingTimeInterval(-2400)])
                try insertStep.execute(arguments: [rid, "checks", 1, "succeeded", "passed", rework ? checkOutput2 : checkOutput1, 0.2, ts.addingTimeInterval(-2400), ts.addingTimeInterval(-1800)])
                try insertStep.execute(arguments: [rid, "gates", 1, "succeeded", "passed", gateOutput, 0.1, ts.addingTimeInterval(-1800), ts.addingTimeInterval(-1200)])
                try insertStep.execute(arguments: [rid, "approve", 1, "succeeded", rework ? "changes_requested" : "approved", nil, 0.0, ts.addingTimeInterval(-1200), ts])
            }

            // 5. 2,000 chatRequests
            let insertReq = try db.makeStatement(sql: """
                INSERT INTO chatRequest (projectId, taskId, runId, kind, title, body, status, createdAt, resolvedAt)
                VALUES (?, ?, ?, ?, ?, '', ?, ?, ?)
                """)
            let updateRunState = try db.makeStatement(sql: "UPDATE run SET engineState = ? WHERE id = ?")
            var reqCount = 0
            // Open holds & questions for p1Children and p2Children
            for i in 0..<(p1Children.count + p2Children.count) {
                let heldRunIdx = i * 2 + 1
                let rid = runIds[heldRunIdx]
                let pid = runProjectIds[heldRunIdx]
                let tid = runTaskIds[heldRunIdx]
                let ts = now.addingTimeInterval(-Double(i + 1) * 600)
                try insertReq.execute(arguments: [pid, tid, rid, "approval", "Approve run \(rid)", "open", ts, nil])
                let holdReqId = db.lastInsertedRowID
                try updateRunState.execute(arguments: [heldStateTemplate(holdReqId), rid])
                reqCount += 1

                try insertReq.execute(arguments: [pid, tid, rid, "question", "Question \(i)", "open", ts.addingTimeInterval(-60), nil])
                reqCount += 1
            }
            while reqCount < 2000 {
                let rIdx = reqCount % runIds.count
                let ageDays = Double((reqCount * 365) / 2000)
                let created = now.addingTimeInterval(-ageDays * 86400 - 1800)
                let resolved = now.addingTimeInterval(-ageDays * 86400)
                let kind = (reqCount % 3 == 0) ? "approval" : (reqCount % 3 == 1 ? "question" : "notice")
                try insertReq.execute(arguments: [runProjectIds[rIdx], runTaskIds[rIdx], runIds[rIdx], kind, "Req \(reqCount)", "answered", created, resolved])
                if reqCount == 500 { sampleChatRequestId = db.lastInsertedRowID }
                reqCount += 1
            }

            // 6. 3,000 agents
            let insertAgent = try db.makeStatement(sql: """
                INSERT INTO agent (projectId, runId, role, name, status, archivedAt, taskId, spawnedById, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, 'idle', ?, ?, ?, ?, ?)
                """)
            for i in 0..<3000 {
                let pIdx = i % 30
                let pid = projectIds[pIdx]
                let tid: Int64? = i < taskIds.count ? taskIds[i] : nil
                let rid: Int64? = i >= taskIds.count ? runIds[(i - taskIds.count) % runIds.count] : nil
                let role = tid != nil ? (i < 30 ? "commander" : "pilot") : (i % 2 == 0 ? "builder" : "checker")
                let archived: Date? = (i % 5 == 0) ? nil : now.addingTimeInterval(-86400)
                let spawnedBy: Int64? = (i >= 2000) ? agentIds[i % 1500] : nil
                try insertAgent.execute(arguments: [pid, rid, role, "Agent \(i)", archived, tid, spawnedBy, now, now])
                agentIds.append(db.lastInsertedRowID)
            }

            // 7. 3,000 permissionRequests
            let insertPerm = try db.makeStatement(sql: """
                INSERT INTO permissionRequest (projectId, agentId, runId, taskId, capability, request, status, scope, requestId, rules, createdAt, answeredAt)
                VALUES (?, ?, ?, ?, 'run_shell', 'make test', ?, ?, ?, '["make test"]', ?, ?)
                """)
            var permIds: [Int64] = []
            for i in 0..<3000 {
                let tIdx = i % taskIds.count
                let pid = taskProjectIds[tIdx]
                let tid = taskIds[tIdx]
                let aid = agentIds[i % agentIds.count]
                let status = (i < 15) ? "pending" : (i % 2 == 0 ? "allowed" : "denied")
                let scope = (i % 4 == 0) ? "once" : "chat"
                let reqId: Int64? = (i == 1500) ? sampleChatRequestId : (i % 10 == 0 ? Int64(100_000 + i) : nil)
                try insertPerm.execute(arguments: [pid, aid, nil, tid, status, scope, reqId, now, status == "pending" ? nil : now])
                let permId = db.lastInsertedRowID
                permIds.append(permId)
                if i == 1500 { samplePermissionRequestId = permId }
            }

            // 8. 50,000 chatMessages
            let insertMsg = try db.makeStatement(sql: """
                INSERT INTO chatMessage (projectId, taskId, kind, text, title, status, runId, createdAt, permissionRequestId, permissionStatus, capability, clearedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            var msgCount = 0
            // Seed child task messages (both pending permissions, cleared messages, and normal chat history)
            for (idx, tid) in (p1Children + p2Children).enumerated() {
                let pid = idx < p1Children.count ? projectIds[0] : projectIds[1]
                let ts = now.addingTimeInterval(-Double(idx + 1) * 300)
                // 1 pending permission card (uncleared)
                try insertMsg.execute(arguments: [pid, tid, "permission", "npm test", "Builder", nil, nil, ts, permIds[idx % permIds.count], "pending", "run_shell", nil])
                msgCount += 1
                // 1 pending permission card that WAS cleared (must be excluded by childTaskCards!)
                try insertMsg.execute(arguments: [pid, tid, "permission", "old cmd", "Builder", nil, nil, ts.addingTimeInterval(-7200), nil, "pending", "run_shell", ts.addingTimeInterval(-3600)])
                msgCount += 1
                // 150 normal messages per child task (50 cleared + 100 active) to simulate long task chats
                for m in 0..<150 {
                    let mTs = ts.addingTimeInterval(-Double(200 - m) * 10)
                    let cleared: Date? = m < 50 ? ts.addingTimeInterval(-3600) : nil
                    let kind = m % 2 == 0 ? "user" : "agent"
                    try insertMsg.execute(arguments: [pid, tid, kind, "Message \(m) in child \(tid)", nil, nil, nil, mTs, nil, nil, nil, cleared])
                    msgCount += 1
                }
            }
            // Remaining up to 50,000 messages across all 1,500 tasks
            let specDraftMajorJSON = #"{"version":1,"criteria":2,"majorTaskId":\#(p1Children[0])}"#
            let specDraftPlainJSON = #"{"version":1,"criteria":1}"#
            while msgCount < 50_000 {
                let tIdx = msgCount % taskIds.count
                let pid = taskProjectIds[tIdx]
                let tid = taskIds[tIdx]
                let ts = now.addingTimeInterval(-Double(50_000 - msgCount) * 60)
                let cleared: Date? = (msgCount % 10 == 0) ? ts.addingTimeInterval(60) : nil
                if msgCount < 7_000 {
                    // permission cards (mostly resolved, ~10 pending)
                    let permIdx = msgCount % permIds.count
                    let pStatus = (msgCount < 5_520) ? "pending" : (msgCount % 2 == 0 ? "allowed" : "denied")
                    try insertMsg.execute(arguments: [pid, tid, "permission", "cmd \(msgCount)", "Builder", nil, nil, ts, permIds[permIdx], pStatus, "run_shell", cleared])
                } else if msgCount < 7_500 {
                    // proposals (~20 open)
                    let status = (msgCount < 7_020) ? "open" : "started"
                    try insertMsg.execute(arguments: [pid, tid, "proposal", "Proposal \(msgCount)", "Plan", status, nil, ts, nil, nil, nil, cleared])
                } else if msgCount < 8_000 {
                    // specDrafts (~30 with majorTaskId)
                    let text = (msgCount < 7_530) ? specDraftMajorJSON : specDraftPlainJSON
                    try insertMsg.execute(arguments: [pid, tid, "specDraft", text, "Spec", "started", nil, ts, nil, nil, nil, nil])
                } else {
                    let kind = (msgCount % 3 == 0) ? "user" : (msgCount % 3 == 1 ? "agent" : "note")
                    try insertMsg.execute(arguments: [pid, tid, kind, "Body \(msgCount)", nil, nil, nil, ts, nil, nil, nil, cleared])
                }
                msgCount += 1
            }
            maxMessageId = db.lastInsertedRowID

            // 9. 25,000 usage rows spread across 365 days
            let models = ["claude-opus-4-6", "claude-sonnet-4-6", "claude-haiku-4-5", "claude-sonnet-4-5"]
            let insertUsage = try db.makeStatement(sql: """
                INSERT INTO usage (projectId, runId, agentId, model, inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, costUSD, recordedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            for i in 0..<25_000 {
                let ageDays = Double((i * 365) / 25_000)
                let recorded = now.addingTimeInterval(-ageDays * 86400)
                let hasRun = (i % 5 != 0)
                let rIdx = i % runIds.count
                let pid = hasRun ? runProjectIds[rIdx] : projectIds[i % projectIds.count]
                let rid: Int64? = hasRun ? runIds[rIdx] : nil
                let aid: Int64? = (i % 20 == 0) ? nil : agentIds[i % agentIds.count]
                let cost = Double(1 + (i % 25)) * 0.05
                try insertUsage.execute(arguments: [pid, rid, aid, models[i % models.count], 1000 + (i % 5000), 200 + (i % 1000), 500, 100, cost, recorded])
            }

            // 10. 5,000 pins
            let insertPin = try db.makeStatement(sql: """
                INSERT INTO pin (runId, agentId, file, startLine, endLine, title, tags, explanation, status, createdAt, updatedAt)
                VALUES (?, ?, 'Sources/App.swift', 10, 20, 'Check edge case', '[]', 'Explanation', 'open', ?, ?)
                """)
            for i in 0..<5_000 {
                try insertPin.execute(arguments: [runIds[i % runIds.count], agentIds[i % agentIds.count], now, now])
                if i == 2500 { samplePinId = db.lastInsertedRowID }
            }

            // 11. 510 corrections
            let insertCorr = try db.makeStatement(sql: """
                INSERT INTO correction (projectId, runId, pinId, file, text, createdAt, encodedAt, encoding)
                VALUES (?, ?, ?, 'Sources/App.swift', ?, ?, ?, ?)
                """)
            for i in 0..<510 {
                let pid = projectIds[i % projectIds.count]
                let rid = runIds[i % runIds.count]
                let pinId: Int64? = (i == 250) ? samplePinId : Int64(i + 1)
                let ageDays = Double((i * 365) / 510)
                let created = now.addingTimeInterval(-ageDays * 86400)
                let encoded: Date? = (i % 2 == 0) ? created.addingTimeInterval(3600) : nil
                try insertCorr.execute(arguments: [pid, rid, pinId, "Rule \(i)", created, encoded, encoded == nil ? nil : "instruction"])
            }
        }

        return HugeFixture(
            dir: dir,
            database: database,
            project1Id: 1,
            project2Id: 2,
            mainChat6ChildrenId: mainChatIds[0],
            mainChat30ChildrenId: mainChatIds[1],
            sampleTaskId: taskIds[100],
            samplePermissionRequestId: samplePermissionRequestId,
            sampleChatRequestId: sampleChatRequestId,
            samplePinId: samplePinId,
            maxMessageId: maxMessageId,
            dependencyTargetTaskId: dependencyTargetTaskId
        )
    }

    static func medianMs(_ iterations: Int = 7, _ block: () throws -> Void) rethrows -> Double {
        try block() // warmup
        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let start = ContinuousClock.now
            try block()
            let elapsed = ContinuousClock.now - start
            let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
            samples.append(ms)
        }
        samples.sort()
        return samples[samples.count / 2]
    }

    static func explain(_ db: Database, sql: String, arguments: StatementArguments = []) throws -> [String] {
        try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: arguments).map { $0["detail"] as String }
    }

    @Test func explainQueryPlanUsesExpectedIndexes() throws {
        let database = try AppDatabase.inMemory()
        let now = Self.benchmarkNow
        try database.writer.read { db in
            let cases: [(name: String, sql: String, args: StatementArguments, mustContain: String, mustNotContain: String?)] = [
                (
                    "PendingPermissionFeed (all)",
                    "SELECT chatMessage.projectId AS projectId, chatMessage.taskId AS taskId, COUNT(*) AS count FROM chatMessage JOIN task ON task.id = chatMessage.taskId WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ? AND task.closedAt IS NULL GROUP BY chatMessage.projectId, chatMessage.taskId",
                    ["permission", "pending"],
                    "SEARCH chatMessage USING COVERING INDEX chatMessage_pending_permissions",
                    "SCAN chatMessage"
                ),
                (
                    "PendingPermissionFeed (project)",
                    "SELECT chatMessage.projectId AS projectId, chatMessage.taskId AS taskId, COUNT(*) AS count FROM chatMessage JOIN task ON task.id = chatMessage.taskId WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ? AND task.closedAt IS NULL AND chatMessage.projectId = ? GROUP BY chatMessage.projectId, chatMessage.taskId",
                    ["permission", "pending", 1],
                    "SEARCH chatMessage USING COVERING INDEX chatMessage_pending_permissions",
                    "SCAN chatMessage"
                ),
                (
                    "permissionCard(requestId:)",
                    "SELECT * FROM chatMessage WHERE kind = ? AND permissionRequestId = ? LIMIT 1",
                    ["permission", 42],
                    "SEARCH chatMessage USING INDEX chatMessage_on_permissionRequestId",
                    "SCAN chatMessage"
                ),
                (
                    "fetchLatestReplies(after:)",
                    "SELECT taskId, MAX(id) AS id FROM chatMessage WHERE kind = ? AND id > ? GROUP BY taskId",
                    ["agent", 100],
                    "SEARCH chatMessage USING COVERING INDEX chatMessage_on_kind_id",
                    "SCAN chatMessage"
                ),
                (
                    "openProposalChatIDs",
                    "SELECT DISTINCT taskId FROM chatMessage WHERE projectId = ? AND kind = 'proposal' AND status = 'open'",
                    [1],
                    "SEARCH chatMessage USING COVERING INDEX chatMessage_open_proposals",
                    "SCAN chatMessage"
                ),
                (
                    "majorTaskSpecDrafts",
                    "SELECT * FROM chatMessage WHERE kind = ? AND json_extract(text, '$.majorTaskId') IS NOT NULL ORDER BY id",
                    ["specDraft"],
                    "SEARCH chatMessage USING INDEX chatMessage_on_kind_id",
                    "SCAN chatMessage"
                ),
                (
                    "chatOwner(taskId:)",
                    "SELECT * FROM agent WHERE taskId = ? ORDER BY id LIMIT 1",
                    [10],
                    "SEARCH agent USING INDEX agent_on_taskId",
                    "SCAN agent"
                ),
                (
                    "requestAgents(taskId:)",
                    "SELECT agent.* FROM agent WHERE agent.taskId = ? OR agent.runId IN (SELECT id FROM run WHERE run.taskId = ?) ORDER BY agent.id",
                    [10, 10],
                    "SEARCH agent USING INDEX agent_on_taskId",
                    "SCAN agent"
                ),
                (
                    "spawnedAgents(taskId:)",
                    "SELECT agent.* FROM agent WHERE agent.spawnedById IN (SELECT spawner.id FROM agent AS spawner WHERE spawner.taskId = ? OR spawner.runId IN (SELECT id FROM run WHERE run.taskId = ?)) ORDER BY agent.id",
                    [10, 10],
                    "SEARCH agent USING INDEX agent_on_spawnedById",
                    "SCAN agent"
                ),
                (
                    "permissionRequests(taskId:scope:)",
                    "SELECT * FROM permissionRequest WHERE taskId = ? AND scope = ? ORDER BY id",
                    [10, "chat"],
                    "SEARCH permissionRequest USING INDEX permissionRequest_on_taskId_scope",
                    "SCAN permissionRequest"
                ),
                (
                    "permissionRequest(requestId:)",
                    "SELECT * FROM permissionRequest WHERE requestId = ? LIMIT 1",
                    [42],
                    "SEARCH permissionRequest USING INDEX permissionRequest_on_requestId",
                    "SCAN permissionRequest"
                ),
                (
                    "correction(pinId:)",
                    "SELECT * FROM correction WHERE pinId = ? LIMIT 1",
                    [7],
                    "SEARCH correction USING INDEX correction_on_pinId",
                    "SCAN correction"
                ),
                (
                    "usageTotals(since:)",
                    "SELECT COALESCE(SUM(costUSD), 0) FROM usage WHERE recordedAt >= ?",
                    [now],
                    "SEARCH usage USING COVERING INDEX usage_on_recordedAt_costUSD",
                    "SCAN usage"
                ),
                (
                    "usageTotals(allTime)",
                    "SELECT COALESCE(SUM(costUSD), 0) FROM usage",
                    [],
                    "USING COVERING INDEX usage_on_recordedAt_costUSD",
                    nil
                ),
                (
                    "waitingTasks",
                    "SELECT * FROM task WHERE dependsOnTaskIds IS NOT NULL AND dependsOnTaskIds != '[]' AND closedAt IS NULL AND NOT EXISTS (SELECT 1 FROM run WHERE run.taskId = task.id) ORDER BY id",
                    [],
                    "SEARCH task USING INDEX task_waiting",
                    "SCAN task"
                ),
            ]
            for item in cases {
                let plan = try Self.explain(db, sql: item.sql, arguments: item.args).joined(separator: " | ")
                #expect(plan.contains(item.mustContain), "\(item.name): expected '\(item.mustContain)' in plan: \(plan)")
                if let forbidden = item.mustNotContain {
                    #expect(!plan.contains(forbidden), "\(item.name): unexpected '\(forbidden)' in plan: \(plan)")
                }
            }
        }
    }

    @Test func qualityReportHandlesBoundaryDatesUnfinishedRunsAndChunking() throws {
        let database = try AppDatabase.inMemory()
        let cal = Self.utcCalendar
        let now = Self.benchmarkNow // 2026-10-23 (week starts Mon 2026-10-19)
        let p1 = try #require(try database.openProject(at: URL(fileURLWithPath: "/tmp/qr-1")).id)
        let p2 = try #require(try database.openProject(at: URL(fileURLWithPath: "/tmp/qr-2")).id)

        // Empty projectIds returns zeroed weeks
        let empty = try database.qualityReport(projectIds: [], weeks: 3, now: now, calendar: cal)
        #expect(empty.weeks.count == 3)
        #expect(empty.total.finishedRuns == 0)

        let checkPass = String(decoding: try JSONEncoder().encode(StepOutput(checks: [
            CheckReport(round: 1, results: [CheckResult(name: "unit", kind: .test, command: "swift test", status: .passed)]),
        ])), as: UTF8.self)
        let checkFail = String(decoding: try JSONEncoder().encode(StepOutput(
            summary: "## types: typecheck failed\nboom",
            checks: [CheckReport(round: 2, results: [CheckResult(name: "lint", kind: .lint, command: "lint", status: .failed)])]
        )), as: UTF8.self)

        let beforeWindow = ISO8601DateFormatter().date(from: "2026-09-01T10:00:00Z")!
        let inCurrentWeek = ISO8601DateFormatter().date(from: "2026-10-21T10:00:00Z")!

        // 1. Run started BEFORE 2-week window, ended INSIDE window, with earlier rework approval step before window!
        let t1 = try #require(try database.insert(Chat(projectId: p1, title: "Straddle", body: "", source: .chat, status: .done, createdAt: beforeWindow, updatedAt: inCurrentWeek)).id)
        let r1 = try #require(try database.insert(Run(
            projectId: p1, taskId: t1, workflow: "feature", status: .succeeded, costUSD: 4.5,
            startedAt: beforeWindow, endedAt: inCurrentWeek, title: "Straddle", workflowSnapshot: Self.workflowSnapshot, linesChanged: 150
        ), state: RunEngineState()).id)
        _ = try database.insert(RunStep(runId: r1, stepId: "approve", iteration: 1, status: .succeeded, outcome: StepOutcome.changesRequested, startedAt: beforeWindow, endedAt: beforeWindow))
        _ = try database.insert(RunStep(runId: r1, stepId: "approve", iteration: 2, status: .succeeded, outcome: StepOutcome.approved, startedAt: inCurrentWeek, endedAt: inCurrentWeek))

        // 2. Unfinished run (endedAt == nil) started BEFORE window with a failed check step INSIDE window
        let t2 = try #require(try database.insert(Chat(projectId: p1, title: "LongRunning", body: "", source: .chat, status: .running, createdAt: beforeWindow, updatedAt: inCurrentWeek)).id)
        let r2 = try #require(try database.insert(Run(
            projectId: p1, taskId: t2, workflow: "feature", status: .running, costUSD: 1.0,
            startedAt: beforeWindow, endedAt: nil, title: "LongRunning", workflowSnapshot: Self.workflowSnapshot
        ), state: RunEngineState()).id)
        _ = try database.insert(RunStep(runId: r2, stepId: "checks", iteration: 1, status: .failed, outcome: "failed", output: checkFail, startedAt: inCurrentWeek, endedAt: inCurrentWeek))

        // 3. Old finished run (both started and ended before window) — must be excluded
        let rOld = try #require(try database.insert(Run(
            projectId: p1, taskId: t1, workflow: "feature", status: .succeeded, costUSD: 99.0,
            startedAt: beforeWindow, endedAt: beforeWindow, title: "Old", workflowSnapshot: Self.workflowSnapshot, linesChanged: 999
        ), state: RunEngineState()).id)
        _ = try database.insert(RunStep(runId: rOld, stepId: "checks", iteration: 1, status: .succeeded, outcome: "passed", output: checkPass, startedAt: beforeWindow, endedAt: beforeWindow))

        // 4. Other project run inside window — must be excluded
        let tOther = try #require(try database.insert(Chat(projectId: p2, title: "Other", body: "", source: .chat, status: .done, createdAt: inCurrentWeek, updatedAt: inCurrentWeek)).id)
        let rOther = try #require(try database.insert(Run(
            projectId: p2, taskId: tOther, workflow: "feature", status: .succeeded, costUSD: 50.0,
            startedAt: inCurrentWeek, endedAt: inCurrentWeek, title: "Other", workflowSnapshot: Self.workflowSnapshot, linesChanged: 500
        ), state: RunEngineState()).id)
        _ = try database.insert(RunStep(runId: rOther, stepId: "checks", iteration: 1, status: .succeeded, outcome: "passed", output: checkPass, startedAt: inCurrentWeek, endedAt: inCurrentWeek))

        // 5. Approval requests & corrections (in window vs before window vs open/unencoded)
        try database.writer.write { db in
            try db.execute(sql: """
                INSERT INTO chatRequest (projectId, taskId, runId, kind, title, status, createdAt, resolvedAt) VALUES
                (?, ?, ?, 'approval', 'In window', 'answered', ?, ?),
                (?, ?, ?, 'approval', 'Old', 'answered', ?, ?),
                (?, ?, ?, 'approval', 'Still open', 'open', ?, NULL)
                """, arguments: [
                    p1, t1, r1, inCurrentWeek.addingTimeInterval(-1800), inCurrentWeek,
                    p1, t1, rOld, beforeWindow.addingTimeInterval(-600), beforeWindow,
                    p1, t2, r2, inCurrentWeek,
                ])
            try db.execute(sql: """
                INSERT INTO correction (projectId, runId, text, createdAt, encodedAt, encoding) VALUES
                (?, ?, 'Rule in window', ?, ?, 'instruction'),
                (?, ?, 'Rule before window', ?, ?, 'instruction'),
                (?, ?, 'Unencoded rule', ?, NULL, NULL)
                """, arguments: [
                    p1, r1, beforeWindow, inCurrentWeek,
                    p1, rOld, beforeWindow, beforeWindow,
                    p1, r1, inCurrentWeek,
                ])
        }

        let report = try database.qualityReport(projectIds: [p1], weeks: 2, now: now, calendar: cal)
        let current = try #require(report.current)
        #expect(current.finishedRuns == 1)
        #expect(current.approvedChanges == 1)
        #expect(current.reworkedRuns == 1)
        #expect(current.costUSD == 4.5)
        #expect(current.changeSizes == [150])
        #expect(current.approvals == 1 && current.sentBack == 0)
        #expect(current.checkRuns == 1 && current.checkRunsFailingFirst == 1 && current.checkRetries == 1)
        #expect(current.failingChecks["lint"] == 1 && current.failingChecks["typecheck"] == 1)
        #expect(current.approvalMinutes == [30])
        #expect(current.rulesAdded == 1)

        // 6. Chunking safety test (>950 matched runs in one project)
        try database.writer.write { db in
            let insertRun = try db.makeStatement(sql: """
                INSERT INTO run (projectId, taskId, workflow, status, costUSD, startedAt, endedAt, title, workflowSnapshot, engineState)
                VALUES (?, ?, 'feature', 'succeeded', 0.1, ?, ?, 'Bulk', '', '{}')
                """)
            let insertStep = try db.makeStatement(sql: """
                INSERT INTO runStep (runId, stepId, iteration, status, outcome, startedAt, endedAt)
                VALUES (?, 'build', 1, 'succeeded', 'done', ?, ?)
                """)
            for _ in 0..<950 {
                try insertRun.execute(arguments: [p2, tOther, inCurrentWeek, inCurrentWeek])
                try insertStep.execute(arguments: [db.lastInsertedRowID, inCurrentWeek, inCurrentWeek])
            }
        }
        let bulk = try database.qualityReport(projectIds: [p2], weeks: 2, now: now, calendar: cal)
        #expect(bulk.current?.approvedChanges == 951)
    }

    @Test func childTaskCardsBatchesCorrectlyAcrossEdgeCases() throws {
        let database = try AppDatabase.inMemory()
        let now = Self.benchmarkNow
        let projectId = try #require(try database.openProject(at: URL(fileURLWithPath: "/tmp/ctc-test")).id)
        let owner = try database.ensureMainChat(projectId: projectId, now: now)
        let ownerId = try #require(owner.id)

        // Child 1: pending permission, legacy nil-status permission, cleared pending permission (must exclude), resolved permission (must exclude)
        let child1 = try database.insert(Chat(
            projectId: projectId, title: "Child 1", body: "", source: .chat, status: .waitingOnYou,
            kind: .task, parentChatId: ownerId, createdAt: now, updatedAt: now
        ))
        let c1 = try #require(child1.id)
        let pPending = try database.insert(ChatMessage(projectId: projectId, taskId: c1, kind: .permission, text: "npm test", createdAt: now.addingTimeInterval(10), permissionStatus: .pending))
        let pLegacy = try database.insert(ChatMessage(projectId: projectId, taskId: c1, kind: .permission, text: "legacy", createdAt: now.addingTimeInterval(5), permissionStatus: nil))
        _ = try database.insert(ChatMessage(projectId: projectId, taskId: c1, kind: .permission, text: "cleared", createdAt: now.addingTimeInterval(1), permissionStatus: .pending, clearedAt: now.addingTimeInterval(2)))
        _ = try database.insert(ChatMessage(projectId: projectId, taskId: c1, kind: .permission, text: "allowed", createdAt: now.addingTimeInterval(3), permissionStatus: .allowed))
        _ = try database.insert(ChatMessage(projectId: projectId, taskId: c1, kind: .user, text: "hi", createdAt: now.addingTimeInterval(4)))

        // Child 2: held run + pilot-fixing run (excluded from heldRunIDs) + finished run
        let child2 = try database.insert(Chat(
            projectId: projectId, title: "Child 2", body: "", source: .chat, status: .waitingOnYou,
            kind: .task, parentChatId: ownerId, createdAt: now, updatedAt: now
        ))
        let c2 = try #require(child2.id)
        let holdReq = try database.createChatRequest(ChatRequest(projectId: projectId, taskId: c2, kind: .approval, title: "Approve", createdAt: now.addingTimeInterval(20)))
        let heldRun = try database.insert(
            Run(projectId: projectId, taskId: c2, workflow: "feature", currentStep: "approve", status: .waitingOnYou, startedAt: now.addingTimeInterval(15), title: "Held", workflowSnapshot: Self.workflowSnapshot),
            state: RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", requestId: holdReq.id, message: "Approve"))
        )
        try database.writer.write { db in
            try db.execute(sql: "UPDATE chatRequest SET runId = ? WHERE id = ?", arguments: [heldRun.id, holdReq.id])
        }
        let pilotFixingRun = try database.insert(
            Run(projectId: projectId, taskId: c2, workflow: "feature", currentStep: "checks", status: .waitingOnYou, startedAt: now.addingTimeInterval(16), title: "Fixing", workflowSnapshot: Self.workflowSnapshot),
            state: RunEngineState(hold: RunHold(reason: .stepFailed, stepId: "checks", message: "Fixing", handledBy: .pilot))
        )
        let finishedRun = try database.insert(
            Run(projectId: projectId, taskId: c2, workflow: "feature", status: .succeeded, startedAt: now.addingTimeInterval(1), endedAt: now.addingTimeInterval(10), title: "Done", workflowSnapshot: Self.workflowSnapshot),
            state: RunEngineState()
        )

        // Child 3: closed task with open question — must be excluded
        let closed = try database.insert(Chat(
            projectId: projectId, title: "Closed", body: "", source: .chat, status: .done, closedAt: now,
            kind: .task, parentChatId: ownerId, createdAt: now, updatedAt: now
        ))
        _ = try database.createChatRequest(ChatRequest(projectId: projectId, taskId: closed.id, kind: .question, title: "Ignored", createdAt: now))

        // Major task + member task
        let major = try database.insert(Chat(
            projectId: projectId, title: "Major", body: "", source: .chat, status: .running,
            kind: .task, parentChatId: ownerId, isMajorTask: true, createdAt: now, updatedAt: now
        ))
        let member = try database.insert(Chat(
            projectId: projectId, title: "Member", body: "", source: .chat, status: .waitingOnYou,
            kind: .task, majorTaskId: major.id, createdAt: now, updatedAt: now
        ))
        let memberQ = try database.createChatRequest(ChatRequest(projectId: projectId, taskId: member.id, kind: .question, title: "Member Q", createdAt: now.addingTimeInterval(30)))

        let cards = database.childTaskCards(ownerChatId: ownerId)
        #expect(cards.map(\.task.id) == [c1, c2, member.id])
        #expect(cards[0].items.map(\.id) == ["message-\(pLegacy.id!)", "message-\(pPending.id!)"])
        #expect(cards[1].items.map(\.id) == ["hold-\(heldRun.id!)"])
        #expect(cards[2].items.map(\.id) == ["question-\(memberQ.id!)"])

        let heldIds = database.heldRunIDs([heldRun, pilotFixingRun, finishedRun])
        #expect(heldIds == [heldRun.id!])

        let timelines = database.runTimelines([heldRun, pilotFixingRun, finishedRun])
        #expect(timelines.count == 3)
        #expect(timelines[heldRun.id!]?.holdItem?.id == holdReq.id)
        #expect(timelines[pilotFixingRun.id!]?.pilotFixing != nil)
    }

    @Test func usageReportLimitsRunsAndMatchesSpendSummary() throws {
        let database = try AppDatabase.inMemory()
        let cal = Self.utcCalendar
        let now = Self.benchmarkNow
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/ur-limits"))
        let pid = try #require(project.id)
        let task = try database.insert(Chat(projectId: pid, title: "T", body: "", source: .chat, status: .done, createdAt: now, updatedAt: now))
        let tid = try #require(task.id)

        for i in 1...15 {
            let run = try database.insert(Run(projectId: pid, taskId: tid, workflow: "feature", status: .succeeded, startedAt: now, title: "Run \(i)"), state: RunEngineState())
            try database.record(UsageEntry(projectId: pid, runId: run.id, model: "claude-sonnet-4-6", inputTokens: 100, outputTokens: 50, costUSD: Double(i), recordedAt: now))
        }
        try database.record(UsageEntry(projectId: pid, runId: nil, model: "claude-opus-4-6", inputTokens: 200, outputTokens: 100, costUSD: 99.0, recordedAt: now))

        let report = try database.usageReport(period: .month, at: now, calendar: cal, runLimit: 12, expensiveTurnLimit: 5)
        #expect(report.byRun.count == 13)
        #expect(report.byRun.first?.title == "Run 15")
        #expect(report.byRun[11].title == "Run 4")
        #expect(report.byRun.last?.key == "run-none" && report.byRun.last?.costUSD == 99.0)
        #expect(report.expensiveTurns.count == 5)
        #expect(report.expensiveTurns.first?.costUSD == 99.0)

        let zeroLimits = try database.usageReport(period: .month, at: now, calendar: cal, runLimit: 0, expensiveTurnLimit: 0)
        #expect(zeroLimits.byRun.map(\.key) == ["run-none"])
        #expect(zeroLimits.expensiveTurns.isEmpty)

        let summary = try database.spendSummary(at: now, calendar: cal)
        #expect(abs(summary.weekUSD - report.totals.weekUSD) < 0.0001)
        #expect(abs(summary.monthUSD - report.totals.monthUSD) < 0.0001)
    }

    @Test func concurrentReadersAndWriterSucceedUnderWAL() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "saturn-wal-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try AppDatabase.open(at: dir.appending(path: "saturn.sqlite"))
        let now = Self.benchmarkNow
        let cal = Self.utcCalendar
        let project = try db.openProject(at: URL(fileURLWithPath: "/tmp/wal-test"))
        let pid = try #require(project.id)
        let owner = try db.ensureMainChat(projectId: pid, now: now)
        let ownerId = try #require(owner.id)
        let child = try db.insert(Chat(projectId: pid, title: "Child", body: "", source: .chat, status: .running, kind: .task, parentChatId: ownerId, createdAt: now, updatedAt: now))
        let childId = try #require(child.id)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    for _ in 0..<25 {
                        _ = try db.pendingPermissionCounts()
                        _ = try db.chatOwner(taskId: childId)
                        _ = db.childTaskCards(ownerChatId: ownerId)
                        _ = try db.usageTotals(at: now, calendar: cal)
                        _ = try db.qualityReport(projectIds: [pid], weeks: 4, now: now, calendar: cal)
                    }
                }
            }
            group.addTask {
                for i in 0..<60 {
                    _ = try db.insert(ChatMessage(
                        projectId: pid, taskId: childId, kind: i % 5 == 0 ? .permission : .agent,
                        text: "msg \(i)", createdAt: now.addingTimeInterval(Double(i)),
                        permissionStatus: i % 5 == 0 ? .pending : nil
                    ))
                    try db.record(UsageEntry(projectId: pid, model: "claude-sonnet-4-6", costUSD: 0.1, recordedAt: now.addingTimeInterval(Double(i))))
                }
            }
            try await group.waitForAll()
        }

        #expect(try db.pendingPermissionCounts(projectId: pid)[childId] == 12)
        #expect(abs(try db.usageTotals(at: now, calendar: cal).allTimeUSD - 6.0) < 0.0001)
    }

    @Test func hugeDBBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["SATURN_RUN_PERF_BENCH"] == "1" else { return }
        let f = try Self.buildHugeWALDatabase()
        defer { f.cleanUp() }
        let db = f.database
        let now = Self.benchmarkNow
        let cal = Self.utcCalendar

        // 1. EXPLAIN QUERY PLAN for all target queries
        try await db.writer.read { conn in
            let plans: [(String, String, StatementArguments)] = [
                ("PendingPermissionFeed (all)",
                 "SELECT chatMessage.projectId AS projectId, chatMessage.taskId AS taskId, COUNT(*) AS count FROM chatMessage JOIN task ON task.id = chatMessage.taskId WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ? AND task.closedAt IS NULL GROUP BY chatMessage.projectId, chatMessage.taskId",
                 ["permission", "pending"]),
                ("PendingPermissionFeed (project)",
                 "SELECT chatMessage.projectId AS projectId, chatMessage.taskId AS taskId, COUNT(*) AS count FROM chatMessage JOIN task ON task.id = chatMessage.taskId WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ? AND task.closedAt IS NULL AND chatMessage.projectId = ? GROUP BY chatMessage.projectId, chatMessage.taskId",
                 ["permission", "pending", f.project1Id]),
                ("permissionCard(requestId:)",
                 "SELECT * FROM chatMessage WHERE kind = ? AND permissionRequestId = ? LIMIT 1",
                 ["permission", f.samplePermissionRequestId]),
                ("fetchLatestReplies(after:)",
                 "SELECT taskId, MAX(id) AS id FROM chatMessage WHERE kind = ? AND id > ? GROUP BY taskId",
                 ["agent", f.maxMessageId - 5]),
                ("openProposalChatIDs",
                 "SELECT DISTINCT taskId FROM chatMessage WHERE projectId = ? AND kind = 'proposal' AND status = 'open'",
                 [f.project1Id]),
                ("majorTaskSpecDrafts",
                 "SELECT * FROM chatMessage WHERE kind = ? AND json_extract(text, '$.majorTaskId') IS NOT NULL ORDER BY id",
                 ["specDraft"]),
                ("chatOwner(taskId:)",
                 "SELECT * FROM agent WHERE taskId = ? ORDER BY id LIMIT 1",
                 [f.sampleTaskId]),
                ("requestAgents(taskId:)",
                 "SELECT agent.* FROM agent WHERE agent.taskId = ? OR agent.runId IN (SELECT id FROM run WHERE run.taskId = ?) ORDER BY agent.id",
                 [f.sampleTaskId, f.sampleTaskId]),
                ("spawnedAgents(taskId:)",
                 "SELECT agent.* FROM agent WHERE agent.spawnedById IN (SELECT spawner.id FROM agent AS spawner WHERE spawner.taskId = ? OR spawner.runId IN (SELECT id FROM run WHERE run.taskId = ?)) ORDER BY agent.id",
                 [f.sampleTaskId, f.sampleTaskId]),
                ("agent_active_projectId",
                 "SELECT * FROM agent WHERE projectId = ? AND archivedAt IS NULL ORDER BY id",
                 [f.project1Id]),
                ("permissionRequests(taskId:scope:)",
                 "SELECT * FROM permissionRequest WHERE taskId = ? AND scope = ? ORDER BY id",
                 [f.sampleTaskId, "chat"]),
                ("permissionRequest(requestId:)",
                 "SELECT * FROM permissionRequest WHERE requestId = ? LIMIT 1",
                 [f.sampleChatRequestId]),
                ("correction(pinId:)",
                 "SELECT * FROM correction WHERE pinId = ? LIMIT 1",
                 [f.samplePinId]),
                ("usageTotals(since:)",
                 "SELECT COALESCE(SUM(costUSD), 0) FROM usage WHERE recordedAt >= ?",
                 [now.addingTimeInterval(-30 * 86400)]),
                ("waitingTasks",
                 "SELECT * FROM task WHERE dependsOnTaskIds IS NOT NULL AND dependsOnTaskIds != '[]' AND closedAt IS NULL AND NOT EXISTS (SELECT 1 FROM run WHERE run.taskId = task.id) ORDER BY id",
                 []),
                ("tasks(dependingOn:)",
                 "SELECT * FROM task WHERE dependsOnTaskIds IS NOT NULL AND EXISTS (SELECT 1 FROM json_each(task.dependsOnTaskIds) WHERE json_each.value = ?) ORDER BY id",
                 [f.dependencyTargetTaskId]),
            ]
            print("\n=== EXPLAIN QUERY PLAN ===")
            for (label, sql, args) in plans {
                let details = try Self.explain(conn, sql: sql, arguments: args)
                print("[\(label)] -> \(details.joined(separator: " | "))")
            }
        }

        // 2. Latency measurements
        print("\n=== LATENCY (median ms, Huge WAL DB) ===")
        let tPendingAll = try Self.medianMs(15) { _ = try db.pendingPermissionCounts() }
        let tPendingProj = try Self.medianMs(15) { _ = try db.pendingPermissionCounts(projectId: f.project1Id) }
        let tPermCard = try Self.medianMs(25) { _ = try db.permissionCard(requestId: f.samplePermissionRequestId) }
        let tLatestReplies = try Self.medianMs(15) {
            _ = try db.writer.read { conn in try AppDatabase.fetchLatestReplies(conn, after: f.maxMessageId - 5) }
        }
        let tOpenProposals = try Self.medianMs(15) { _ = try db.openProposalChatIDs(projectId: f.project1Id) }
        let tSpecDrafts = try Self.medianMs(15) { _ = try db.majorTaskSpecDrafts() }
        let tChatOwner = try Self.medianMs(25) { _ = try db.chatOwner(taskId: f.sampleTaskId) }
        let tReqAgents = try Self.medianMs(25) { _ = try db.requestAgents(taskId: f.sampleTaskId) }
        let tSpawned = try Self.medianMs(25) { _ = try db.spawnedAgents(taskId: f.sampleTaskId) }
        let tPermReqs = try Self.medianMs(25) { _ = try db.permissionRequests(taskId: f.sampleTaskId, agentId: 1) }
        let tPermReqById = try Self.medianMs(25) { _ = try db.permissionRequest(requestId: f.sampleChatRequestId) }
        let tWaiting = try Self.medianMs(15) { _ = try db.waitingTasks() }

        var qrResult: QualityReport?
        let tQuality = try Self.medianMs(7) {
            qrResult = try db.qualityReport(projectIds: [f.project1Id], weeks: 8, now: now, calendar: cal)
        }
        var cards6: [ChildTaskCards] = []
        let tCards6 = Self.medianMs(9) {
            cards6 = db.childTaskCards(ownerChatId: f.mainChat6ChildrenId)
        }
        var cards30: [ChildTaskCards] = []
        let tCards30 = Self.medianMs(5) {
            cards30 = db.childTaskCards(ownerChatId: f.mainChat30ChildrenId)
        }
        var usageRep: UsageReport?
        let tUsageMonth = try Self.medianMs(7) {
            usageRep = try db.usageReport(period: .month, at: now, calendar: cal)
        }
        var usageTot: UsageTotals?
        let tUsageTotals = try Self.medianMs(15) {
            usageTot = try db.usageTotals(at: now, calendar: cal)
        }

        func fmt(_ v: Double) -> String { String(format: "%.3f ms", v) }
        print("PendingPermissionFeed (all):         \(fmt(tPendingAll))")
        print("PendingPermissionFeed (project):     \(fmt(tPendingProj))")
        print("permissionCard(requestId:):          \(fmt(tPermCard))")
        print("fetchLatestReplies(after: max-5):    \(fmt(tLatestReplies))")
        print("openProposalChatIDs:                 \(fmt(tOpenProposals))")
        print("majorTaskSpecDrafts:                 \(fmt(tSpecDrafts))")
        print("chatOwner(taskId:):                  \(fmt(tChatOwner))")
        print("requestAgents(taskId:):              \(fmt(tReqAgents))")
        print("spawnedAgents(taskId:):              \(fmt(tSpawned))")
        print("permissionRequests(taskId:):         \(fmt(tPermReqs))")
        print("permissionRequest(requestId:):       \(fmt(tPermReqById))")
        print("waitingTasks():                      \(fmt(tWaiting))")
        print("qualityReport(1 proj, 8 weeks):      \(fmt(tQuality))")
        print("childTaskCards (6 children):         \(fmt(tCards6))")
        print("childTaskCards (30 children):        \(fmt(tCards30))")
        print("usageReport(.month):                 \(fmt(tUsageMonth))")
        print("usageTotals():                       \(fmt(tUsageTotals))")

        // Print checksums so we verify exact output equivalence BEFORE vs AFTER
        let qr = try #require(qrResult)
        let ur = try #require(usageRep)
        let ut = try #require(usageTot)
        print("\n=== RESULT CHECKSUMS ===")
        print("QualityReport total: approved=\(qr.total.approvedChanges) finished=\(qr.total.finishedRuns) reworked=\(qr.total.reworkedRuns) checks=\(qr.total.checkRuns) failFirst=\(qr.total.checkRunsFailingFirst) retries=\(qr.total.checkRetries) approvals=\(qr.total.approvals) sentBack=\(qr.total.sentBack) dupWarn=\(qr.total.duplicationWarnings) approvalMinCount=\(qr.total.approvalMinutes.count) rulesAdded=\(qr.total.rulesAdded) cost=\(String(format: "%.2f", qr.total.costUSD))")
        print("ChildTaskCards(6): count=\(cards6.count) items=\(cards6.map { "\($0.task.id ?? 0):\($0.items.count)" }.joined(separator: ","))")
        print("ChildTaskCards(30): count=\(cards30.count) totalItems=\(cards30.reduce(0) { $0 + $1.items.count })")
        print("UsageTotals: week=\(String(format: "%.2f", ut.weekUSD)) month=\(String(format: "%.2f", ut.monthUSD)) all=\(String(format: "%.2f", ut.allTimeUSD))")
        print("UsageReport(.month): proj=\(ur.byProject.count) runs=\(ur.byRun.count) topRun=\(ur.byRun.first?.key ?? ""):\(String(format: "%.2f", ur.byRun.first?.costUSD ?? 0)) lastRun=\(ur.byRun.last?.key ?? ""):\(String(format: "%.2f", ur.byRun.last?.costUSD ?? 0)) roles=\(ur.byRole.count) models=\(ur.byModel.count) expensive=\(ur.expensiveTurns.count)")

        // 3. Concurrent load: 4 readers + 1 writer (200 writes)
        let concurrentStart = ContinuousClock.now
        let (readerSamples, writerMs) = try await withThrowingTaskGroup(of: (isWriter: Bool, samples: [Double], totalMs: Double).self) { group in
            for r in 0..<4 {
                group.addTask {
                    var samples: [Double] = []
                    for i in 0..<30 {
                        let s = ContinuousClock.now
                        switch (r + i) % 4 {
                        case 0: _ = try db.pendingPermissionCounts()
                        case 1: _ = try db.chatOwner(taskId: f.sampleTaskId)
                        case 2: _ = db.childTaskCards(ownerChatId: f.mainChat6ChildrenId)
                        default: _ = try db.usageTotals(at: now, calendar: cal)
                        }
                        let el = ContinuousClock.now - s
                        samples.append(Double(el.components.seconds) * 1000.0 + Double(el.components.attoseconds) / 1e15)
                    }
                    return (false, samples, 0)
                }
            }
            group.addTask {
                let s = ContinuousClock.now
                for i in 0..<200 {
                    _ = try db.insert(ChatMessage(
                        projectId: f.project1Id, taskId: f.sampleTaskId, kind: .agent,
                        text: "Concurrent write \(i)", createdAt: now.addingTimeInterval(Double(i))
                    ))
                    if i % 4 == 0 {
                        try db.record(UsageEntry(
                            projectId: f.project1Id, model: "claude-sonnet-4-6",
                            inputTokens: 500, outputTokens: 100, costUSD: 0.05, recordedAt: now.addingTimeInterval(Double(i))
                        ))
                    }
                }
                let el = ContinuousClock.now - s
                let ms = Double(el.components.seconds) * 1000.0 + Double(el.components.attoseconds) / 1e15
                return (true, [], ms)
            }
            var allReaders: [Double] = []
            var wMs: Double = 0
            for try await res in group {
                if res.isWriter { wMs = res.totalMs } else { allReaders += res.samples }
            }
            return (allReaders, wMs)
        }
        let wallEl = ContinuousClock.now - concurrentStart
        let wallMs = Double(wallEl.components.seconds) * 1000.0 + Double(wallEl.components.attoseconds) / 1e15
        let sortedReaders = readerSamples.sorted()
        let p50 = sortedReaders[sortedReaders.count / 2]
        let p95 = sortedReaders[Int(Double(sortedReaders.count) * 0.95)]
        print("\n=== CONCURRENT LOAD (4 readers x 30 ops + 1 writer x 250 writes) ===")
        print("Reader p50: \(fmt(p50)), Reader p95: \(fmt(p95)), Writer total (250 writes): \(fmt(writerMs)) (\(fmt(writerMs / 250.0))/write), Wall: \(fmt(wallMs))")
    }
}
