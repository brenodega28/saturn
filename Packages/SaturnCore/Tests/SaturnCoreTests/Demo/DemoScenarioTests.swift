#if DEBUG
import Foundation
import Testing
@testable import SaturnCore

@Suite struct DemoScenarioTests {
    let projectID: Int64 = 1
    let commanderID: Int64 = 10
    let taskID: Int64 = 20
    let runID: Int64 = 30

    var settings: DemoScenario.Settings {
        DemoScenario.Settings(prompt: "Build a todo app", typingDelay: .milliseconds(5), specDwell: .seconds(4), timeout: .seconds(600), pollInterval: .seconds(1))
    }

    func observe(at seconds: Int, _ configure: (inout DemoObservation) -> Void = { _ in }) -> DemoObservation {
        var state = DemoObservation(elapsed: .seconds(seconds), projectID: projectID, commanderChatID: commanderID)
        configure(&state)
        return state
    }

    func reachSpec(_ scenario: inout DemoScenario) {
        #expect(scenario.next(for: DemoObservation(elapsed: .zero)) == .createRepo)
        #expect(scenario.next(for: DemoObservation(elapsed: .seconds(1))) == .addProject)
        #expect(scenario.next(for: DemoObservation(elapsed: .seconds(2))) == .wait(.seconds(1)))
        #expect(scenario.next(for: observe(at: 3)) == .navigate(.commander(projectID: projectID)))
        #expect(scenario.next(for: observe(at: 4)) == .type("Build a todo app", perCharacter: .milliseconds(5)))
        #expect(scenario.next(for: observe(at: 5)) == .send("Build a todo app"))
        #expect(scenario.step == .awaitSpec)
    }

    @Test func happyPathTypesThePromptShowsTheSpecAndApprovesUntilMerged() {
        var scenario = DemoScenario(script: settings)
        reachSpec(&scenario)

        #expect(scenario.next(for: observe(at: 6) { $0.commanderBusy = true }) == .wait(.seconds(1)))
        let spec = DemoSpecCard(chatID: commanderID, draftID: "draft-1")
        #expect(scenario.next(for: observe(at: 30) { $0.spec = spec }) == .navigate(.spec(chatID: commanderID, draftID: "draft-1")))
        #expect(scenario.step == .showSpec)
        #expect(scenario.next(for: observe(at: 31) { $0.spec = spec }) == .wait(.seconds(4)))
        #expect(scenario.next(for: observe(at: 33) { $0.spec = spec }) == .wait(.seconds(2)))
        #expect(scenario.next(for: observe(at: 35) { $0.spec = spec }) == .navigate(.commander(projectID: projectID)))
        #expect(scenario.next(for: observe(at: 36) { $0.spec = spec }) == .approve(.spec(chatID: commanderID, draftID: "draft-1")))
        #expect(scenario.step == .followTask)

        #expect(scenario.next(for: observe(at: 37)) == .wait(.seconds(1)))
        #expect(scenario.next(for: observe(at: 40) { $0.taskID = taskID }) == .navigate(.task(chatID: taskID)))
        #expect(scenario.step == .answerCards)

        let running: (inout DemoObservation) -> Void = { $0.taskID = taskID; $0.runStatus = .running }
        #expect(scenario.next(for: observe(at: 41, running)) == .wait(.seconds(1)))

        let final = DemoCard.finalApproval(runID: runID, holdKey: 7)
        #expect(scenario.next(for: observe(at: 300) { running(&$0); $0.runStatus = .waitingOnYou; $0.cards = [final] }) == .approve(final))
        #expect(scenario.step == .approveFinal)
        #expect(scenario.next(for: observe(at: 301) { running(&$0); $0.runStatus = .waitingOnYou; $0.cards = [final] }) == .wait(.seconds(1)))
        #expect(scenario.next(for: observe(at: 302) { running(&$0); $0.runStatus = .queuedToMerge; $0.mergeState = .merging }) == .wait(.seconds(1)))
        #expect(scenario.step == .awaitMerge)
        #expect(scenario.next(for: observe(at: 310) { running(&$0); $0.mergeState = .merged }) == .finish)
        #expect(scenario.step == .done)
        #expect(scenario.next(for: observe(at: 311)) == .finish)
    }

    @Test func specDwellNeverDropsBelowFourSeconds() {
        let short = DemoScenario.Settings(specDwell: .seconds(1))

        #expect(short.specDwell == .seconds(4))
    }

    @Test func aCommanderQuestionIsAnsweredOnceBeforeTheSpecArrives() {
        var scenario = DemoScenario(script: settings)
        reachSpec(&scenario)
        let question = DemoCard.question(requestID: 5, reply: "Use the recommended option")

        #expect(scenario.next(for: observe(at: 8) { $0.cards = [question] }) == .answer(requestID: 5, reply: "Use the recommended option"))
        #expect(scenario.next(for: observe(at: 9) { $0.cards = [question] }) == .wait(.seconds(1)))
        #expect(scenario.step == .awaitSpec)
        #expect(scenario.next(for: observe(at: 40) { $0.cards = [question] }) == .answer(requestID: 5, reply: "Use the recommended option"))

        let spec = DemoSpecCard(chatID: commanderID, draftID: nil)
        #expect(scenario.next(for: observe(at: 41) { $0.spec = spec }) == .navigate(.spec(chatID: commanderID, draftID: nil)))
    }

    @Test func onboardingCardsAreHandledBeforeThePromptIsTyped() {
        var scenario = DemoScenario(script: settings)
        _ = scenario.next(for: DemoObservation(elapsed: .zero))
        _ = scenario.next(for: DemoObservation(elapsed: .seconds(1)))
        _ = scenario.next(for: observe(at: 2))
        let setup = DemoCard.setupProposal(messageID: 3)

        #expect(scenario.next(for: observe(at: 3) { $0.cards = [setup] }) == .approve(setup))
        #expect(scenario.next(for: observe(at: 4) { $0.commanderBusy = true }) == .wait(.seconds(1)))
        #expect(scenario.next(for: observe(at: 5)) == .type("Build a todo app", perCharacter: .milliseconds(5)))
    }

    @Test func aGateFindingIsApprovedSoTheRunContinues() {
        var scenario = DemoScenario(script: settings)
        reachSpec(&scenario)
        let spec = DemoSpecCard(chatID: commanderID, draftID: "d")
        _ = scenario.next(for: observe(at: 10) { $0.spec = spec })
        _ = scenario.next(for: observe(at: 11) { $0.spec = spec })
        _ = scenario.next(for: observe(at: 16) { $0.spec = spec })
        _ = scenario.next(for: observe(at: 17) { $0.spec = spec })
        _ = scenario.next(for: observe(at: 18) { $0.taskID = taskID })
        #expect(scenario.step == .answerCards)

        let gate = DemoCard.gate(runID: runID, holdKey: 11)
        let held: (inout DemoObservation) -> Void = { $0.taskID = taskID; $0.runStatus = .waitingOnYou; $0.cards = [gate] }
        #expect(scenario.next(for: observe(at: 100, held)) == .approve(gate))
        #expect(scenario.next(for: observe(at: 101, held)) == .wait(.seconds(1)))
        #expect(scenario.step == .answerCards)

        let nextGate = DemoCard.gate(runID: runID, holdKey: 12)
        #expect(scenario.next(for: observe(at: 200) { held(&$0); $0.cards = [nextGate] }) == .approve(nextGate))
    }

    @Test func aFailedRunFailsTheDemoNamingTheStep() {
        var scenario = DemoScenario(script: settings)
        reachSpec(&scenario)
        _ = scenario.next(for: observe(at: 10) { $0.taskID = taskID })
        _ = scenario.next(for: observe(at: 11) { $0.taskID = taskID })

        let action = scenario.next(for: observe(at: 12) { $0.taskID = taskID; $0.runStatus = .failed; $0.runError = "build broke" })

        #expect(action == .fail("Failed to answer the task’s cards: the run failed: build broke"))
        #expect(scenario.step == .failed("Failed to answer the task’s cards: the run failed: build broke"))
    }

    @Test func runningPastTheTimeoutFailsTheDemo() {
        var scenario = DemoScenario(script: settings)
        reachSpec(&scenario)

        let action = scenario.next(for: observe(at: 600) { $0.commanderBusy = true })

        #expect(action == .fail("Timed out after 10 min while trying to wait for the spec"))
        #expect(scenario.next(for: observe(at: 601)) == action)
    }

    @Test func theDefaultTimeoutIsFortyFiveMinutes() {
        #expect(DemoScenario().script.timeout == .seconds(45 * 60))
    }

    @Test func holdsBecomeCardsExceptWhileThePilotIsFixing() {
        func cards(_ reason: HoldReason, step: String = "review", handledBy: HoldHandler = .user) -> [DemoCard] {
            DemoObservation.holdCards(RunHold(reason: reason, stepId: step, runStepId: 4, requestId: 9, message: "", handledBy: handledBy), runID: runID)
        }

        #expect(DemoObservation.holdCards(nil, runID: runID).isEmpty)
        #expect(cards(.approval) == [.finalApproval(runID: runID, holdKey: 9)])
        #expect(cards(.gates) == [.gate(runID: runID, holdKey: 9)])
        #expect(cards(.stepFailed, step: DeliveryPipeline.mergeID) == [.finalApproval(runID: runID, holdKey: 9)])
        #expect(cards(.stepFailed) == [.failedStep(runID: runID, holdKey: 9)])
        #expect(cards(.loopLimit) == [.loopLimit(runID: runID, holdKey: 9)])
        #expect(cards(.gates, handledBy: .pilot).isEmpty)
    }

    @Test func answersPreferTheRecommendedOption() {
        #expect(DemoAnswer.option(from: ["Postgres", "SQLite (recommended)"]) == "SQLite (recommended)")
        #expect(DemoAnswer.option(from: ["Red", "Blue"]) == "Red")
        #expect(DemoAnswer.option(from: []) == nil)
    }

    @Test func movieAndRepoNamesUseTheTimestamp() {
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .current, year: 2026, month: 3, day: 4, hour: 5, minute: 6, second: 7).date!

        #expect(DemoScript.movieName(at: date) == "Saturn Demo 2026-03-04 05.06.mp4")
        #expect(DemoScript.repoName(at: date) == "todo-app-20260304-050607")
    }
}
#endif
