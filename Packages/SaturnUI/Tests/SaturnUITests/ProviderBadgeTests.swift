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
}
