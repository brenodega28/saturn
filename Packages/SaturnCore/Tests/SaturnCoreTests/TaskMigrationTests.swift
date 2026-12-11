import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct TaskMigrationTests {
    let at = Date(timeIntervalSince1970: 1_800_000_000)

    func legacyDatabase() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v32-host-capabilities")
        let later = at.addingTimeInterval(60)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'shop', '/tmp/shop', 1, ?, ?)", arguments: [at, at])
            try db.execute(sql: """
                INSERT INTO task (id, projectId, title, source, status, leadModel, leadEffort, closedAt, closeReason, createdAt, updatedAt) VALUES
                (1, 1, 'Two runs', 'chat', 'incoming', 'sonnet', 'high', ?, 'done', ?, ?),
                (2, 1, 'Just talk', 'chat', 'incoming', NULL, NULL, NULL, NULL, ?, ?),
                (3, 1, 'Newest', 'chat', 'incoming', NULL, NULL, NULL, NULL, ?, ?)
                """, arguments: [at, at, at, at, at, later, later])
            try db.execute(sql: """
                INSERT INTO run (id, projectId, taskId, workflow, status, startedAt, endedAt, title, brief, outcome) VALUES
                (10, 1, 1, 'feature-delivery', 'succeeded', ?, ?, 'First run', 'Build the cart', 'merged'),
                (11, 1, 1, 'small-task', 'failed', ?, ?, 'Second run', 'Fix totals', 'failed'),
                (12, 1, 3, 'small-task', 'running', ?, NULL, 'Live run', 'Keep going', NULL)
                """, arguments: [at, at, later, later, later])
            try db.execute(sql: """
                INSERT INTO agent (id, projectId, runId, taskId, role, name, status, createdAt, updatedAt) VALUES
                (20, 1, 11, 1, 'lead', 'Lead', 'idle', ?, ?),
                (21, 1, 10, NULL, 'builder', 'Builder', 'idle', ?, ?),
                (22, 1, 11, NULL, 'builder', 'Builder 2', 'idle', ?, ?),
                (23, 1, 11, NULL, 'checker', 'Checker', 'idle', ?, ?),
                (24, 1, NULL, 2, 'lead', 'Lead 2', 'idle', ?, ?)
                """, arguments: StatementArguments(Array(repeating: at, count: 10)))
            try db.execute(sql: """
                INSERT INTO leadMessage (projectId, taskId, kind, text, createdAt) VALUES
                (1, 1, 'user', 'hello', ?), (1, 1, 'lead', 'hi', ?), (1, 2, 'user', 'just talking', ?)
                """, arguments: [at, at, at])
            try db.execute(sql: """
                INSERT INTO chatRequest (projectId, taskId, runId, kind, title, status, createdAt) VALUES (1, 1, 11, 'question', 'Builder 2 asks', 'open', ?)
                """, arguments: [at])
        }
        return queue
    }

    @Test func aChatWithTwoRunsBecomesAHistoryChatPlusTwoTasks() throws {
        let database = try AppDatabase(try legacyDatabase())

        let chat = try #require(try database.task(id: 1))
        #expect(chat.kind == .chat && chat.isMainChat)
        #expect(chat.closeReason == .archived && chat.isClosed && chat.finishedAt == nil)
        #expect(try database.chatMessages(taskId: 1).map(\.text) == ["hello", "hi"])
        #expect(try database.chatOwner(taskId: 1)?.id == 20)
        #expect(try database.agent(id: 20)?.runId == nil)

        let tasks = try database.tasks(parentChatId: 1)
        #expect(tasks.map(\.title) == ["First run", "Second run"])
        #expect(tasks.allSatisfy { $0.isTask && $0.parentChatId == 1 && $0.chatModel == "sonnet" && $0.chatEffort == .high })
        #expect(tasks.map(\.body) == ["Build the cart", "Fix totals"])
        #expect(tasks.map(\.closeReason) == [.done, .done])

        let (first, second) = (try #require(tasks[0].id), try #require(tasks[1].id))
        #expect(try database.runs(taskId: first).map(\.id) == [10])
        #expect(try database.runs(taskId: second).map(\.id) == [11])
        #expect(try database.runs(taskId: 1).isEmpty)
        #expect(try database.requestAgents(taskId: first).map(\.id) == [21])
        #expect(try database.requestAgents(taskId: second).map(\.id) == [22, 23])
        #expect(try database.requestQuestions(taskId: second).count == 1)
        #expect(try database.chatOwner(taskId: second) == nil)

        let seed = try #require(try database.chatMessages(taskId: second).first)
        #expect(seed.kind == .note && seed.text.contains("Two runs") && seed.text.contains("Fix totals"))
    }

    @Test func taskStatusFollowsTheRunAndTheOldChat() throws {
        let queue = try legacyDatabase()
        try queue.write { db in try db.execute(sql: "UPDATE task SET closedAt = NULL, closeReason = NULL WHERE id = 1") }
        let database = try AppDatabase(queue)

        let tasks = try database.tasks(parentChatId: 1)
        #expect(tasks[0].finishedAt == at && tasks[0].isFinished)
        #expect(tasks[1].finishedAt == nil && !tasks[1].isClosed)
        #expect(try database.task(id: 1)?.closeReason == .archived)
    }

    @Test func aChatWithoutRunsStaysAPlainChatAndOnlyTheNewestStaysOpen() throws {
        let database = try AppDatabase(try legacyDatabase())

        let plain = try #require(try database.task(id: 2))
        #expect(plain.isMainChat && plain.isArchived && plain.parentChatId == nil)
        #expect(try database.chatMessages(taskId: 2).map(\.text) == ["just talking"])
        #expect(try database.tasks(parentChatId: 2).isEmpty)
        #expect(try database.chatOwner(taskId: 2)?.id == 24)

        #expect(try database.mainChat(projectId: 1)?.id == 3)
        #expect(try database.tasks(parentChatId: 3).map(\.title) == ["Live run"])
        #expect(try database.archivedChats(projectId: 1).map(\.id) == [2, 1])
        let open = try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task WHERE kind = 'chat' AND closedAt IS NULL") }
        #expect(open == 1)
    }

    @Test func runningTheBackfillAgainIsANoOp() throws {
        let queue = try legacyDatabase()
        let database = try AppDatabase(queue)
        let before = try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task") }

        try queue.write { db in try AppDatabase.splitChatsIntoTasks(db) }
        _ = try AppDatabase(queue)

        let after = try database.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task") }
        #expect(before == 6 && after == before)
        #expect(try database.tasks(parentChatId: 1).count == 2)
    }

    @Test func runSpecLinksAndDraftsMoveToTheirTask() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "task-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let queue = try legacyDatabase()
        let legacy = SpecStore(paths: paths)
        let draft = SpecDocument(title: "Totals", summary: "Fix totals")
        try legacy.write(draft, to: legacy.draftURL(projectId: 1, taskId: 1))
        try legacy.save(RunSpecLink(projectId: 1, taskId: 1, path: "spec/totals.md", branch: "saturn/spec-run-11"), runId: 11)

        let database = try AppDatabase(queue)
        let store = SpecStore(paths: paths, database: database)
        store.adoptMigratedTaskSpecs()
        store.adoptMigratedTaskSpecs()

        let second = try #require(try database.tasks(parentChatId: 1).last?.id)
        #expect(store.link(runId: 11)?.taskId == second)
        #expect(try store.draft(projectId: 1, taskId: second)?.title == "Totals")
        #expect(store.runSpec(runId: 11)?.document.summary == "Fix totals")
    }

    @Test func olderClientsWithoutKindDecodeAsChats() throws {
        let json = #"{"id":4,"projectId":1,"title":"t","body":"","source":"chat","status":"incoming","labels":[],"isOnboarding":false,"createdAt":0,"updatedAt":0}"#
        let chat = try JSONDecoder().decode(Chat.self, from: Data(json.utf8))
        #expect(chat.kind == .chat && chat.parentChatId == nil)
    }
}
