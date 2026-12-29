import SwiftUI
import Testing
@testable import SaturnUI

struct ProviderBadgeTests {
    @Test func prefixSelectsProvider() {
        #expect(BadgeProvider.forModel("agy:gemini-3-pro") == .antigravity)
        #expect(BadgeProvider.forModel("claude-opus-4-7") == .claude)
    }

    @Test func orderedByFirstUseWithoutDuplicates() {
        #expect(BadgeProvider.ordered(models: ["agy:a", "opus", "agy:b"]) == [.antigravity, .claude])
    }

    @Test func summaryNamesWinOverModels() {
        #expect(BadgeProvider.ordered(names: ["claude", "antigravity"], fallbackModels: ["opus"]) == [.claude, .antigravity])
        #expect(BadgeProvider.ordered(names: [], fallbackModels: ["agy:x"]) == [.antigravity])
    }

    @Test @MainActor func badgeRendersAsFourteenPointLogo() {
        for provider in BadgeProvider.allCases {
            let renderer = ImageRenderer(content: ProviderBadge(provider))
            renderer.scale = 1
            #expect(renderer.cgImage?.width == 14)
            #expect(renderer.cgImage?.height == 14)
        }
    }

    @Test @MainActor func markRendersAtRequestedSize() {
        for provider in BadgeProvider.allCases {
            let renderer = ImageRenderer(content: ProviderMark(provider, size: 20))
            renderer.scale = 1
            #expect(renderer.cgImage?.width == 20)
            #expect(renderer.cgImage?.height == 20)
        }
    }
}
