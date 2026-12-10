import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct PinnedLeadRowTests {
    @Test func localProjectReadsLocal() {
        #expect(PinnedLeadRow.location(remoteHost: nil) == "Local")
    }

    @Test func sshProjectNamesItsHost() {
        let host = SSHDestination.displayName("dev@build-box.example.com")
        #expect(PinnedLeadRow.location(remoteHost: host) == "SSH · \(host)")
    }

    @Test func readyToMergeShowsTheReadyDotUnlessSomethingNeedsYou() {
        #expect(LeadBadge.of(unreadTitles: []) == .none)
        #expect(LeadBadge.of(unreadTitles: [nil]) == .unread)
        #expect(LeadBadge.of(unreadTitles: ["task-report:4:finished"]) == .unread)
        #expect(LeadBadge.of(unreadTitles: ["task-report:4:ready-to-merge"]) == .readyToMerge)
        #expect(LeadBadge.of(unreadTitles: ["task-report:4:ready-to-merge", "task-report:5:needs-you"]) == .needsYou)
        #expect(LeadBadge.of(unreadTitles: ["task-report:5:failed", "task-report:4:ready-to-merge"]) == .needsYou)
    }
}
