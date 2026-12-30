import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct AppDatabaseTests {
    @Test func migratesAllTables() throws {
        let database = try AppDatabase.inMemory()
        let tables = try database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%' ORDER BY name")
        }
        #expect(tables == ["agent", "changeLog", "chatMessage", "chatRequest", "correction", "evalRun", "evidence", "explorerItem", "explorerSnapshot", "fleetHost", "hostCapabilities", "mergeQueue", "permissionRequest", "pin", "project", "projectEnvVariable", "projectHome", "projectMachine", "remoteTask", "repoRating", "reviewViewedFile", "run", "runStep", "task", "taskOrigin", "usage"])
    }

    @Test func agentTiersMigrationRewritesPilotsByChatKindAndKeepsEveryMessage() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v35-merge-queue")
        let now = Date()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'p', '/tmp/p', 1, ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt, kind) VALUES (2, 'All projects', '/tmp/home', 1, ?, ?, 'global')", arguments: [now, now])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, leadModel, createdAt, updatedAt) VALUES (10, 1, 'Lead', 'chat', 'incoming', 'chat', 'haiku', ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, parentChatId, createdAt, updatedAt) VALUES (11, 1, 'Fix it', 'chat', 'incoming', 'task', 10, ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, createdAt, updatedAt) VALUES (12, 2, 'Lead', 'chat', 'incoming', 'chat', ?, ?)", arguments: [now, now])
            try db.execute(sql: """
                INSERT INTO run (id, projectId, taskId, workflow, status, startedAt, workflowSnapshot, engineState) VALUES (20, 1, 11, 'feature', 'waiting_on_you', ?, ?, ?)
                """, arguments: [now, "name: Feature\nsteps:\n  - id: plan\n    type: agent\n    agent: lead\n", #"{"hold":{"reason":"step_failed","stepId":"qa","message":"x","handledBy":"lead"},"leadAttempts":{"qa":1}}"#])
            try db.execute(sql: "INSERT INTO runStep (runId, stepId, status, startedAt, input) VALUES (20, 'plan', 'done', ?, ?)", arguments: [now, #"{"plan":{"tasks":[{"agent":"lead","title":"t"}]}}"#])
            let agents: [(Int, Int, String, String, Int?, Int?)] = [
                (1, 1, "lead", "Lead", 10, nil), (2, 1, "lead", "Lead 2", 11, nil), (3, 1, "lead", "Lead 3", nil, 20),
                (4, 1, "builder", "Builder", 11, 20), (5, 2, "lead", "Lead", 12, nil), (6, 1, "lead", "Pilot 7", 11, nil),
            ]
            for (id, project, role, name, taskId, runId) in agents {
                try db.execute(
                    sql: "INSERT INTO agent (id, projectId, role, name, status, taskId, runId, createdAt, updatedAt) VALUES (?, ?, ?, ?, 'idle', ?, ?, ?, ?)",
                    arguments: [id, project, role, name, taskId, runId, now, now]
                )
            }
            for (task, kind, title) in [(10, "lead", nil), (10, "user", nil), (11, "lead", nil), (11, "permission", "Lead 2"), (12, "note", nil), (10, "permission", "Lead"), (11, "permission", "Lead 40"), (11, "permission", "Lead Backup")] as [(Int, String, String?)] {
                try db.execute(sql: "INSERT INTO leadMessage (projectId, taskId, kind, text, title, createdAt) VALUES (1, ?, ?, 'hi', ?, ?)", arguments: [task, kind, title, now])
            }
        }

        let database = try AppDatabase(queue)

        let agents = try database.writer.read { db in try Row.fetchAll(db, sql: "SELECT id, role, name FROM agent ORDER BY id") }
            .map { "\($0["role"] as String):\($0["name"] as String)" }
        #expect(agents == ["commander:Commander", "pilot:Pilot 2", "pilot:Pilot 3", "builder:Builder", "general:General", "pilot:Pilot 7"])
        #expect(try database.agent(id: 1)?.kind == .commander)
        #expect(try database.agent(id: 5)?.kind == .general)

        let messages = try database.writer.read { db in try Row.fetchAll(db, sql: "SELECT kind, title FROM chatMessage ORDER BY id") }
        #expect(messages.count == 8)
        #expect(messages.map { $0["kind"] as String } == ["agent", "user", "agent", "permission", "note", "permission", "permission", "permission"])
        #expect(messages.map { $0["title"] as String? } == [nil, nil, nil, "Pilot 2", nil, "Commander", "Pilot 40", "Lead Backup"])

        #expect(try database.task(id: 10)?.title == "Commander")
        #expect(try database.task(id: 12)?.title == "General")
        #expect(try database.task(id: 10)?.chatModel == "haiku")

        let run = try #require(try database.writer.read { db in try Row.fetchOne(db, sql: "SELECT workflowSnapshot, engineState FROM run WHERE id = 20") })
        #expect((run["workflowSnapshot"] as String).contains("agent: pilot"))
        let state = try JSONDecoder().decode(RunEngineState.self, from: Data((run["engineState"] as String).utf8))
        #expect(state.hold?.handledBy == .pilot)
        #expect(state.pilotAttempts == ["qa": 1])
        #expect(!(run["engineState"] as String).contains("lead"))
        let input = try database.writer.read { db in try String.fetchOne(db, sql: "SELECT input FROM runStep WHERE runId = 20") }
        #expect(input?.contains(#""agent":"pilot""#) == true)

        try database.writer.write { db in try AgentTierMigration.migrate(db) }
        let again = try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM chatMessage") }
        #expect(again == 8)
        #expect(try database.agent(id: 2)?.name == "Pilot 2")
    }

    @Test func snapshotsKeepALeadMessageCopyForOlderRemoteBuilds() throws {
        let database = try AppDatabase.inMemory()
        let now = Date()
        try database.writer.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'p', '/tmp/p', 1, ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, createdAt, updatedAt) VALUES (3, 1, 'c', 'chat', 'incoming', ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO chatMessage (id, projectId, taskId, kind, text, createdAt) VALUES (7, 1, 3, 'agent', 'Hi', ?), (9, 1, 3, 'user', 'Yo', ?)", arguments: [now, now])
            try LegacyReplicaTables.add(db)
            try LegacyReplicaTables.add(db)
        }
        let rows = try database.writer.read { db in try Row.fetchAll(db, sql: "SELECT rowid, kind, text FROM leadMessage ORDER BY rowid") }
        #expect(rows.map { "\($0["rowid"] as Int64):\($0["kind"] as String):\($0["text"] as String)" } == ["7:lead:Hi", "9:user:Yo"])
    }

    @Test func agentTiersMigrationRenamesAroundTakenNames() {
        #expect(AgentTierMigration.renamed("Lead 7", to: .pilot, taken: ["pilot 7"]) == "Pilot 8")
        #expect(AgentTierMigration.renamed("Lead", to: .commander, taken: []) == "Commander")
        #expect(AgentTierMigration.renamed("Ada", to: .pilot, taken: []) == "Ada")
        #expect(SnapshotYAMLRewrite.pilotSteps(in: "steps:\n  - id: a\n    agent: lead\n    title: lead the way\n") == "steps:\n  - id: a\n    agent: pilot\n    title: lead the way\n")
    }

    @Test func chatFirstMigrationTurnsGitHubTasksIntoChatsAndDropsGitHubAndDirectMessages() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v22-permission-chat-rules")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, isOpen, createdAt, lastOpenedAt) VALUES ('p', '/tmp/p', 1, ?, ?)", arguments: [Date(), Date()])
            try db.execute(
                sql: "INSERT INTO task (projectId, title, source, sourceURL, externalNumber, repository, status, createdAt, updatedAt) VALUES (1, '#231 VAT rounding', 'github', 'https://github.com/acme/shop/issues/231', 231, 'acme/shop', 'incoming', ?, ?)",
                arguments: [Date(), Date()]
            )
        }

        let database = try AppDatabase(queue)

        let task = try #require(try database.task(id: 1))
        #expect(task.source == .chat)
        #expect(task.title == "#231 VAT rounding")
        let tables = try database.writer.read { db in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        #expect(!tables.contains("githubWriteBack"))
        #expect(!tables.contains("directMessage"))
        let runColumns = try database.writer.read { db in try db.columns(in: "run").map(\.name) }
        #expect(runColumns.contains("pushedAt"))
    }

    @Test func chatFinishedMigrationAddsFinishedAtAndKeepsClosedChats() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v26-change-log")
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'shop', '/tmp/shop', 1, ?, ?)", arguments: [at, at])
            try db.execute(sql: """
                INSERT INTO task (id, projectId, title, source, status, closedAt, closeReason, createdAt, updatedAt) VALUES
                (1, 1, 'Met', 'chat', 'incoming', ?, 'done', ?, ?),
                (2, 1, 'Abandoned', 'chat', 'incoming', ?, 'dropped', ?, ?),
                (3, 1, 'Going', 'chat', 'incoming', NULL, NULL, ?, ?)
                """, arguments: [at, at, at, at, at, at, at, at])
        }

        let database = try AppDatabase(queue)

        let columns = try database.writer.read { db in try db.columns(in: "task").map(\.name) }
        #expect(columns.contains("finishedAt"))
        let chats = try [1, 2, 3].map { try #require(try database.task(id: $0)) }
        #expect(chats.map { $0.closeReason?.title } == ["Resolved", "Closed", nil])
        #expect(chats.map(\.finishedAt) == [nil, nil, nil])
        #expect(chats.map(\.isClosed) == [true, true, false])
    }

    @Test func chatRequestsMigrationMovesEveryInboxItemIntoAChatAndKeepsItsID() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v23-chat-first")
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'shop', '/tmp/shop', 1, ?, ?), (2, 'docs', '/tmp/docs', 1, ?, ?)", arguments: [at, at, at, at])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, createdAt, updatedAt) VALUES (10, 1, 'Refunds', 'chat', 'running', ?, ?), (11, 1, 'Newest', 'chat', 'running', ?, ?)", arguments: [at, at, at, at.addingTimeInterval(60)])
            try db.execute(sql: "INSERT INTO run (id, projectId, taskId, workflow, status, costUSD, startedAt, title, workflowSnapshot, engineState) VALUES (5, 1, 10, 'w', 'waitingOnYou', 0, ?, '', '', ?)", arguments: [at, #"{"hold":{"inboxItemId":40,"message":"Approve?","reason":"approval","stepId":"approve"}}"#])
            try db.execute(sql: """
                INSERT INTO inboxItem (id, projectId, runId, kind, title, body, status, createdAt, resolvedAt) VALUES
                (40, 1, 5, 'approval', 'Approve?', '', 'open', ?, NULL),
                (41, 1, NULL, 'question', 'Old answer', '', 'resolved', ?, ?),
                (42, 2, NULL, 'notice', 'Set up checks', 'No checks yet', 'open', ?, NULL),
                (43, 2, NULL, 'notice', 'Old notice', '', 'dismissed', ?, ?)
                """, arguments: [at, at, at, at, at, at])
            try db.execute(sql: "INSERT INTO permissionRequest (projectId, agentId, capability, request, status, createdAt, inboxItemId) SELECT 1, 7, 'run_shell', 'make', 'pending', ?, 40", arguments: [at])
        }

        let database = try AppDatabase(queue)

        let requests = try database.writer.read { db in try ChatRequest.order(Column("id")).fetchAll(db) }
        #expect(requests.map(\.id) == [40, 41, 42, 43])
        let runTask = try database.run(id: 5)?.taskId
        #expect(try database.task(id: try #require(runTask))?.parentChatId == 10)
        #expect(requests.map(\.taskId) == [runTask, 11, requests[2].taskId, requests[2].taskId])
        #expect(requests.map(\.status) == [.open, .answered, .open, .dismissed])
        let startedID = try #require(requests[2].taskId)
        let started = try #require(try database.task(id: startedID))
        #expect(started.projectId == 2 && started.title == "Set up checks" && started.status == .waitingOnYou)
        #expect(try database.engineState(runId: 5).hold?.requestId == 40)
        #expect(try database.permissionRequest(requestId: 40) != nil)
        let tables = try database.writer.read { db in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        #expect(!tables.contains("inboxItem"))
    }

    @Test func reopeningAProjectUpdatesInsteadOfDuplicating() throws {
        let database = try AppDatabase.inMemory()
        let url = URL(fileURLWithPath: "/Users/me/Code/shopfront", isDirectory: true)

        let first = try database.openProject(at: url, now: Date(timeIntervalSince1970: 100))
        try database.closeProject(id: first.id!)
        #expect(try database.openProjects().isEmpty)

        let second = try database.openProject(at: url, now: Date(timeIntervalSince1970: 200))

        #expect(second.id == first.id)
        #expect(second.name == "shopfront")
        #expect(try database.openProjects().map(\.id) == [first.id])
        #expect(try database.recentProjects().first?.lastOpenedAt == Date(timeIntervalSince1970: 200))
    }

    @Test func ordersRecentProjectsByLastOpened() throws {
        let database = try AppDatabase.inMemory()
        try database.openProject(at: URL(fileURLWithPath: "/a"), now: Date(timeIntervalSince1970: 1))
        try database.openProject(at: URL(fileURLWithPath: "/b"), now: Date(timeIntervalSince1970: 3))
        try database.openProject(at: URL(fileURLWithPath: "/c"), now: Date(timeIntervalSince1970: 2))

        #expect(try database.recentProjects().map(\.name) == ["b", "c", "a"])
        #expect(try database.recentProjects(limit: 1).map(\.name) == ["b"])
        #expect(try database.openProjects().map(\.name) == ["a", "b", "c"])
    }

    @Test func persistsTheFullRecordGraphAndCascadesOnForget() throws {
        let database = try AppDatabase.inMemory()
        let now = Date(timeIntervalSince1970: 1_000)
        let project = try database.openProject(at: URL(fileURLWithPath: "/repo"), now: now)
        let projectId = try #require(project.id)

        try database.writer.write { db in
            var task = Chat(projectId: projectId, title: "Refunds v2", body: "", source: .chat, status: .running, createdAt: now, updatedAt: now)
            try task.insert(db)
            var run = Run(projectId: projectId, taskId: task.id!, workflow: "feature-delivery", status: .running, startedAt: now)
            try run.insert(db)
            var agent = Agent(projectId: projectId, runId: run.id, role: "django-developer", name: "Django Dev 1", worktreePath: "/repo/.crew/django-dev-1", branch: "crew/django-dev-1/refunds", status: .working, createdAt: now, updatedAt: now)
            try agent.insert(db)
            var usage = UsageEntry(projectId: projectId, runId: run.id, agentId: agent.id, model: "claude-sonnet-5-5", inputTokens: 1_200, outputTokens: 300, costUSD: 0.42, recordedAt: now)
            try usage.insert(db)
        }

        let agent = try database.writer.read { db in try Agent.fetchOne(db) }
        #expect(agent?.status == .working)
        #expect(agent?.branch == "crew/django-dev-1/refunds")
        #expect(try database.spend(since: now) == 0.42)
        #expect(try database.spend(since: now.addingTimeInterval(1)) == 0)

        try database.forgetProject(id: projectId)

        let counts = try database.writer.read { db in
            try [Chat.fetchCount(db), Run.fetchCount(db), Agent.fetchCount(db), UsageEntry.fetchCount(db)]
        }
        #expect(counts == [0, 0, 0, 0])
    }

    @Test func agentNamesAreUniquePerProject() throws {
        let database = try AppDatabase.inMemory()
        let now = Date()
        let projectId = try #require(try database.openProject(at: URL(fileURLWithPath: "/repo")).id)

        try database.writer.write { db in
            var agent = Agent(projectId: projectId, role: "qa", name: "QA", status: .idle, createdAt: now, updatedAt: now)
            try agent.insert(db)
        }
        #expect(throws: DatabaseError.self) {
            try database.writer.write { db in
                var duplicate = Agent(projectId: projectId, role: "qa", name: "QA", status: .idle, createdAt: now, updatedAt: now)
                try duplicate.insert(db)
            }
        }
    }

    @Test func survivesReopeningFromDisk() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "saturn-db-\(UUID().uuidString)", directoryHint: .isDirectory)
            .appending(path: "saturn.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        do {
            let database = try AppDatabase.open(at: url)
            try database.openProject(at: URL(fileURLWithPath: "/repo"))
        }

        let reopened = try AppDatabase.open(at: url)
        #expect(try reopened.openProjects().map(\.path) == ["/repo"])
    }
}
