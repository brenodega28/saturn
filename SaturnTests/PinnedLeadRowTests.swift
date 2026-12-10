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
}
