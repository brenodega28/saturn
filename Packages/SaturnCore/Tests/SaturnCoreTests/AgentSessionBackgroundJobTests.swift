import Darwin
import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct AgentSessionBackgroundJobTests {
    static let sleepJob = LiveBackgroundJob(
        id: "bc69qma8c", kind: .shell, title: "Sleep thirty", command: "sleep 30",
        startedAt: try! Date("2026-12-29T01:43:29.142Z", strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
    )

    @Test func aJobOutlivesTheTurnAndEndsWhenStopped() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        var endedTurns = 0
        harness.runtime.observeTurnEnds { _ in endedTurns += 1 }
        let commander = try makeCommander(harness)

        commander.send("BG-JOB-START")
        try await waitUntil { endedTurns == 1 }
        #expect(commander.isLiveIdle)
        #expect(commander.backgroundJobs == [Self.sleepJob])

        commander.send("BG-JOB-STOP")
        try await waitUntil { endedTurns == 2 }
        #expect(commander.backgroundJobs.isEmpty)
        #expect(commander.agent.processID != nil)
        commander.stop()
    }

    @Test func startingTheSameJobAgainKeepsOneJob() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        var endedTurns = 0
        harness.runtime.observeTurnEnds { _ in endedTurns += 1 }
        let commander = try makeCommander(harness)

        commander.send("BG-JOB-START")
        try await waitUntil { endedTurns == 1 }
        commander.send("BG-JOB-START again")
        try await waitUntil { endedTurns == 2 }
        #expect(commander.backgroundJobs == [Self.sleepJob])
        commander.stop()
    }

    @Test func stoppingTheSessionClearsItsJobs() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)

        commander.send("BG-JOB-START")
        try await waitUntil { commander.backgroundJobs.count == 1 && commander.isLiveIdle }
        commander.stop()
        try await waitUntil { commander.agent.processID == nil }
        #expect(commander.backgroundJobs.isEmpty)
    }

    @Test func aCrashedProcessClearsItsJobs() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)

        commander.send("BG-JOB-START")
        try await waitUntil { commander.backgroundJobs.count == 1 && commander.isLiveIdle }
        let pid = try #require(commander.agent.processID)
        kill(pid, SIGKILL)
        try await waitUntil { commander.agent.processID == nil }
        #expect(commander.backgroundJobs.isEmpty)
    }

    @Test func endingTheLiveProcessClearsItsJobs() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)

        commander.send("BG-JOB-START")
        try await waitUntil { commander.backgroundJobs.count == 1 && commander.isLiveIdle }
        commander.setModel(AgentModel.sonnet.rawValue)
        #expect(commander.agent.processID == nil)
        #expect(commander.backgroundJobs.isEmpty)
    }

    @Test func theDaemonPublishesTheCommandersJobs() async throws {
        let h = try await DaemonHarness.make(mode: "persistent")
        let project = try h.host.database.openProject(at: h.repo.root)
        let chat = try h.host.database.startNewMainChat(projectId: project.id!, reusingEmpty: true, now: .now)
        _ = try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "BG-JOB-START"))
        let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
        let session = try #require(h.host.runtime.session(for: owner))

        try await waitUntil { h.host.live.agent(owner.id).backgroundJobs == [Self.sleepJob] }
        #expect(session.isLiveIdle)

        session.stop()
        try await waitUntil { h.host.live.agent(owner.id).backgroundJobs.isEmpty }
        await h.cleanUp()
    }

    private func makeCommander(_ harness: AgentHarness) throws -> AgentSession {
        let projectId = try #require(harness.project.id)
        let chat = try harness.database.insert(Chat(
            projectId: projectId, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: .now, updatedAt: .now
        ))
        return try harness.runtime.createChatOwner(in: harness.project, taskId: try #require(chat.id))
    }
}
