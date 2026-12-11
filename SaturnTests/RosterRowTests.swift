import SaturnCore
import Testing
@testable import Saturn

struct RosterRowTests {
    @Test func unlistedWorkersKeepTheirRow() {
        for state in [WorkerState.working, .queued, .stuck] {
            #expect(RosterRow.of(state, isListed: false) == .full)
        }
    }

    @Test func listedWorkingAndQueuedWorkersAreHidden() {
        #expect(RosterRow.of(.working, isListed: true) == .hidden)
        #expect(RosterRow.of(.queued, isListed: true) == .hidden)
    }

    @Test func listedStuckWorkerKeepsOnlyItsControls() {
        #expect(RosterRow.of(.stuck, isListed: true) == .stuckOnly)
    }
}
