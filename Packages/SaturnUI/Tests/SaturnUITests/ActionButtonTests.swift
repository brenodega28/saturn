import SwiftUI
import Testing
@testable import SaturnUI

@MainActor
struct ActionButtonTests {
    typealias TextButton = ActionButton<Text>

    @Test func idleWhenNothingIsPending() {
        let state = TextButton.state(key: "approval:1:approve", blockingPrefixes: ["approval:1:"], pending: [])
        #expect(!state.isPending && !state.isBlocked)
    }

    @Test func aPendingKeySpinsAndDisables() {
        let state = TextButton.state(key: "approval:1:approve", blockingPrefixes: [], pending: ["approval:1:approve"])
        #expect(state.isPending && state.isBlocked)
    }

    @Test func aSiblingActionDisablesWithoutSpinning() {
        let state = TextButton.state(key: "approval:1:approve", blockingPrefixes: ["approval:1:"], pending: ["approval:1:changes"])
        #expect(!state.isPending && state.isBlocked)
    }

    @Test func otherTargetsLeaveTheButtonEnabled() {
        let state = TextButton.state(key: "approval:1:approve", blockingPrefixes: ["approval:1:"], pending: ["approval:12:approve", "pause:1"])
        #expect(!state.isPending && !state.isBlocked)
    }

    @Test func theFixedTrackerReportsItsKeys() {
        #expect(FixedActionTracker(pending: ["answer:3:Yes"]).pendingActions == ["answer:3:Yes"])
    }
}
