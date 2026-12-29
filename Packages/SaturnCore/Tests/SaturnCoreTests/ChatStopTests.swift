import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct ChatStoppedAtStorageTests {
    @Test func stoppedAtEncodesAsISO8601AndOldChatsDecodeWithoutIt() throws {
        let stopped = Date(timeIntervalSince1970: 1_798_000_000)
        let chat = Chat(id: 7, projectId: 1, title: "T", body: "", source: .chat, status: .incoming, kind: .task, createdAt: stopped, updatedAt: stopped)
        var withStop = chat
        withStop.stoppedAt = stopped
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(decoding: try encoder.encode(withStop), as: UTF8.self)
        #expect(json.contains(#""stoppedAt":"2026-12-23T04:26:40Z""#))
        #expect(!String(decoding: try encoder.encode(chat), as: UTF8.self).contains("stoppedAt"))
        #expect(withStop.isStopped && !chat.isStopped)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(try decoder.decode(Chat.self, from: Data(json.utf8)).stoppedAt == stopped)
        object["stoppedAt"] = nil
        let old = try decoder.decode(Chat.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(old.stoppedAt == nil)
    }

    @Test func anExistingDatabaseGainsTheStoppedAtColumn() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v46-chat-machine")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, createdAt, lastOpenedAt) VALUES ('P', '/tmp/stop-migration', ?, ?)", arguments: [Date(), Date()])
            try db.execute(
                sql: "INSERT INTO task (projectId, title, body, source, status, createdAt, updatedAt) VALUES (1, 'Old', '', 'chat', 'incoming', ?, ?)",
                arguments: [Date(), Date()]
            )
        }
        let database = try AppDatabase(queue)
        let columns = try database.writer.read { db in try db.columns(in: "task").map(\.name) }
        #expect(columns.contains("stoppedAt"))
        let chat = try #require(try database.task(id: 1))
        #expect(chat.title == "Old" && chat.stoppedAt == nil)
        let at = Date(timeIntervalSince1970: 1_798_000_000)
        #expect(try database.setStopped(chatId: 1, at: at)?.stoppedAt == at)
        #expect(try database.setStopped(chatId: 1, at: nil)?.stoppedAt == nil)
    }
}

@MainActor
@Suite(.serialized) struct ChatStopTests {
    typealias Setup = RunDriverTests.Setup
    let base = ChatSessionTests()

    func liveSessions(_ setup: Setup, _ task: Chat) throws -> [AgentSession] {
        let database = setup.harness.database
        let agents = [try database.chatOwner(taskId: task.id!)].compactMap(\.self) + (try database.workerAgents(taskId: task.id!))
        return agents.compactMap { setup.harness.runtime.session(for: $0) }.filter { $0.isRunning || $0.isQueued }
    }

    @Test func stoppingPausesTheRunAndItsAgentsAndTheNextMessageResumes() async throws {
        let (setup, chat, _) = try await base.makeChat()
        defer { setup.harness.cleanUp() }
        let (task, run) = try await base.startedRun(setup, chat)
        let database = setup.harness.database
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        try await waitUntil { setup.harness.runtime.session(for: pilot)?.isRunning == true }

        let at = Date(timeIntervalSince1970: 1_798_000_000)
        #expect(try await chat.stopTask(try #require(try database.task(id: task.id!)), now: at) == at)

        #expect(try database.run(id: run.id!)?.status == .paused)
        #expect(try database.task(id: task.id!)?.stoppedAt == at)
        try await waitUntil { (try? liveSessions(setup, task))?.isEmpty == true }

        try FileManager.default.removeItem(at: setup.harness.bin.appending(path: "plan-stall"))
        try await chat.send("CHAT carry on", to: try #require(try database.task(id: task.id!)), in: setup.project)

        #expect(try database.task(id: task.id!)?.stoppedAt == nil)
        #expect(try database.run(id: run.id!)?.status == .running)
        try await waitUntil {
            setup.harness.runtime.session(for: pilot)?.transcript.entries.contains { entry in
                if case .user(let text) = entry.content { return text.contains("CHAT carry on") }
                return false
            } == true
        }
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func stoppingAChatWithoutARunStillMarksItStopped() async throws {
        let (setup, chat, _) = try await base.makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { base.messages(setup, task).contains { $0.kind == .agent } }

        let at = try await chat.stopTask(try #require(try setup.harness.database.task(id: task.id!)))
        #expect(try setup.harness.database.task(id: task.id!)?.stoppedAt == at)
        try await waitUntil { (try? liveSessions(setup, task))?.isEmpty == true }

        try await chat.send("CHAT again", to: try #require(try setup.harness.database.task(id: task.id!)), in: setup.project)
        #expect(try setup.harness.database.task(id: task.id!)?.stoppedAt == nil)
    }
}

@MainActor
@Suite(.serialized) struct ChatStopDaemonTests {
    @Test func stopTaskOverTheProtocolReachesTheReplicaAndASendClearsIt() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        try "".write(to: h.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let chat = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Add alpha and beta", body: "Two files, please."))
        let chatID = try #require(chat.id)
        let run = try await client.send(RunCommands.Start(chatID: chatID))
        let runID = try #require(run.id)
        try await waitUntil(timeout: .seconds(30)) { ((try? client.database?.runSteps(runId: runID)) ?? []).contains { $0.stepId == "plan" } }

        let stopped = try await client.send(ChatCommands.StopTask(chatID: chatID))
        try await waitUntil(timeout: .seconds(10)) { (try? client.database?.task(id: chatID))??.stoppedAt != nil }
        let replicated = try #require(try client.database?.task(id: chatID)?.stoppedAt)
        #expect(abs(replicated.timeIntervalSince(stopped.stoppedAt)) < 1)
        try await waitUntil(timeout: .seconds(10)) { (try? client.database?.run(id: runID))??.status == .paused }
        let agents = try #require(try client.database?.agents(inProject: projectID).filter { $0.runId == runID || $0.taskId == chatID })
        try await waitUntil(timeout: .seconds(10)) { agents.allSatisfy { !client.live.agent($0.id).isRunning } }

        try FileManager.default.removeItem(at: h.bin.appending(path: "plan-stall"))
        try await client.send(ChatCommands.Send(chatID: chatID, text: "CHAT carry on"))
        try await waitUntil(timeout: .seconds(10)) { (try? client.database?.task(id: chatID))??.stoppedAt == nil }
        try await waitUntil(timeout: .seconds(10)) { (try? client.database?.run(id: runID))??.status != .paused }

        do {
            _ = try await client.send(ChatCommands.UpdateSpecWorker(chatID: chatID, index: 0, model: "haiku"))
            Issue.record("Expected the edit to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.message == "spec is not open")
        }
        try? await client.send(RunCommands.Cancel(runID: runID))
        await h.cleanUp()
    }
}
