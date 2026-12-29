import Foundation
import Testing
@testable import SaturnCore

@Suite struct LiveStateCompatibilityTests {
    static let olderDaemonLiveMessage = """
    {"live":{"_0":{"usageRevision":0,"agents":[226,{"isRunning":false,"canResume":true,"setupFailed":false,"isSettingUp":false,\
    "isQueued":false,"isStopping":false,"isUpdatingMemory":false,"queuedMessages":["later"]}],"startedAt":"2026-12-10T14:52:16Z",\
    "mcpReady":true,"drivingRunIDs":[7],"waitingForCapacity":[],"environment":{"providerReady":true,"hostName":"mac",\
    "homeDirectory":"/Users/me","dataDirectory":"/Users/me/Saturn","processEnvironment":{},"claudePath":"/usr/local/bin/claude"}}}}
    """

    @Test func liveStateFromADaemonBuiltBeforeQueuedMessageIdsStillDecodes() throws {
        let message = try ProtocolMessage.decode(Data(Self.olderDaemonLiveMessage.utf8))
        guard case .live(let live) = message else {
            Issue.record("Expected a live message, got \(message)")
            return
        }
        let agent = live.agent(226)
        #expect(agent.canResume)
        #expect(agent.queuedMessages == ["later"])
        #expect(agent.queuedMessageIds.isEmpty)
        #expect(live.drivingRunIDs == [7])
        #expect(live.mcpReady)
        #expect(live.environment.claudePath == "/usr/local/bin/claude")
    }

    @Test func liveStateFromADaemonBuiltBeforeBackgroundJobsStillDecodes() throws {
        let message = try ProtocolMessage.decode(Data(Self.olderDaemonLiveMessage.utf8))
        guard case .live(let live) = message else {
            Issue.record("Expected a live message, got \(message)")
            return
        }
        #expect(live.agent(226).backgroundJobs.isEmpty)
    }

    @Test func backgroundJobsUseTheWireShapeTheClientsRead() throws {
        var agent = LiveAgent()
        agent.backgroundJobs = [LiveBackgroundJob(
            id: "bc69qma8c", kind: .monitor, title: "Tick", command: nil, startedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )]
        var live = LiveState()
        live.agents = [5: agent]
        let json = String(decoding: try ProtocolMessage.encode(.live(live)), as: UTF8.self)
        #expect(json.contains(#""backgroundJobs":[{"#))
        #expect(json.contains(#""kind":"monitor""#))
        #expect(json.contains(#""startedAt":"2027-01-15T08:00:00Z""#))
    }

    @Test func liveAgentWithNoFieldsDecodesToDefaults() throws {
        let agent = try JSONDecoder().decode(LiveAgent.self, from: Data("{}".utf8))
        #expect(agent == LiveAgent())
    }

    @Test func liveStateWithNoFieldsDecodesToDefaults() throws {
        let live = try ProtocolMessage.decoder.decode(LiveState.self, from: Data("{}".utf8))
        #expect(live.agents.isEmpty)
        #expect(live.usageRevision == 0)
        #expect(!live.mcpReady)
    }

    @Test func liveStateRoundTripsEveryField() throws {
        var agent = LiveAgent()
        agent.isRunning = true
        agent.queuedMessages = ["a"]
        agent.queuedMessageIds = [3]
        agent.lastOutputAt = Date(timeIntervalSince1970: 1_800_000_000)
        agent.backgroundJobs = [LiveBackgroundJob(
            id: "b1", kind: .shell, title: "Sleep", command: "sleep 30", startedAt: Date(timeIntervalSince1970: 1_800_000_050)
        )]
        var live = LiveState()
        live.agents = [5: agent]
        live.drivingRunIDs = [1]
        live.waitingForCapacity = [2]
        live.providerLimits = ["claude": Date(timeIntervalSince1970: 1_800_000_100)]
        live.usageRevision = 4
        live.mcpReady = true
        live.startedAt = Date(timeIntervalSince1970: 1_800_000_200)
        let data = try ProtocolMessage.encode(.live(live))
        guard case .live(let decoded) = try ProtocolMessage.decode(data) else {
            Issue.record("Expected a live message")
            return
        }
        #expect(decoded == live)
    }
}
