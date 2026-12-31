import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct RecordInsertTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func everyAutoIDRecordTakesItsRowIDOnInsert() throws {
        let database = try AppDatabase.inMemory()
        let covered = try database.writer.write { db in
            var rows = SequencedInserts(db: db)
            let project = try rows.insert(makeProject(), id: \.id)
            let chat = try rows.insert(makeChat(projectId: project), id: \.id)
            let run = try rows.insert(makeRun(projectId: project, taskId: chat), id: \.id)
            let agent = try rows.insert(makeAgent(projectId: project, runId: run), id: \.id)
            _ = try rows.insert(UsageEntry(projectId: project, runId: run, agentId: agent, model: "sonnet", costUSD: 1, recordedAt: now), id: \.id)
            _ = try rows.insert(makeStep(runId: run), id: \.id)
            let pin = try rows.insert(makePin(runId: run, agentId: agent), id: \.id)
            _ = try rows.insert(makeEvidence(runId: run, agentId: agent), id: \.id)
            _ = try rows.insert(ChatRequest(projectId: project, taskId: chat, kind: .question, title: "Which?", createdAt: now), id: \.id)
            _ = try rows.insert(ChatMessage(projectId: project, taskId: chat, kind: .user, text: "Hi", createdAt: now), id: \.id)
            _ = try rows.insert(MergeQueueItem(projectId: project, runId: run, taskId: chat, parentChatId: nil, position: 1, enqueuedAt: now, updatedAt: now), id: \.id)
            _ = try rows.insert(makeRating(projectId: project, taskId: chat), id: \.id)
            _ = try rows.insert(Correction(projectId: project, runId: run, pinId: pin, file: nil, text: "Use tabs", createdAt: now), id: \.id)
            _ = try rows.insert(makePermissionRequest(projectId: project, agentId: agent), id: \.id)
            _ = try rows.insert(FleetHost(destination: "me@mini", addedAt: now), id: \.id)
            _ = try rows.insert(makeRemoteTask(originChatId: chat), id: \.id)
            _ = try rows.insert(TaskOrigin(taskId: chat, daemonId: "d", chatId: 9), id: \.id)
            _ = try rows.insert(makeMachineLink(projectId: project), id: \.id)
            _ = try rows.insert(makeHomeLink(projectId: project), id: \.id)
            return rows.tables
        }
        #expect(covered.count == 19)
    }

    @Test func anExplicitIDIsKeptOnInsert() throws {
        let database = try AppDatabase.inMemory()
        var project = makeProject()
        project.id = 77
        let returned = try database.writer.write { db in try project.inserted(db) }
        #expect(returned.id == 77)
    }

    @Test func storeInsertsReturnTheStoredRow() throws {
        let database = try AppDatabase.inMemory()
        let projectId = try #require(try database.writer.write { db in try makeProject().inserted(db) }.id)

        let chat = try database.insert(makeChat(projectId: projectId))
        let chatId = try #require(chat.id)
        #expect(try stored(Chat.self, in: database) == [chat])

        let run = try database.insert(makeRun(projectId: projectId, taskId: chatId), state: RunEngineState())
        let runId = try #require(run.id)
        #expect(try stored(Run.self, in: database) == [run])

        let step = try database.insert(makeStep(runId: runId))
        #expect(step.id != nil)
        #expect(try stored(RunStep.self, in: database) == [step])

        let agent = try database.insert(makeAgent(projectId: projectId, runId: runId))
        let agentId = try #require(agent.id)
        #expect(try stored(Agent.self, in: database) == [agent])

        let evidence = try database.addEvidence(makeEvidence(runId: runId, agentId: agentId))
        #expect(evidence.id != nil)
        #expect(try stored(Evidence.self, in: database) == [evidence])

        let permission = try database.insert(makePermissionRequest(projectId: projectId, agentId: agentId))
        #expect(permission.id != nil)
        #expect(try stored(PermissionRequest.self, in: database) == [permission])

        let remote = try database.insert(makeRemoteTask(originChatId: chatId))
        #expect(remote.id != nil)
        #expect(try stored(RemoteTaskRef.self, in: database) == [remote])

        let machine = try database.insert(makeMachineLink(projectId: projectId))
        #expect(machine.id != nil)
        #expect(try stored(ProjectMachineLink.self, in: database) == [machine])

        let home = try database.insert(makeHomeLink(projectId: projectId))
        #expect(home.id != nil)
        #expect(try stored(ProjectHomeLink.self, in: database) == [home])
    }

    @Test func aRejectedStoreInsertThrowsAndStoresNothing() throws {
        let database = try AppDatabase.inMemory()
        #expect(throws: DatabaseError.self) { try database.insert(makeChat(projectId: 404)) }
        #expect(throws: DatabaseError.self) { try database.insert(makeStep(runId: 404)) }
        #expect(throws: DatabaseError.self) { try database.insert(makeAgent(projectId: 404, runId: nil)) }
        #expect(throws: DatabaseError.self) { try database.addEvidence(makeEvidence(runId: 404, agentId: nil)) }
        #expect(throws: DatabaseError.self) { try database.insert(makeRemoteTask(originChatId: 404)) }
        #expect(throws: DatabaseError.self) { try database.insert(makeMachineLink(projectId: 404)) }
        #expect(throws: DatabaseError.self) { try database.insert(makeHomeLink(projectId: 404)) }

        #expect(try stored(Chat.self, in: database).isEmpty)
        #expect(try stored(RunStep.self, in: database).isEmpty)
        #expect(try stored(Agent.self, in: database).isEmpty)
        #expect(try stored(Evidence.self, in: database).isEmpty)
        #expect(try stored(RemoteTaskRef.self, in: database).isEmpty)
        #expect(try stored(ProjectMachineLink.self, in: database).isEmpty)
        #expect(try stored(ProjectHomeLink.self, in: database).isEmpty)
    }

    private func stored<Record: FetchableRecord & TableRecord>(_ type: Record.Type, in database: AppDatabase) throws -> [Record] {
        try database.writer.read { db in try Record.fetchAll(db) }
    }

    private func makeProject() -> Project {
        Project(name: "p", path: "/tmp/p", isOpen: true, createdAt: now, lastOpenedAt: now)
    }

    private func makeChat(projectId: Int64) -> Chat {
        Chat(projectId: projectId, title: "Fix", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now)
    }

    private func makeRun(projectId: Int64, taskId: Int64) -> Run {
        Run(projectId: projectId, taskId: taskId, status: .running, startedAt: now)
    }

    private func makeAgent(projectId: Int64, runId: Int64?) -> Agent {
        Agent(projectId: projectId, runId: runId, role: "builder", name: "Builder", status: .idle, createdAt: now, updatedAt: now)
    }

    private func makeStep(runId: Int64) -> RunStep {
        RunStep(runId: runId, stepId: "build", status: .running, startedAt: now)
    }

    private func makePin(runId: Int64, agentId: Int64) -> Pin {
        Pin(runId: runId, agentId: agentId, file: "a.swift", startLine: 1, endLine: 2, title: "t", explanation: "e", createdAt: now, updatedAt: now)
    }

    private func makeEvidence(runId: Int64, agentId: Int64?) -> Evidence {
        Evidence(runId: runId, agentId: agentId, kind: .log, title: "Log", file: "/tmp/log.txt", createdAt: now)
    }

    private func makeRating(projectId: Int64, taskId: Int64) -> RepoRating {
        RepoRating(
            projectId: projectId, taskId: taskId, branch: "main", commit: "abc",
            draft: RepoRatingDraft(categories: [], fixes: [], report: "r", summary: "s"), durationSeconds: 1, createdAt: now
        )
    }

    private func makePermissionRequest(projectId: Int64, agentId: Int64) -> PermissionRequest {
        PermissionRequest(projectId: projectId, agentId: agentId, capability: .gitPush, request: "git push", status: .pending, createdAt: now)
    }

    private func makeRemoteTask(originChatId: Int64) -> RemoteTaskRef {
        RemoteTaskRef(
            destination: "me@mini", daemonId: "d", remoteTaskId: 5, remoteProjectId: 6, projectName: "p", title: "t",
            originChatId: originChatId, createdAt: now
        )
    }

    private func makeMachineLink(projectId: Int64) -> ProjectMachineLink {
        ProjectMachineLink(projectId: projectId, daemonId: "d", memberProjectId: 3, path: "/tmp/p", name: "mini", addedAt: now)
    }

    private func makeHomeLink(projectId: Int64) -> ProjectHomeLink {
        ProjectHomeLink(projectId: projectId, homeDaemonId: "d", homeProjectId: 3, linkedAt: now)
    }
}

private struct SequencedInserts {
    let db: Database
    private(set) var tables: Set<String> = []

    init(db: Database) {
        self.db = db
    }

    mutating func insert<Record: MutablePersistableRecord>(_ record: Record, id: KeyPath<Record, Int64?>) throws -> Int64 {
        let table = Record.databaseTableName
        tables.insert(table)
        let lastUsedID = Int64(tables.count * 100)
        try db.execute(sql: "DELETE FROM sqlite_sequence WHERE name = ?", arguments: [table])
        try db.execute(sql: "INSERT INTO sqlite_sequence (name, seq) VALUES (?, ?)", arguments: [table, lastUsedID])

        #expect(record[keyPath: id] == nil, "\(table)")
        let inserted = try record.inserted(db)
        #expect(inserted[keyPath: id] == lastUsedID + 1, "\(table)")
        #expect(try Int64.fetchAll(db, sql: "SELECT id FROM \(table)") == [lastUsedID + 1], "\(table)")
        return try #require(inserted[keyPath: id])
    }
}
