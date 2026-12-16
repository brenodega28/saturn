import Darwin
import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct LiveSessionTests {
    @Test func onlyTheCommanderAndGeneralKeepALiveSession() {
        #expect(AgentKind.commander.keepsLiveSession)
        #expect(AgentKind.general.keepsLiveSession)
        for kind in AgentKind.allCases where kind != .commander && kind != .general {
            #expect(!kind.keepsLiveSession, "\(kind)")
        }
    }

    @Test func theCommanderStaysAliveAfterItsResult() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        harness.runtime.lingerGrace = .milliseconds(60)
        var endedTurns = 0
        harness.runtime.observeTurnEnds { _ in endedTurns += 1 }
        let commander = try makeCommander(harness)

        commander.send("Hello")
        try await waitUntil { endedTurns == 1 }
        #expect(commander.agent.status == .idle)
        #expect(!commander.isRunning && commander.isLiveIdle)
        let pid = try #require(commander.agent.processID)
        #expect(pids(harness) == [pid])
        try await Task.sleep(for: .milliseconds(200))
        #expect(kill(pid, 0) == 0)
        #expect(lingerNotices(commander).isEmpty)

        commander.send("And again")
        try await waitUntil { endedTurns == 2 }
        #expect(commander.agent.processID == pid)
        #expect(pids(harness) == [pid])
        #expect(harness.launches().count == 1)
        #expect(commander.agent.costUSD == 0.02)
        #expect(userTexts(commander) == ["Hello", "And again"])
        commander.stop()
    }

    @Test func aMessageMidTurnGoesStraightToTheProcess() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)

        commander.send("SLOW-CHAT first")
        try await waitUntil { replies(commander).contains("Late output from the slow turn") }
        #expect(commander.isRunning && commander.agent.status == .working)

        commander.send("Then this")
        #expect(commander.queuedTurns.isEmpty)
        try await waitUntil { commander.agent.status == .idle }
        #expect(userTexts(commander) == ["SLOW-CHAT first", "Then this"])
        #expect(harness.launches().count == 1)
        #expect(pids(harness).count == 1)
        commander.stop()
    }

    @Test func anUnpromptedTurnIsRecordedLikeAnyOther() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        var replied: [String] = []
        var statusAtReply: [AgentStatus] = []
        harness.runtime.observeReplies { agent, reply in
            replied.append(reply)
            statusAtReply.append(agent.status)
        }
        var endedTurns = 0
        harness.runtime.observeTurnEnds { _ in endedTurns += 1 }
        try "0.4".write(to: harness.bin.appending(path: "background"), atomically: true, encoding: .utf8)
        let commander = try makeCommander(harness)

        commander.send("Start the build in the background")
        try await waitUntil { endedTurns == 1 }
        #expect(commander.agent.costUSD == 0.01)

        try await waitUntil { endedTurns == 2 }
        #expect(commander.agent.status == .idle)
        #expect(replied == ["Done", "Background task finished"])
        #expect(statusAtReply == [.working, .working])
        #expect(commander.agent.costUSD == 0.02)
        #expect(commander.agent.outputTokens == 10)
        #expect(try usageEntries(harness).count == 2)
        #expect(harness.launches().count == 1)
        commander.stop()
    }

    @Test func stopKillsTheProcessAndTheNextMessageResumes() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        let pid = try #require(commander.agent.processID)
        let sessionID = try #require(commander.agent.sessionId)

        commander.stop()
        #expect(commander.agent.status == .stopped)
        try await waitUntil { kill(pid, 0) != 0 }

        commander.send("Back again")
        try await waitUntil { commander.agent.status == .idle && harness.launches().count == 2 }
        #expect(harness.launches().last?.contains("--resume \(sessionID)") == true)
        #expect(commander.agent.sessionId == sessionID)
        #expect(commander.agent.processID != pid)
        commander.stop()
    }

    @Test func aModelChangeKillsTheProcessAndTheNextMessageResumes() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        let pid = try #require(commander.agent.processID)
        let sessionID = try #require(commander.agent.sessionId)
        let other = commander.agent.model == AgentModel.sonnet.rawValue ? AgentModel.opus.rawValue : AgentModel.sonnet.rawValue

        commander.setModel(other)
        #expect(commander.agent.processID == nil)
        try await waitUntil { kill(pid, 0) != 0 }

        commander.send("Now with the other model")
        try await waitUntil { commander.agent.status == .idle && harness.launches().count == 2 }
        let relaunch = try #require(harness.launches().last)
        #expect(relaunch.contains("--resume \(sessionID)") && relaunch.contains("--model \(other)"))
        commander.stop()
    }

    @Test func restartKillsTheLiveProcess() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        let pid = try #require(commander.agent.processID)

        commander.restart()
        try await waitUntil { kill(pid, 0) != 0 }
        #expect(commander.agent.processID == nil && commander.agent.status == .idle)

        commander.send("Fresh start")
        try await waitUntil { commander.agent.status == .idle && harness.launches().count == 2 }
        #expect(pids(harness).count == 2)
        commander.stop()
    }

    @Test func shutdownEndsAnIdleLiveProcess() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        let pid = try #require(commander.agent.processID)

        await harness.runtime.terminateAllAsync(gracePeriod: .milliseconds(500))
        try await waitUntil { kill(pid, 0) != 0 }
        #expect(commander.agent.status == .idle)
    }

    @Test func aCrashMidTurnRestartsTheTurnWithResume() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        let sessionID = try #require(commander.agent.sessionId)

        commander.send("SLOW-CHAT keep going")
        try await waitUntil { replies(commander).contains("Late output from the slow turn") }
        let pid = try #require(commander.agent.processID)
        kill(pid, SIGKILL)

        try await waitUntil { harness.launches().count == 2 }
        try await waitUntil { commander.agent.status == .idle }
        #expect(notices(commander).contains(.retrying))
        #expect(harness.launches().last?.contains("--resume \(sessionID)") == true)
        #expect(userTexts(commander).last == AgentSession.continuePrompt)
        commander.stop()
    }

    @Test func liveKindsSkipTheQueueWhileCrewStillQueues() async throws {
        let harness = try await AgentHarness.make(mode: "slow")
        defer { harness.cleanUp() }
        var settings = ProjectSettings()
        settings.maxConcurrentAgents = 1
        try harness.database.updateSettings(settings, forProject: try #require(harness.project.id))
        let builder = try await harness.spawn("Dev 1")
        try await waitUntil { builder.isRunning }

        let commander = try makeCommander(harness)
        let general = try makeAgent(harness, kind: .general)
        #expect(!harness.runtime.shouldQueue(commander))
        #expect(!harness.runtime.shouldQueue(general))
        commander.send("Look at the README")
        try await waitUntil { commander.isRunning }
        #expect(!commander.isQueued)
        #expect(harness.runtime.runningCount(inProject: try #require(harness.project.id)) == 1)

        let second = try await harness.spawn("Dev 2")
        try await waitUntil { second.isQueued }
        commander.stop()
        builder.stop()
        second.stop()
    }

    @Test func liveKindsLaunchWithoutAToolsList() throws {
        func arguments(_ kind: AgentKind) -> [String] {
            ClaudeLaunch(
                executable: URL(filePath: "/bin/claude"), worktree: URL(filePath: "/tmp"), session: .new("s"), model: "opus",
                systemPrompt: "p", environment: [:], extraAllowedTools: ["WebFetch"], hooks: .object([:]),
                mode: .supervised, keepsLiveSession: kind.keepsLiveSession
            ).arguments
        }
        for kind in AgentKind.allCases {
            let args = arguments(kind)
            #expect(args.contains("--tools") == !kind.keepsLiveSession, "\(kind)")
            let sources = try #require(args.firstIndex(of: "--setting-sources"))
            #expect(args[sources + 1] == "project")
            #expect(args.contains("--allowedTools") && args.contains("--settings"))
        }
    }

    @Test func aLiveCommanderLaunchOmitsToolsButACrewLaunchKeepsThem() async throws {
        let harness = try await AgentHarness.make(mode: "persistent")
        defer { harness.cleanUp() }
        let commander = try makeCommander(harness)
        commander.send("Hello")
        try await waitUntil { commander.agent.status == .idle }
        try harness.setMode("normal")
        let builder = try await harness.spawn()
        try await waitUntil { builder.agent.status == .idle }

        let launches = harness.launches()
        #expect(launches.count == 2)
        #expect(!launches[0].contains("--tools ") && launches[0].contains("--setting-sources project"))
        #expect(launches[1].contains("--tools Bash,Skill,") && launches[1].contains("--setting-sources project"))
        commander.stop()
    }

    @Test func theCommanderAndGeneralPromptsDoTheWorkThemselves() {
        let prompts = [
            AgentKind.commanderRolePrompt, AgentKind.commanderPrompt, General.prompt, ClaudeLaunch.delegateRule,
            ClaudeLaunch.delegatingSystemPrompt(agentName: "Commander", directory: URL(filePath: "/r"), shellRules: ""),
        ]
        for prompt in prompts {
            #expect(prompt.contains("like Claude Code"))
            #expect(prompt.contains("own judgement"))
            #expect(prompt.contains("background") && prompt.contains("keep the user waiting"))
            let lowered = prompt.lowercased()
            #expect(!lowered.contains("never edit") && !lowered.contains("prefer handing") && !lowered.contains("prefer delegating"))
        }
        #expect(AgentKind.chatOwnerPrompt.contains("You never edit code yourself."))
        #expect(AgentKind.chatOwnerPrompt.contains("For any request that takes more than one small change, draft a spec"))
        #expect(AgentKind.pilot.builtInRole.prompt == AgentKind.chatOwnerPrompt)
        #expect(!RoleMigration.needsSkill(AgentKind.commander.builtInRole))
    }

    private func makeCommander(_ harness: AgentHarness) throws -> AgentSession {
        let projectId = try #require(harness.project.id)
        let chat = try harness.database.insert(Chat(
            projectId: projectId, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: .now, updatedAt: .now
        ))
        let session = try harness.runtime.createChatOwner(in: harness.project, taskId: try #require(chat.id))
        #expect(session.agent.kind == .commander)
        return session
    }

    private func makeAgent(_ harness: AgentHarness, kind: AgentKind) throws -> AgentSession {
        let agent = try harness.database.insert(Agent(
            projectId: try #require(harness.project.id), role: kind.rawValue, name: kind.rawValue.capitalized, status: .idle,
            model: AgentModel.haiku.rawValue, readOnly: true, createdAt: .now, updatedAt: .now
        ))
        return try #require(harness.runtime.session(for: agent))
    }

    private func pids(_ harness: AgentHarness) -> [Int32] {
        ((try? String(contentsOf: harness.bin.appending(path: "pids.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").compactMap { Int32($0) }
    }

    private func usageEntries(_ harness: AgentHarness) throws -> [UsageEntry] {
        try harness.database.writer.read { try UsageEntry.fetchAll($0) }
    }

    private func userTexts(_ session: AgentSession) -> [String] {
        session.transcript.entries.compactMap { entry in
            if case .user(let text) = entry.content { return text }
            return nil
        }
    }

    private func replies(_ session: AgentSession) -> [String] {
        session.transcript.entries.compactMap { entry in
            if case .assistant(let text) = entry.content { return text }
            return nil
        }
    }

    private func notices(_ session: AgentSession) -> [SaturnNotice] {
        session.transcript.entries.compactMap { entry in
            if case .notice(let notice, _) = entry.content { return notice }
            return nil
        }
    }

    private func lingerNotices(_ session: AgentSession) -> [String] {
        session.transcript.entries.compactMap { entry in
            if case .notice(.stopped, let detail?) = entry.content, detail.contains("background tasks") { return detail }
            return nil
        }
    }
}
