import Foundation
import Testing
@testable import SaturnCore

@Suite struct PlanLimitGuardTests {
    static let reset = UsageReportTests.date("2026-12-14T09:00:00Z")

    static func limits(session: Double? = nil, week: Double? = nil, agy remaining: Double? = nil, resetsAt: Date? = reset) -> PlanLimits {
        PlanLimits(
            claude: PlanLimits.Claude(
                session: session.map { PlanLimits.Window(utilization: $0, resetsAt: resetsAt) },
                week: week.map { PlanLimits.Window(utilization: $0, resetsAt: resetsAt) }
            ),
            antigravity: remaining.map { AntigravityLimits(quotas: [
                AntigravityQuota(group: "Gemini Models", window: .fiveHour, remaining: 90, resetsAt: resetsAt),
                AntigravityQuota(group: "Gemini Models", window: .weekly, remaining: $0, resetsAt: resetsAt),
                AntigravityQuota(group: "Claude Models", window: .fiveHour, remaining: 80, resetsAt: resetsAt),
            ]) },
            updatedAt: reset
        )
    }

    @Test func tripsClaudeWindowsAtOrAboveTheThreshold() {
        let guards = PlanLimitGuard.tripped(limits: Self.limits(session: 40, week: 91), threshold: 0.9)
        #expect(guards == [PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: Self.reset)])
        #expect(PlanLimitGuard.tripped(limits: Self.limits(session: 90), threshold: 0.9).map(\.window) == ["session"])
        #expect(PlanLimitGuard.tripped(limits: Self.limits(session: 89.9), threshold: 0.9).isEmpty)
    }

    @Test func antigravityTripsPerQuotaGroupFromRemaining() {
        let guards = PlanLimitGuard.tripped(limits: Self.limits(session: 10, agy: 8), threshold: 0.9)
        #expect(guards.count == 1)
        #expect(guards.first?.provider == .antigravity)
        #expect(guards.first?.window == "Gemini Models")
        #expect(abs((guards.first?.utilization ?? 0) - 0.92) < 0.0001)
        #expect(PlanLimitGuard.tripped(limits: Self.limits(agy: 30), threshold: 0.9).isEmpty)
    }

    @Test func noWindowNeverTrips() {
        let empty = PlanLimits(claude: PlanLimits.Claude(needsSignIn: true), antigravity: .notInstalledLimits, updatedAt: Self.reset)
        #expect(PlanLimitGuard.tripped(limits: empty, threshold: 0.5).isEmpty)
    }

    @Test func clearsAtResetOrBelowThreshold() {
        let tripped = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.95, resetsAt: Self.reset)
        #expect(!tripped.isCleared(now: Self.reset.addingTimeInterval(-1), threshold: 0.9))
        #expect(tripped.isCleared(now: Self.reset, threshold: 0.9))
        #expect(tripped.isCleared(now: .distantPast, threshold: 0.96))
    }

    @Test func sameWindowToleratesResetJitter() {
        let a = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: Self.reset)
        let jittered = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.93, resetsAt: Self.reset.addingTimeInterval(2))
        let nextWeek = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: Self.reset.addingTimeInterval(7 * 86400))
        #expect(a.isSameWindow(as: jittered))
        #expect(!a.isSameWindow(as: nextWeek))
    }

    @Test func providerForModel() {
        #expect(AgentProvider.forModel("agy:gemini-4-neon-medium") == .antigravity)
        #expect(AgentProvider.forModel("sonnet") == .claude)
        #expect(AgentProvider.forModel("claude-opus-5-5") == .claude)
        #expect(AgentProvider.forModel("gemini-4") == .claude)
    }

    @Test func thresholdIsClamped() {
        #expect(PlanLimitGuard.clampThreshold(0.2) == 0.5)
        #expect(PlanLimitGuard.clampThreshold(1.5) == 0.99)
        #expect(PlanLimitGuard.clampThreshold(.nan) == 0.9)
        #expect(DaemonSettings().effectivePlanLimitThreshold == 0.9)
        #expect(DaemonSettings(planLimitThreshold: 0.7).effectivePlanLimitThreshold == 0.7)
    }

    @Test func encodesTheWireShape() throws {
        let limit = PlanLimitGuard(provider: .antigravity, window: "Gemini Models", utilization: 0.92, resetsAt: Self.reset)
        let event = try ProtocolMessage.encode(.event(.planLimitChanged(guards: [limit])))
        let json = try #require(try JSONSerialization.jsonObject(with: event) as? [String: Any])
        let payload = try #require(((json["event"] as? [String: Any])?["_0"] as? [String: Any])?["planLimit.changed"] as? [String: Any])
        let first = try #require((payload["guards"] as? [[String: Any]])?.first)
        #expect(first["provider"] as? String == "antigravity")
        #expect(first["window"] as? String == "Gemini Models")
        #expect(first["utilization"] as? Double == 0.92)
        #expect(first["resetsAt"] as? String == "2026-12-14T09:00:00Z")
        guard case .event(.planLimitChanged(let decoded)) = try ProtocolMessage.decode(event) else {
            Issue.record("did not round-trip")
            return
        }
        #expect(decoded == [limit])
    }

    @Test func noticesReadNaturally() {
        let limit = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.912, resetsAt: Self.reset)
        let utc = TimeZone(identifier: "UTC")!
        #expect(PlanLimitNotice.paused(limit, timeZone: utc) == "Paused: Claude weekly limit at 91% — resumes Dec 14, 09:00")
        #expect(PlanLimitNotice.resumed(limit) == "Resumed: Claude weekly limit is back under the limit.")
    }
}

@MainActor
@Suite struct PlanLimitPollerGuardTests {
    @Test func defaultIntervalsAreSixtyAndThirtySeconds() {
        #expect(PlanLimitsPoller.interval == .seconds(60))
        #expect(PlanLimitsPoller.busyInterval == .seconds(30))
    }

    @Test func pollsEveryMinuteWhileAnyWindowIsBusy() async {
        var week = 80.0
        let poller = PlanLimitsPoller(
            claude: { PlanLimits.Claude(week: PlanLimits.Window(utilization: week)) },
            antigravity: { .notInstalledLimits }
        )
        _ = await poller.refresh()
        #expect(poller.pollInterval == .seconds(30))
        week = 20
        _ = await poller.refresh()
        #expect(poller.pollInterval == .seconds(60))
    }

    @Test func publishesGuardsAndClearsThemAtReset() async {
        var now = UsageReportTests.date("2026-12-13T12:00:00Z")
        var changes: [[PlanLimitGuard]] = []
        let poller = PlanLimitsPoller(
            claude: { PlanLimits.Claude(week: PlanLimits.Window(utilization: 93, resetsAt: PlanLimitGuardTests.reset)) },
            antigravity: { .notInstalledLimits },
            clock: { now }
        )
        poller.onGuardsChange = { changes.append($0) }
        _ = await poller.refresh()
        #expect(poller.guards.map(\.window) == ["week"])
        #expect(poller.delayUntilNextCheck == .seconds(30))
        poller.threshold = 0.95
        #expect(poller.guards.isEmpty)
        poller.threshold = 0.9
        now = PlanLimitGuardTests.reset
        poller.updateGuards()
        #expect(poller.guards.isEmpty)
        #expect(changes.map(\.count) == [1, 0, 1, 0])
    }

    @Test func theFirstReadingIsPublishedEvenWhenNothingTrips() async {
        var changes: [[PlanLimitGuard]] = []
        let poller = PlanLimitsPoller(
            claude: { PlanLimits.Claude(week: PlanLimits.Window(utilization: 20)) },
            antigravity: { .notInstalledLimits }
        )
        poller.onGuardsChange = { changes.append($0) }
        poller.threshold = 0.8
        #expect(changes.isEmpty)
        _ = await poller.refresh()
        _ = await poller.refresh()
        #expect(changes == [[]])
    }
}

@MainActor
@Suite(.serialized) struct PlanLimitHoldTests {
    typealias H = WorkflowHarness
    static let week = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: PlanLimitGuardTests.reset)
    static let gemini = PlanLimitGuard(provider: .antigravity, window: "Gemini Models", utilization: 0.92, resetsAt: PlanLimitGuardTests.reset)

    func saveModel(_ model: String, on chat: Chat, _ h: H) throws -> Chat {
        var updated = chat
        updated.chatModel = model
        try save(updated, h)
        return try reload(chat, h)
    }

    func reload(_ chat: Chat, _ h: H) throws -> Chat {
        let id = try #require(chat.id)
        return try #require(try h.database.task(id: id))
    }

    func save(_ chat: Chat, _ h: H) throws {
        try h.database.writer.write { db in try chat.update(db) }
    }

    func notes(_ h: H, _ id: Int64) throws -> [String] {
        try h.database.chatMessages(taskId: try h.run(id).taskId).filter { $0.kind == .note }.map(\.text)
    }

    @Test func holdsBeforeTheNextStepAndAutoResumesWhenTheGuardClears() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.week])
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", H.done())

        let id = try await h.start(H.buildersOnly)
        let hold = try #require(try h.hold(id))
        #expect(hold.reason == .planLimit)
        #expect(hold.planLimit == Self.week)
        #expect(hold.message.hasPrefix("Paused: Claude weekly limit at 91% — resumes Dec 14"))
        #expect(try h.run(id).status == .waitingOnYou)
        #expect(h.driver.calledSteps.isEmpty)
        #expect(try h.database.openChatRequests(projectId: try #require(h.project.id)).map(\.kind) == [.planLimit])

        h.engine.updatePlanLimitGuards([])
        await h.settle(id)
        #expect(try h.hold(id)?.reason == .approval)
        #expect(h.driver.calledSteps == ["plan", "build"])
        #expect(try notes(h, id).contains("Resumed: Claude weekly limit is back under the limit."))
    }

    @Test func anInFlightStepFinishesBeforeTheRunPauses() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let gate = ReplyGate()
        h.driver.script("plan", .gated(gate))
        h.driver.script("build", H.done())
        var turns = RunTurns(running: 1)
        h.engine.runTurns = { _ in turns }

        let id = try h.startWithoutWaiting(H.buildersOnly)
        try await waitUntil { h.driver.calledSteps == ["plan"] }
        h.engine.updatePlanLimitGuards([Self.week])
        #expect(try h.hold(id) == nil)

        turns = RunTurns(running: 0, heldQueued: 1)
        h.engine.evaluatePlanLimitHolds()
        #expect(try h.hold(id)?.reason == .planLimit)
        #expect(h.engine.isDriving(runID: id))

        turns = RunTurns(running: 1)
        h.engine.updatePlanLimitGuards([])
        #expect(try h.hold(id) == nil)
        gate.open(.plan(H.plan))
        await h.settle(id)
        #expect(h.driver.calledSteps == ["plan", "build"])
        #expect(try h.hold(id)?.reason == .approval)
        #expect(try h.steps(id).filter { $0.stepId == "plan" }.count == 1)
    }

    @Test func resumeAnywayOverridesUntilANewWindowTrips() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.week])
        h.driver.script("plan", .result(.plan(H.plan)))
        let gate = ReplyGate()
        h.driver.script("build", .gated(gate))

        let id = try await h.start(H.reviewOnly)
        try h.engine.resolveHold(try h.run(id), action: .continue)
        try await waitUntil { h.driver.calledSteps == ["plan", "build"] }
        #expect(try h.database.engineState(runId: id).planLimitOverrides == [Self.week])
        #expect(try h.hold(id) == nil)

        var nextWeek = Self.week
        nextWeek.resetsAt = PlanLimitGuardTests.reset.addingTimeInterval(7 * 86400)
        h.engine.updatePlanLimitGuards([nextWeek])
        gate.open(.done("Built it"))
        await h.settle(id)
        #expect(try h.hold(id)?.reason == .planLimit)
        #expect(try h.hold(id)?.planLimit == nextWeek)
    }

    @Test func aHoldWhoseWindowResetWhileTheDaemonWasDownResumesAtStartup() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.week])
        let id = try await h.start(H.buildersOnly)
        #expect(try h.hold(id)?.reason == .planLimit)

        let early = RunEngine(database: h.database, driver: ScriptedRunDriver(), clock: { PlanLimitGuardTests.reset.addingTimeInterval(-60) })
        try early.recover()
        early.releaseExpiredPlanLimitHolds()
        #expect(try h.hold(id)?.reason == .planLimit)

        let driver = ScriptedRunDriver()
        driver.script("plan", .result(.plan(H.plan)))
        driver.script("build", H.done())
        let restarted = RunEngine(database: h.database, driver: driver, clock: { PlanLimitGuardTests.reset.addingTimeInterval(3600) })
        try restarted.recover()
        restarted.releaseExpiredPlanLimitHolds()
        await restarted.waitUntilIdle(runID: id)
        #expect(driver.calledSteps == ["plan", "build"])
        #expect(try h.hold(id)?.reason == .approval)
        #expect(try notes(h, id).contains("Resumed: Claude weekly limit is back under the limit."))
    }

    @Test func failTheHeldRun() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.week])
        let id = try await h.start(H.buildersOnly)
        try h.engine.resolveHold(try h.run(id), action: .fail)
        #expect(try h.run(id).status == .failed)
    }

    @Test func failoverKeepsTheRunGoingAndOffPauses() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.planLimitFailover = { $0 == .claude }
        h.engine.updatePlanLimitGuards([Self.week])
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", H.done())

        let second = try await h.start(H.buildersOnly)
        #expect(try h.hold(second)?.reason == .approval)
        #expect(h.driver.calledSteps == ["plan", "build"])
        let crew = try h.database.insert(Agent(
            projectId: try #require(h.project.id), runId: second, role: "builder", name: "Dev 2", status: .working, createdAt: .now, updatedAt: .now
        ))
        #expect(h.engine.planLimitDecision(for: crew) == .failover)
        #expect(try notes(h, second).contains { $0.contains("switched the remaining steps to Antigravity") })

        h.engine.planLimitFailover = { _ in false }
        #expect(h.engine.planLimitDecision(for: crew) == .hold)
    }

    @Test func antigravityQuotaHoldsOnlyAntigravityRuns() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.gemini])
        h.driver.script("plan", .result(.plan(H.plan)), .result(.plan(H.plan)))
        h.driver.script("build", H.done(), H.done())

        let claudeRun = try await h.start(H.buildersOnly)
        #expect(try h.hold(claudeRun)?.reason == .approval)

        let agyTask = try saveModel("agy:gemini-4-neon-medium", on: try h.makeTask(title: "Gemini task"), h)
        let agyRun = try #require(try h.engine.start(task: agyTask, project: h.project, crew: H.buildersOnly).id)
        await h.settle(agyRun)
        #expect(try h.hold(agyRun)?.reason == .planLimit)
        #expect(try h.hold(agyRun)?.message.hasPrefix("Paused: Antigravity Gemini Models quota at 92%") == true)
    }

    @Test func commanderGeneralAndMergerAreNeverHeld() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.updatePlanLimitGuards([Self.week])
        let id = try await h.start(H.buildersOnly)
        let projectId = try #require(h.project.id)
        let taskId = try h.run(id).taskId
        for role in ["commander", "general", "merger"] {
            let agent = try h.database.insert(Agent(projectId: projectId, role: role, name: role, status: .idle, taskId: taskId, createdAt: .now, updatedAt: .now))
            #expect(h.engine.planLimitDecision(for: agent) == .allow)
        }
        let pilot = try h.database.insert(Agent(projectId: projectId, role: "pilot", name: "Pilot", status: .idle, taskId: taskId, createdAt: .now, updatedAt: .now))
        #expect(h.engine.planLimitDecision(for: pilot) == .hold)
    }

    @Test func taskProvidersFollowFirstUse() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let fresh = try h.makeTask()
        #expect(fresh.providers.isEmpty)
        let task = try saveModel("opus", on: fresh, h)
        #expect(task.providers == ["claude"])
        let id = try #require(try h.engine.start(task: task, project: h.project, crew: H.buildersOnly).id)
        await h.settle(id)
        _ = try h.database.insert(Agent(
            projectId: try #require(h.project.id), runId: id, role: "builder", name: "Dev 1", status: .working, model: "agy:gemini-4-neon-medium",
            createdAt: .now, updatedAt: .now
        ))
        #expect(try h.task(of: id).providers == ["claude", "antigravity"])

        try save(task, h)
        #expect(try h.task(of: id).providers == ["claude", "antigravity"])
        #expect(try h.task(of: id).agentProviders == [.claude, .antigravity])
    }
}

@MainActor
@Suite(.serialized) struct PlanLimitDaemonTests {
    @Test func thresholdPersistsAndGuardsReachClients() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()

        let environment = try await client.send(SettingsCommands.SetPlanLimitThreshold(threshold: 0.3))
        #expect(environment.planLimitThreshold == 0.5)
        #expect(DaemonFiles.loadSettings(paths: h.paths)?.planLimitThreshold == 0.5)
        #expect(h.host.planLimits.threshold == 0.5)

        h.host.updatePlanLimitGuards([PlanLimitHoldTests.week])
        try await waitUntil { client.live.planLimitGuards == [PlanLimitHoldTests.week] }
        #expect(client.live.environment.planLimitThreshold == 0.5)
        client.stop()
        await h.cleanUp()
    }

    func heldRun(_ h: DaemonHarness, _ client: DaemonClient, by guardrail: PlanLimitGuard) async throws -> Int64 {
        try await h.installLegacyWorkflows()
        h.host.updatePlanLimitGuards([guardrail])
        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let chat = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Add alpha", body: "One file."))
        let chatID = try #require(chat.id)
        let run = try await client.send(RunCommands.Start(chatID: chatID))
        let runID = try #require(run.id)
        try await waitUntil { state(client, runID)?.hold?.reason == .planLimit }
        #expect(state(client, runID)?.hold?.planLimit == guardrail)
        return runID
    }

    func state(_ client: DaemonClient, _ runID: Int64) -> RunEngineState? {
        try? client.database?.engineState(runId: runID)
    }

    @Test func resolveHoldOverTheProtocolFailsAHeldRun() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        let runID = try await heldRun(h, client, by: PlanLimitHoldTests.week)

        try await client.send(RunCommands.ResolveHold(runID: runID, action: .fail, requestID: state(client, runID)?.hold?.requestId))
        try await waitUntil { (try? client.database?.run(id: runID))?.status == .failed }
        #expect(state(client, runID)?.hold == nil)
        client.stop()
        await h.cleanUp()
    }

    @Test func resolveHoldContinueOverTheProtocolResumesAnyway() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        let runID = try await heldRun(h, client, by: PlanLimitHoldTests.week)

        let command = RunCommands.ResolveHold(runID: runID, action: .continue, requestID: state(client, runID)?.hold?.requestId)
        let wire = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        #expect(wire["runID"] as? Int64 == runID && wire["action"] as? String == "continue" && wire["runId"] == nil)
        try await client.send(command)
        try await waitUntil { state(client, runID)?.planLimitOverrides == [PlanLimitHoldTests.week] }
        #expect(state(client, runID)?.hold?.reason != .planLimit)
        #expect(try client.database?.run(id: runID)?.status != .failed)
        client.stop()
        await h.cleanUp()
    }

    @Test func aRestartedDaemonResumesAHoldWhoseWindowResetWhileItWasDown() async throws {
        var h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        let lapsed = PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: .now.addingTimeInterval(-60))
        let runID = try await heldRun(h, client, by: lapsed)
        client.stop()

        h = try await h.restarted()
        let database = h.host.database
        try await waitUntil { (try? database.engineState(runId: runID))?.hold?.reason != .planLimit }
        let run = try database.run(id: runID)
        let taskId = try #require(run?.taskId)
        #expect(try database.chatMessages(taskId: taskId).contains { $0.text == "Resumed: Claude weekly limit is back under the limit." })
        await h.cleanUp()
    }

    @Test func resolveHoldAcceptsRunIdFromClients() throws {
        let json = Data(#"{"runId": 7, "action": "continue", "requestID": 3}"#.utf8)
        let command = try JSONDecoder().decode(RunCommands.ResolveHold.self, from: json)
        #expect(command.runID == 7 && command.action == "continue" && command.requestID == 3)
        let encoded = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        #expect(encoded["runID"] as? Int == 7)
    }
}
