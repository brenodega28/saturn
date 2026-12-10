import Foundation
import Testing
@testable import Saturn

@MainActor
struct RequestChatLinkTests {
    @Test func noteTextLinksSaturnChatLinks() {
        let linked = RequestBubble.linked("Created task “Docs” — saturn://chat/137")
        #expect(linked.runs.compactMap { $0.link?.absoluteString } == ["saturn://chat/137"])
    }
}
