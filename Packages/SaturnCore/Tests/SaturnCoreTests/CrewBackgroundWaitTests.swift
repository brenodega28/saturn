import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct CrewBackgroundWaitTests {
    @MainActor struct Crew {
        let pilotRun: QuestionRelayTests.PilotRun
        let checker: AgentSession

        var harness: AgentHarness { pilotRun.harness }
        var driver: AgentRunDriver { pilotRun.driver }

        func file(_ name: String) -> String {
            (try? String(contentsOf: harness.bin.appending(path: name), encoding: .utf8)) ?? ""
        }

        func transcript() -> String {
            (try? String(contentsOf: harness.runtime.paths.transcript(checker.id), encoding: .utf8)) ?? ""
        }

        func write(_ text: String, to name: String) throws {
            try text.write(to: harness.bin.appending(path: name), atomically: true, encoding: .utf8)
        }

        func cleanUp() {
            for pid in file("linger.pids").split(separator: "\n").compactMap({ Int32($0) }) { kill(pid, SIGKILL) }
            harness.cleanUp()
        }
    }

    func makeCrew() async throws -> Crew {
        let pilotRun = try await QuestionRelayTests().makePilotRun()
        try await pilotRun.driver.ensureServer()
        let runtime = pilotRun.harness.runtime
        runtime.lingerGrace = .milliseconds(200)
        let agent = try pilotRun.database.insert(Agent(
            projectId: pilotRun.harness.project.id!, runId: pilotRun.run.id!, role: "checker", name: "QA", status: .idle,
            readOnly: true, createdAt: .now, updatedAt: .now
        ))
        let crew = Crew(pilotRun: pilotRun, checker: try #require(runtime.session(for: agent)))
        try crew.write("background-wait", to: "mode")
        return crew
    }

    func verdict(_ crew: Crew) async throws -> Task<Void, Error> {
        crew.checker.send("Check the build.")
        let follow = Task { try await crew.driver.follow(crew.checker, expected: .verdict) }
        try await waitUntil(timeout: .seconds(60)) { crew.driver.verdicts[crew.checker.id]?.summary == "Checked after the background work" }
        return follow
    }

    @Test func aStatusOnlyQuestionAndBackgroundWorkResumeTheAgentWithoutTheUser() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        try crew.write("Status: the build runs in the background, no action needed.", to: "ask")
        try crew.write("3", to: "bg-seconds")

        let follow = try await verdict(crew)
        try await follow.value

        let transcript = crew.transcript()
        #expect(crew.file("mcp.log").contains("no answer needed"))
        #expect(!crew.driver.awaitingOwner.contains(crew.checker.id))
        #expect(!crew.pilotRun.chatTranscript().contains("Questions from your run’s agents"))
        #expect(try crew.pilotRun.questionItems().isEmpty)
        #expect(transcript.contains("so Saturn kept your session open until it finished"))
        #expect(transcript.contains("“Watch the build” (`tail -f build.log`): completed — Build watch finished"))
        #expect(transcript.contains("Build succeeded"))
        #expect(transcript.contains("Its background work ended or ran out of time, so Saturn resumed it."))
        #expect(!transcript.contains("so Saturn ended them"))
        #expect(!transcript.contains("You ended your turn without calling"))
        #expect(!crew.checker.isWaitingOnBackgroundWork)
    }

    @Test func theAgentResumesAtTheWaitCapWithWhatIsStillRunning() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        try crew.write("never", to: "bg-seconds")
        crew.harness.runtime.backgroundWorkWaitCap = .seconds(1)

        let follow = try await verdict(crew)
        try await follow.value

        let transcript = crew.transcript()
        #expect(transcript.contains("Saturn waited 1 s for it, then stopped what was still running"))
        #expect(transcript.contains("- “Watch the build” (`tail -f build.log`): still running"))
        #expect(!transcript.contains("You ended your turn without calling"))
    }

    @Test func theDriverCountsTheWaitAsBusyAndNudgesOnceTheResumedTurnEndsWithoutAHandoff() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        try crew.write("3", to: "bg-seconds")
        try crew.write("", to: "no-handoff")

        crew.checker.send("Check the build.")
        let follow = Task { try await crew.driver.follow(crew.checker, expected: .verdict) }
        try await waitUntil(timeout: .seconds(30)) { crew.checker.isWaitingOnBackgroundWork }
        try await Task.sleep(for: .milliseconds(300))
        #expect(crew.checker.isWaitingOnBackgroundWork)
        #expect(!crew.transcript().contains("You ended your turn without calling"))

        await #expect(throws: RunDriverError.missingHandoff(agent: "QA", tool: HandoffTool.submitVerdict.qualifiedName)) { try await follow.value }
        let transcript = crew.transcript()
        #expect(transcript.contains("so Saturn kept your session open until it finished"))
        #expect(transcript.components(separatedBy: "You ended your turn without calling").count == 2)
    }

    @Test func aCrewAgentThatAlreadyHandedOffStillHasItsBackgroundWorkEnded() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        try crew.write("never", to: "bg-seconds")
        _ = try await crew.driver.receive(.verdict(Verdict(outcome: "passed", summary: "Done early")), from: crew.checker.id)

        crew.checker.send("Check the build.")
        try await waitUntil(timeout: .seconds(30)) { crew.transcript().contains("so Saturn ended them") }
        try await waitUntil { !crew.checker.isRunning }
        #expect(!crew.transcript().contains("kept your session open"))
        #expect(crew.checker.queuedTurns.isEmpty)
    }

    @Test func aNonCrewSessionStillHasItsBackgroundWorkEnded() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        try crew.write("never", to: "bg-seconds")
        let chat = try #require(crew.harness.runtime.session(for: crew.pilotRun.builders[1]))
        crew.harness.runtime.waitsOnBackgroundWork = { _ in false }
        let transcript = { (try? String(contentsOf: crew.harness.runtime.paths.transcript(chat.id), encoding: .utf8)) ?? "" }

        chat.send("Watch the build.")
        try await waitUntil(timeout: .seconds(30)) { transcript().contains("so Saturn ended them") }
        #expect(!chat.isWaitingOnBackgroundWork)
    }

    @Test func onlyCrewAgentsWithoutAHandoffWaitOnBackgroundWork() async throws {
        let crew = try await makeCrew()
        defer { crew.cleanUp() }
        let driver = crew.driver

        #expect(driver.waitsOnBackgroundWork(crew.checker.agent))
        #expect(driver.waitsOnBackgroundWork(crew.pilotRun.builders[0]))
        #expect(!driver.waitsOnBackgroundWork(crew.pilotRun.owner))
        var outsideRun = crew.pilotRun.builders[0]
        outsideRun.runId = nil
        #expect(!driver.waitsOnBackgroundWork(outsideRun))

        _ = try await driver.receive(.verdict(Verdict(outcome: "passed", summary: "Fine")), from: crew.checker.id)
        _ = try await driver.receive(.result("Built"), from: crew.pilotRun.builders[0].id!)
        #expect(!driver.waitsOnBackgroundWork(crew.checker.agent))
        #expect(!driver.waitsOnBackgroundWork(crew.pilotRun.builders[0]))
    }

    @Test func anUnansweredCrewQuestionRemindsThePilotOnce() async throws {
        let setup = try await QuestionRelayTests().makePilotRun()
        defer { setup.harness.cleanUp() }
        setup.driver.questionReminderDelay = .milliseconds(200)

        _ = try await setup.driver.receive(.question("Which database should the tests use?"), from: setup.builders[0].id!)
        try await waitUntil { setup.chatTranscript().contains("Questions from your run’s agents") }
        try await waitUntil(timeout: .seconds(5)) { setup.chatTranscript().contains("Reminder from Saturn (not the user)") }
        try await Task.sleep(for: .milliseconds(600))

        let transcript = setup.chatTranscript()
        #expect(transcript.components(separatedBy: "Reminder from Saturn (not the user)").count == 2)
        #expect(transcript.contains("Dev 1 asked you this 0 s ago and is still waiting for your answer"))
        #expect(transcript.contains("Which database should the tests use?"))
    }

    @Test func anAnsweredCrewQuestionDoesNotRemindThePilot() async throws {
        let setup = try await QuestionRelayTests().makePilotRun()
        defer { setup.harness.cleanUp() }
        setup.driver.questionReminderDelay = .milliseconds(300)

        _ = try await setup.driver.receive(.question("Which database should the tests use?"), from: setup.builders[0].id!)
        _ = try await setup.driver.receive(.agentMessage(agent: "Dev 1", message: "Use SQLite."), from: setup.owner.id!)
        try await Task.sleep(for: .milliseconds(700))

        #expect(!setup.chatTranscript().contains("Reminder from Saturn"))
    }

    @Test func aStatusOnlyCrewQuestionIsAnsweredAtOnce() async throws {
        let setup = try await QuestionRelayTests().makePilotRun()
        defer { setup.harness.cleanUp() }

        let reply = try await setup.driver.receive(.question("FYI: xcodebuild is running in the background. No action needed."), from: setup.builders[0].id!)

        #expect(reply == "Saturn (not the user): no answer needed — carry on and finish your task.")
        #expect(!setup.driver.awaitingOwner.contains(setup.builders[0].id!))
        #expect(!setup.driver.questionRelay.hasPendingTimers)
        #expect(try setup.questionItems().isEmpty)
    }

    @Test func aRealCrewQuestionStillGoesToThePilot() async throws {
        let setup = try await QuestionRelayTests().makePilotRun()
        defer { setup.harness.cleanUp() }

        let reply = try await setup.driver.receive(.question("Should I use SQLite? If you don't mind either way, no answer needed."), from: setup.builders[0].id!)

        #expect(reply.hasPrefix("Your question was sent to your Pilot"))
        #expect(setup.driver.awaitingOwner.contains(setup.builders[0].id!))
    }

    @Test(arguments: [
        "Status update: build running, no action needed.",
        "No answer is required — just letting you know the suite takes 20 minutes.",
        "Heads up: tests are running. No response needed.",
        "FYI the generator is still going; nothing is needed from you.",
        "Just a status note, no need to reply.",
        "Progress: 3 of 5 tasks done. Action not required.",
    ])
    func statusOnlyTextMatches(_ text: String) {
        #expect(StatusOnlyQuestion.matches(text))
    }

    @Test(arguments: [
        "Which database should I use?",
        "Postgres on localhost:5432 is down, so I can’t run the tests.",
        "Should I keep going? No action needed if yes.",
        "The migration needs an answer: drop the column or keep it.",
        "An action is needed: approve the new dependency.",
        "No actionable items, but I need you to pick a port.",
    ])
    func realQuestionsDoNotMatch(_ text: String) {
        #expect(!StatusOnlyQuestion.matches(text))
    }

    @Test func aStatusNoteWithChoicesIsARealQuestion() {
        #expect(!StatusOnlyQuestion.matches("No action needed.", questions: [HumanQuestion(question: "Pick one", options: ["A", "B"])]))
        #expect(!StatusOnlyQuestion.matches("No action needed.", questions: [HumanQuestion(question: "Which one?")]))
        #expect(StatusOnlyQuestion.matches("Build running.", questions: [HumanQuestion(question: "No action needed.")]))
    }

    @Test func theCrewAndPilotPromptsSayHowToWait() {
        for guide in [AgentRunDriver.compactToolsGuide, AgentRunDriver.waitInForegroundGuide] {
            #expect(guide.contains("ending your turn doesn't keep background work alive unless Saturn is waiting on it"))
            #expect(guide.contains("Bash and a timeout of up to 10 minutes"))
            #expect(guide.contains("until-loop"))
            #expect(guide.contains("only with a question that needs an answer"))
        }
        #expect(AgentRunDriver.stopBackgroundTasksGuide.contains("Ending your turn doesn't keep background work alive unless Saturn is waiting on it"))
        let pilot = AgentKind.pilotPrompt
        #expect(pilot.contains("Ending a turn doesn't keep a crew agent's background work alive unless Saturn is waiting on it"))
        #expect(pilot.contains("Bash and a timeout of up to 10 minutes, or an until-loop"))
        #expect(pilot.contains("only for questions that need an answer"))
        #expect(pilot.contains("Never tell it to start background jobs to stay active"))
    }

    @Test func aTaskNotificationLineGivesTheJobsStatusSummaryAndOutputTail() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "task.output")
        try (1...40).map { "line \($0)" }.joined(separator: "\n").write(to: output, atomically: true, encoding: .utf8)
        let line = #"{"type":"system","subtype":"task_notification","task_id":"b1","status":"failed","output_file":"\#(output.path)","summary":"Tests failed"}"#

        let parsed = try #require(BackgroundJobEnding.parse(line: line))

        #expect(parsed.id == "b1")
        #expect(parsed.ending.status == "failed")
        #expect(parsed.ending.summary == "Tests failed")
        let tail = try #require(parsed.ending.outputTail())
        #expect(tail.hasPrefix("line 26\n"))
        #expect(tail.hasSuffix("line 40"))
        #expect(BackgroundJobEnding.parse(line: #"{"type":"system","subtype":"task_started","task_id":"b1"}"#) == nil)
        #expect(BackgroundJobEnding(outputFile: folder.appending(path: "missing").path).outputTail() == nil)
    }
}
