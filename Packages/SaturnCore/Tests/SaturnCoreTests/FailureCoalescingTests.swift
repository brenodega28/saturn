import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite struct FailureCoalescingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    struct Fixture {
        var database: AppDatabase
        var projectID: Int64
        var chat: Chat
        var run: Run
        var builder: Agent
        var checker: Agent
    }

    func fixture(_ database: AppDatabase? = nil) throws -> Fixture {
        let database = try database ?? AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/shop-\(UUID().uuidString)"))
        let projectID = try #require(project.id)
        let chat = try database.insert(Chat(projectId: projectID, title: "Refunds", body: "", source: .chat, status: .running, createdAt: now, updatedAt: now))
        let run = try makeRun(database, projectID: projectID, chat: chat)
        let builder = try database.insert(Agent(projectId: projectID, runId: run.id, role: "builder", name: "builder-34", status: .working, createdAt: now, updatedAt: now))
        let checker = try database.insert(Agent(projectId: projectID, runId: run.id, role: "checker", name: "checker-2", status: .working, createdAt: now, updatedAt: now))
        return Fixture(database: database, projectID: projectID, chat: chat, run: run, builder: builder, checker: checker)
    }

    func makeRun(_ database: AppDatabase, projectID: Int64, chat: Chat) throws -> Run {
        try database.insert(Run(projectId: projectID, taskId: try #require(chat.id), workflow: "w", status: .running, startedAt: now), state: RunEngineState())
    }

    func failure(_ f: Fixture, runId: Int64?, agentId: Int64?, title: String = "Builder 34 is stuck", body: String, at minutes: Double) -> ChatRequest {
        ChatRequest(
            projectId: f.projectID, runId: runId, agentId: agentId, kind: .failure, title: title, body: body,
            createdAt: now.addingTimeInterval(minutes * 60)
        )
    }

    func failures(_ database: AppDatabase) throws -> [ChatRequest] {
        try database.writer.read { db in
            try ChatRequest.filter(Column("kind") == ChatRequestKind.failure.rawValue).order(Column("id")).fetchAll(db)
        }
    }

    @Test func repeatedFailuresUpdateOneRowWithTheLatestBodyCountAndTime() throws {
        let f = try fixture()
        let first = try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 11 min.", at: 0))
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 12 min.", at: 20))
        let latest = try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 17 min.", at: 45))

        let rows = try failures(f.database)
        #expect(rows.count == 1)
        #expect(latest.id == first.id)
        #expect(rows.first?.body == "No output for 17 min. · Happened 3 times")
        #expect(rows.first?.createdAt == now.addingTimeInterval(45 * 60))
        #expect(rows.first?.status == .open)
        #expect(rows.first?.taskId == f.chat.id)
        #expect(rows.first == latest)
    }

    @Test func aSingleFailureHasNoRepeatSuffix() throws {
        let f = try fixture()
        let only = try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 11 min.", at: 0))
        #expect(only.body == "No output for 11 min.")
        #expect(FailureRepeat.count(in: only.body) == 1)
        #expect(FailureRepeat.count(in: "No output · Happened 12 times") == 12)
        #expect(FailureRepeat.count(in: "No output · Happened many times") == 1)
    }

    @Test func aDismissedFailureReopensInTheSameRow() throws {
        let f = try fixture()
        let first = try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 11 min.", at: 0))
        try f.database.resolveChatRequest(id: try #require(first.id), status: .dismissed, now: now.addingTimeInterval(60))
        let again = try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "No output for 13 min.", at: 30))

        let rows = try failures(f.database)
        #expect(rows.map(\.id) == [first.id])
        #expect(again.status == .open)
        #expect(again.resolvedAt == nil)
        #expect(again.response == nil)
        #expect(again.body == "No output for 13 min. · Happened 2 times")
        #expect(try f.database.openChatRequests(projectId: f.projectID).map(\.id) == [first.id])
    }

    @Test func differentAgentsTitlesAndRunsStaySeparate() throws {
        let f = try fixture()
        let otherRun = try makeRun(f.database, projectID: f.projectID, chat: f.chat)
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, body: "a", at: 0))
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.checker.id, body: "b", at: 1))
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: f.builder.id, title: "Builder 34 crashed", body: "c", at: 2))
        try f.database.raiseOrUpdateFailure(failure(f, runId: otherRun.id, agentId: f.builder.id, body: "d", at: 3))
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: nil, body: "e", at: 4))
        try f.database.raiseOrUpdateFailure(failure(f, runId: f.run.id, agentId: nil, body: "f", at: 5))

        let rows = try failures(f.database)
        #expect(rows.map(\.body) == ["a", "b", "c", "d", "f · Happened 2 times"])
    }

    @Test func otherKindsAreNeverCoalesced() throws {
        let f = try fixture()
        var question = failure(f, runId: f.run.id, agentId: f.builder.id, body: "Which one?", at: 0)
        question.kind = .question
        try f.database.raiseOrUpdateFailure(question)
        try f.database.raiseOrUpdateFailure(question)
        let count = try f.database.writer.read { db in try ChatRequest.fetchCount(db) }
        #expect(count == 2)
    }

    @Test func cleanupKeepsOnlyTheNewestOpenDuplicate() throws {
        let f = try fixture()
        let cleanedAt = now.addingTimeInterval(3600)
        for minute in [0.0, 10, 20] {
            try f.database.createChatRequest(failure(f, runId: f.run.id, agentId: f.builder.id, body: "stuck \(Int(minute))", at: minute))
        }
        try f.database.createChatRequest(failure(f, runId: f.run.id, agentId: f.checker.id, body: "checker", at: 5))
        try f.database.createChatRequest(failure(f, runId: f.run.id, agentId: nil, body: "run old", at: 1))
        try f.database.createChatRequest(failure(f, runId: f.run.id, agentId: nil, body: "run new", at: 2))
        var question = failure(f, runId: f.run.id, agentId: f.builder.id, body: "ask", at: 0)
        question.kind = .question
        try f.database.createChatRequest(question)
        try f.database.createChatRequest(question)

        try f.database.writer.write { db in try FailureRepeat.dismissDuplicates(db, now: cleanedAt) }

        let open = try f.database.openChatRequests(projectId: f.projectID)
        #expect(open.filter { $0.kind == .failure }.map(\.body).sorted() == ["checker", "run new", "stuck 20"])
        #expect(open.filter { $0.kind == .question }.count == 2)
        let dismissed = try failures(f.database).filter { $0.status == .dismissed }
        #expect(dismissed.map(\.body).sorted() == ["run old", "stuck 0", "stuck 10"])
        #expect(dismissed.allSatisfy { $0.resolvedAt == cleanedAt })
    }

    @Test func theCleanupRunsAsAMigration() throws {
        #expect(AppDatabase.migrator.migrations.contains(FailureRepeat.migrationName))
        let queue = try DatabaseQueue()
        let f = try fixture(AppDatabase(queue))
        for minute in [0.0, 10] {
            try f.database.createChatRequest(failure(f, runId: f.run.id, agentId: f.builder.id, body: "stuck \(Int(minute))", at: minute))
        }
        try queue.write { db in
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = ?", arguments: [FailureRepeat.migrationName])
        }

        try AppDatabase.migrator.migrate(queue)

        #expect(try failures(f.database).map(\.status) == [.dismissed, .open])
    }

    @Test func theDaemonReplicatesAnUpdatedCardInPlace() async throws {
        let h = try await DaemonHarness.make()
        let f = try fixture(h.host.database)
        let client = try await h.connectedClient()
        defer { client.stop() }
        let replica = try #require(client.database)
        let feed = ChatRequestFeed(database: replica)
        feed.start()
        defer { feed.stop() }
        let reporter = h.host.stallReporter
        let clock = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))

        for (index, silence) in [14.0, 16, 19].enumerated() {
            let lastOutput = clock.addingTimeInterval(Double(index) * 3600)
            let stalled = StalledWorker(agent: f.builder, lastOutputAt: lastOutput, workerOutputAt: lastOutput, stallMinutes: 10)
            try reporter.report([stalled], now: lastOutput.addingTimeInterval(silence * 60))
            if index == 0 {
                try await waitUntil(timeout: .seconds(5)) { feed.items.count == 1 }
                let id = try #require(feed.items.first?.id)
                try h.host.database.resolveChatRequest(id: id, status: .dismissed)
                try await waitUntil(timeout: .seconds(5)) { feed.items.isEmpty }
            }
        }

        let expected = "No output for 19 min. It may be waiting on a prompt or a hung command. · Happened 3 times"
        try await waitUntil(timeout: .seconds(5)) { feed.items.first?.body == expected }
        #expect(feed.items.count == 1)
        #expect(feed.items.first?.status == .open)
        let replicated = try #require(try client.read { db in
            try ChatRequest.filter(Column("kind") == ChatRequestKind.failure.rawValue).fetchAll(db)
        })
        #expect(replicated.count == 1)
        #expect(replicated.first?.createdAt == clock.addingTimeInterval(7200 + 19 * 60))
        await h.cleanUp()
    }
}
