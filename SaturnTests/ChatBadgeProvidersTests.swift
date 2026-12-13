import Foundation
import SaturnCore
import SaturnUI
import Testing
@testable import Saturn

struct ChatBadgeProvidersTests {
    private func chat(_ providers: [String]) -> Chat {
        Chat(projectId: 1, title: "t", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now).with(providers: providers)
    }

    @Test func keepsEngineOrder() {
        #expect(chat(["antigravity", "claude"]).badgeProviders == [.antigravity, .claude])
        #expect(chat(["claude"]).badgeProviders == [.claude])
        #expect(chat([]).badgeProviders.isEmpty)
    }
}

private extension Chat {
    func with(providers: [String]) -> Chat {
        var copy = self
        copy.providers = providers
        return copy
    }
}
