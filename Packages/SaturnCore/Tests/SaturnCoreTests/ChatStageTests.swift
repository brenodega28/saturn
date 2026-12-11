import Foundation
import Testing
@testable import SaturnCore

struct ChatStageTests {
    typealias Facts = ChatStage.Facts

    func run(_ status: RunStatus) -> Run {
        Run(id: 1, projectId: 1, taskId: 1, workflow: "w", status: status, startedAt: .now)
    }

    func hold(_ reason: HoldReason) -> RunHold {
        RunHold(reason: reason, stepId: "s", message: "m")
    }

    @Test func closedChatsAreResolvedOrClosed() {
        #expect(ChatStage.of(Facts(closeReason: .done, isClosed: true, hold: hold(.approval))) == .done)
        #expect(ChatStage.of(Facts(closeReason: .dropped, isClosed: true)) == .dropped)
    }

    @Test func failuresAndLimitsAreStuck() {
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.stepFailed))) == .stuck)
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.loopLimit))) == .stuck)
        #expect(ChatStage.of(Facts(latestRun: run(.failed))) == .stuck)
        #expect(ChatStage.of(Facts(openRequests: [.failure])) == .stuck)
    }

    @Test func approvalsQuestionsPermissionsAndSpecsNeedYou() {
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.planApproval))) == .needsYou)
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.gates))) == .needsYou)
        #expect(ChatStage.of(Facts(openRequests: [.question])) == .needsYou)
        #expect(ChatStage.of(Facts(pendingPermissions: 1)) == .needsYou)
        #expect(ChatStage.of(Facts(hasOpenProposal: true)) == .needsYou)
        #expect(ChatStage.of(Facts(openRequests: [.notice])) == .idle)
    }

    @Test func anApprovalHoldAloneIsReadyToMerge() {
        let held = Facts(latestRun: run(.waitingOnYou), hold: hold(.approval), openRequests: [.approval, .notice, .pinReview])
        #expect(ChatStage.of(held) == .readyToMerge)
        #expect(!ChatStage.readyToMerge.needsAttention)
    }

    @Test func anythingElseWaitingOnYouOutranksReadyToMerge() {
        let held = Facts(latestRun: run(.waitingOnYou), hold: hold(.approval), openRequests: [.approval])
        var question = held
        question.openRequests.append(.question)
        var permission = held
        permission.pendingPermissions = 1
        var proposal = held
        proposal.hasOpenProposal = true
        var failure = held
        failure.openRequests.append(.failure)
        #expect(ChatStage.of(question) == .needsYou)
        #expect(ChatStage.of(permission) == .needsYou)
        #expect(ChatStage.of(proposal) == .needsYou)
        #expect(ChatStage.of(failure) == .stuck)
        #expect(ChatStage.of(Facts(latestRun: run(.failed), hold: hold(.approval))) == .stuck)
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.planApproval), openRequests: [.planApproval])) == .needsYou)
        #expect(ChatStage.of(Facts(latestRun: run(.waitingOnYou), hold: hold(.gates), openRequests: [.gate])) == .needsYou)
    }

    @Test func activeReviewStepsAreInReview() {
        let review = WorkflowStep(id: "review", type: .agent, agent: .checker)
        #expect(ChatStage.of(Facts(latestRun: run(.running), currentStep: review)) == .inReview)
        #expect(ChatStage.of(Facts(latestRun: run(.running), currentStep: WorkflowStep(id: "gates", type: .gates))) == .inReview)
    }

    @Test func finishedRanksBelowClosedAndAttentionStates() {
        #expect(ChatStage.of(Facts(closeReason: .done, isClosed: true, isFinished: true)) == .done)
        #expect(ChatStage.of(Facts(isFinished: true, latestRun: run(.failed))) == .stuck)
        #expect(ChatStage.of(Facts(isFinished: true, openRequests: [.question])) == .needsYou)
        #expect(ChatStage.of(Facts(isFinished: true, latestRun: run(.waitingOnYou), hold: hold(.approval))) == .readyToMerge)
        #expect(ChatStage.of(Facts(isFinished: true, commanderIsWorking: true)) == .building)
        #expect(ChatStage.of(Facts(isFinished: true, latestRun: run(.cancelled))) == .finished)
    }

    @Test func runningWorkOrAWorkingPilotIsBuilding() {
        let build = WorkflowStep(id: "build", type: .agent, agent: .builder)
        #expect(ChatStage.of(Facts(latestRun: run(.running), currentStep: build)) == .building)
        #expect(ChatStage.of(Facts(commanderIsWorking: true)) == .building)
    }

    @Test func aSucceededRunOrAFinishedChatIsFinishedAndAQuietChatIsIdle() {
        #expect(ChatStage.of(Facts(latestRun: run(.succeeded))) == .finished)
        #expect(ChatStage.of(Facts(isFinished: true)) == .finished)
        #expect(ChatStage.of(Facts()) == .idle)
        #expect(ChatStage.needsYou.needsAttention && ChatStage.stuck.needsAttention && !ChatStage.building.needsAttention)
    }
}
