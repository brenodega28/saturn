import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct OversightSchedulerTests {
    @MainActor struct Setup {
        let harness: AgentHarness
        let scheduler: OversightScheduler
        let task: Chat
        let run: Run
        let step: RunStep
        let pilot: AgentSession
        let builder: AgentSession

        var taskId: Int64 { task.id! }

        func at(minutes: Double) -> Date {
            step.startedAt.addingTimeInterval(minutes * 60)
        }

        func overseerChecks() -> Int {
            let turns = (try? String(contentsOf: harness.bin.appending(path: "turns.log"), encoding: .utf8)) ?? ""
            return turns.components(separatedBy: OversightPolicy.prefix).count - 1
        }

        func waitForIdlePilot() async throws {
            try await waitUntil(timeout: .seconds(20)) { !pilot.isRunning && !pilot.isQueued && !pilot.isStopping }
        }

        func setOversight(minutes: Int) throws {
            var settings = harness.project.settings
            settings.oversightMinutes = minutes
            try harness.database.updateSettings(settings, forProject: harness.project.id!)
        }

        func update(_ change: (inout Chat) -> Void) throws {
            var task = try #require(try harness.database.task(id: taskId))
            change(&task)
            try harness.database.writer.write { db in try task.update(db) }
        }
    }

    func makeSetup(runStatus: RunStatus = .running, stepStatus: RunStepStatus = .running, hold: RunHold? = nil) async throws -> Setup {
        let harness = try await AgentHarness.make(mode: "persistent")
        let projectId = try #require(harness.project.id)
        let start = Date().addingTimeInterval(-60)
        let task = try harness.database.insert(Chat(
            projectId: projectId, title: "Add refunds", body: "", source: .chat, status: .running, kind: .task, createdAt: start, updatedAt: start
        ))
        let taskId = try #require(task.id)
        let run = try harness.database.insert(Run(
            projectId: projectId, taskId: taskId, currentStep: DeliveryPipeline.buildID, status: runStatus, startedAt: start, title: task.title
        ), state: RunEngineState(hold: hold))
        let step = try harness.database.insert(RunStep(runId: try #require(run.id), stepId: DeliveryPipeline.buildID, status: stepStatus, startedAt: start))
        let pilot = try harness.runtime.createChatOwner(in: harness.project, taskId: taskId)
        #expect(pilot.agent.kind == .pilot)
        let builder = try harness.database.insert(Agent(
            projectId: projectId, runId: run.id, role: "builder", name: "Dev 1", status: .idle, readOnly: true, createdAt: start, updatedAt: start
        ))
        return Setup(
            harness: harness, scheduler: OversightScheduler(runtime: harness.runtime), task: task, run: run, step: step,
            pilot: pilot, builder: try #require(harness.runtime.session(for: builder))
        )
    }

    @Test func theDigestIsSentOnceTheIntervalPassesWhileTheStepIsActive() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }

        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 10)).isEmpty)
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 16)) == [setup.taskId])
        try await waitUntil { setup.overseerChecks() == 1 }
        try await setup.waitForIdlePilot()

        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 25)).isEmpty)
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 31)) == [setup.taskId])
        try await waitUntil { setup.overseerChecks() == 2 }
        setup.pilot.stop()
    }

    @Test func aBusyPilotIsSkippedAndWokenOnceItIsIdleWithoutStacking() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }

        setup.pilot.send("SLOW-CHAT")
        try await waitUntil { setup.pilot.isRunning }
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 16)).isEmpty)
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 17)).isEmpty)
        #expect(setup.pilot.queuedMessages.isEmpty)
        #expect(setup.overseerChecks() == 0)

        setup.pilot.stop()
        try await setup.waitForIdlePilot()
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 18)) == [setup.taskId])
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 19)).isEmpty)
        try await waitUntil { setup.overseerChecks() == 1 }
        try await setup.waitForIdlePilot()
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 20)).isEmpty)
        #expect(setup.overseerChecks() == 1)
        setup.pilot.stop()
    }

    @Test func zeroMinutesTurnsOversightOff() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        try setup.setOversight(minutes: 0)

        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 120)).isEmpty)
        #expect(setup.overseerChecks() == 0)
    }

    @Test func theIntervalComesFromTheProjectSettings() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        try setup.setOversight(minutes: 5)

        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 4)).isEmpty)
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 6)) == [setup.taskId])
        try await waitUntil { setup.overseerChecks() == 1 }
        setup.pilot.stop()
    }

    @Test func aFinishedOrClosedTaskIsNoLongerChecked() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 16)) == [setup.taskId])
        #expect(setup.scheduler.lastWakes[setup.taskId] != nil)
        try await setup.waitForIdlePilot()

        try setup.update { $0.finishedAt = .now; $0.status = .done }
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 60)).isEmpty)
        #expect(setup.scheduler.lastWakes[setup.taskId] == nil)

        try setup.update { $0.finishedAt = nil; $0.status = .running; $0.closedAt = .now; $0.closeReason = .done }
        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 90)).isEmpty)
        setup.pilot.stop()
    }

    @Test func aFinishedRunIsNoLongerChecked() async throws {
        let setup = try await makeSetup(runStatus: .succeeded, stepStatus: .succeeded)
        defer { setup.harness.cleanUp() }

        #expect(await setup.scheduler.sweep(now: setup.at(minutes: 60)).isEmpty)
    }

    @Test func aRunWaitingOnTheUserIsNotCheckedButAPilotHoldIs() async throws {
        let userHold = RunHold(reason: .approval, stepId: DeliveryPipeline.buildID, message: "Approve the work", handledBy: .user)
        let waiting = try await makeSetup(runStatus: .waitingOnYou, stepStatus: .waitingOnYou, hold: userHold)
        #expect(await waiting.scheduler.sweep(now: waiting.at(minutes: 60)).isEmpty)
        waiting.harness.cleanUp()

        let pilotHold = RunHold(reason: .stepFailed, stepId: DeliveryPipeline.buildID, message: "Build failed", handledBy: .pilot)
        let fixing = try await makeSetup(runStatus: .waitingOnYou, stepStatus: .failed, hold: pilotHold)
        defer { fixing.harness.cleanUp() }
        #expect(await fixing.scheduler.sweep(now: fixing.at(minutes: 16)) == [fixing.taskId])
        let digest = fixing.scheduler.digest(run: fixing.run, step: fixing.step, pilot: fixing.pilot.agent, now: fixing.at(minutes: 16))
        #expect(digest.message.contains("Holds:\n- Build failed (step failed, yours to resolve)"))
        fixing.pilot.stop()
    }

    @Test func theDigestShowsSilenceBackgroundWorkQuestionsAndStepAge() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        let driver = AgentRunDriver(runtime: setup.harness.runtime)
        setup.scheduler.driver = driver

        try await driver.ensureServer()
        setup.harness.runtime.lingerGrace = .milliseconds(200)
        try setup.harness.setMode("background-wait")
        try "never".write(to: setup.harness.bin.appending(path: "bg-seconds"), atomically: true, encoding: .utf8)
        defer { killLingering(setup) }
        setup.builder.send("Build it.")
        try await waitUntil(timeout: .seconds(20)) { setup.builder.backgroundJobs.count == 1 && setup.builder.isWaitingOnBackgroundWork }
        let lastOutput = try #require(setup.builder.lastOutputAt)
        let questioner = try setup.harness.database.insert(Agent(
            projectId: setup.harness.project.id!, runId: setup.run.id, role: "checker", name: "QA", status: .idle, readOnly: true,
            createdAt: .now, updatedAt: .now
        ))
        driver.awaitingOwner.insert(questioner.id!)
        _ = try setup.harness.database.createChatRequest(ChatRequest(
            projectId: setup.harness.project.id!, runId: setup.run.id, agentId: setup.pilot.id, kind: .question,
            title: "Pilot asks", body: "Which payment provider?", createdAt: .now
        ))

        let now = lastOutput.addingTimeInterval(12 * 60 + 5)
        let message = setup.scheduler.digest(run: setup.run, step: setup.step, pilot: setup.pilot.agent, now: now).message
        let stepMinutes = OversightPolicy.minutes(from: setup.step.startedAt, to: now)

        #expect(message.hasPrefix("[Overseer check] Saturn’s periodic check of run \(setup.run.id!) “Add refunds”"))
        #expect(message.contains("Step: Build the plan, active \(stepMinutes) min."))
        #expect(message.contains("- Dev 1 (builder): waiting on its background work, silent 12 min, background: “Watch the build” (`tail -f build.log`) running"))
        #expect(message.contains("- QA (checker): waiting for your answer"))
        #expect(message.contains("- QA asked you a question and is waiting for your answer."))
        #expect(message.contains("- Waiting on the user: Pilot asks: Which payment provider?"))
        #expect(message.contains("Holds: none"))
        #expect(!message.contains(setup.pilot.agent.name + " (pilot)"))
    }

    func killLingering(_ setup: Setup) {
        setup.builder.stop()
        let pids = (try? String(contentsOf: setup.harness.bin.appending(path: "linger.pids"), encoding: .utf8)) ?? ""
        for pid in pids.split(separator: "\n").compactMap({ Int32($0) }) { kill(pid, SIGKILL) }
    }

    @Test func thePolicyCountsFromTheLastWakeOrTheStepStart() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(!OversightPolicy.isDue(minutes: 15, lastWake: nil, stepStartedAt: start, now: start.addingTimeInterval(14 * 60)))
        #expect(OversightPolicy.isDue(minutes: 15, lastWake: nil, stepStartedAt: start, now: start.addingTimeInterval(15 * 60)))
        #expect(!OversightPolicy.isDue(minutes: 15, lastWake: start.addingTimeInterval(15 * 60), stepStartedAt: start, now: start.addingTimeInterval(20 * 60)))
        #expect(!OversightPolicy.isDue(minutes: 0, lastWake: nil, stepStartedAt: start, now: start.addingTimeInterval(9_999 * 60)))
    }

    @Test func oldProjectSettingsDecodeWithTheDefaultOversight() throws {
        let decoded = try JSONDecoder().decode(ProjectSettings.self, from: Data(#"{"maxConcurrentAgents":2,"idleCleanupMinutes":5}"#.utf8))
        #expect(decoded.oversightMinutes == 15)
        #expect(ProjectSettings().oversightMinutes == 15)
        var settings = ProjectSettings()
        settings.oversightMinutes = 0
        let encoded = try JSONEncoder().encode(settings)
        #expect(String(decoding: encoded, as: UTF8.self).contains(#""oversightMinutes":0"#))
        #expect(try JSONDecoder().decode(ProjectSettings.self, from: encoded).oversightMinutes == 0)
    }

    @Test func thePilotPromptSaysHowToHandleAnOverseerCheck() {
        let pilot = AgentKind.pilotPrompt
        #expect(pilot.contains("`[Overseer check]`"))
        #expect(pilot.contains("nudge silent or stuck agents with `\(HandoffTool.messageAgent.qualifiedName)`"))
        #expect(pilot.contains("If everything is healthy, end your turn with one short line and don't message anyone."))
    }
}
