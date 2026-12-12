import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct CommanderRowTests {
    @Test func localProjectReadsLocal() {
        #expect(CommanderRow.location(remoteHost: nil) == "Local")
    }

    @Test func onlyRegularProjectsOpenAProjectPage() {
        let regular = Project(id: 1, name: "saturn", path: "/tmp/saturn", isOpen: true, createdAt: Date(), lastOpenedAt: Date())
        let global = Project(id: 2, name: "General", path: "/tmp/general", isOpen: true, createdAt: Date(), lastOpenedAt: Date(), kind: .global)
        #expect(CommanderRow.opensProjectPage(regular))
        #expect(!CommanderRow.opensProjectPage(global))
    }

    @Test func sshProjectNamesItsHost() {
        let host = SSHDestination.displayName("dev@build-box.example.com")
        #expect(CommanderRow.location(remoteHost: host) == "SSH · \(host)")
    }

    @Test func emptyOrBlankHostReadsJustSSH() {
        #expect(CommanderRow.location(remoteHost: "") == "SSH")
        #expect(CommanderRow.location(remoteHost: "  \n ") == "SSH")
    }

    @Test func readyToMergeShowsTheReadyDotUnlessSomethingNeedsYou() {
        #expect(CommanderBadge.of(unreadTitles: []) == .none)
        #expect(CommanderBadge.of(unreadTitles: [nil]) == .unread)
        #expect(CommanderBadge.of(unreadTitles: ["task-report:4:finished"]) == .unread)
        #expect(CommanderBadge.of(unreadTitles: ["task-report:4:ready-to-merge"]) == .readyToMerge)
        #expect(CommanderBadge.of(unreadTitles: ["task-report:4:ready-to-merge", "task-report:5:needs-you"]) == .needsYou)
        #expect(CommanderBadge.of(unreadTitles: ["task-report:5:failed", "task-report:4:ready-to-merge"]) == .needsYou)
    }
}
