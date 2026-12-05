import Testing
@testable import SaturnCore

struct SubtaskStatusTests {
    @Test func workerStatesMapToSubtaskStatuses() {
        #expect(SubtaskStatus.of(.working, isChecker: false) == .running)
        #expect(SubtaskStatus.of(.working, isChecker: true) == .reviewing)
        #expect(SubtaskStatus.of(.waitingOnYou, isChecker: false) == .yourCall)
        #expect(SubtaskStatus.of(.queued, isChecker: false) == .queued)
        #expect(SubtaskStatus.of(.idle, isChecker: true) == .queued)
        #expect(SubtaskStatus.of(.done, isChecker: true) == .done)
        #expect(SubtaskStatus.of(.stopped, isChecker: false) == .stopped)
        #expect(SubtaskStatus.of(.stuck, isChecker: false) == .stuck)
        #expect(SubtaskStatus.of(.failed, isChecker: true) == .failed)
    }

    @Test func everyStatusHasAShortLabel() {
        let labels = SubtaskStatus.allCases.map(\.label)
        #expect(labels == ["Running", "Reviewing", "Your call", "Queued", "Done", "Stuck", "Failed", "Stopped"])
    }

    @Test func onlyDoneCountsAsDone() {
        #expect(SubtaskStatus.allCases.filter(\.isDone) == [.done])
    }

    @Test func summaryUsesSingularAndPlural() {
        #expect(SubtaskStatus.summary(total: 1, done: 0) == "1 subtask · 0 done")
        #expect(SubtaskStatus.summary(total: 3, done: 2) == "3 subtasks · 2 done")
    }
}
