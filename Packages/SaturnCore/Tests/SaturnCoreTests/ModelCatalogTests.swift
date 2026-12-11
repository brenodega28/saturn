import Testing
@testable import SaturnCore

@Suite struct ModelCatalogTests {
    @Test func emptyQuerySuggestsClaudeAndAntigravityModels() {
        let suggestions = ModelCatalog.suggestions(matching: "")
        #expect(suggestions.prefix(8) == [
            "sonnet", "opus", "haiku", "fable",
            "claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5",
        ])
        #expect(suggestions.contains("agy:gemini-4-neon-high"))
        #expect(suggestions.contains("agy:gemini-pro-orchestrator-neon"))
        #expect(suggestions.contains("agy:claude-opus-5-5-high"))
    }

    @Test func queryMatchesNamesAndTitlesWithPrefixMatchesFirst() {
        #expect(ModelCatalog.suggestions(matching: "op").prefix(2) == ["opus", "claude-opus-5-5"])
        #expect(ModelCatalog.suggestions(matching: "Sonnet").prefix(2) == ["sonnet", "claude-sonnet-5-5"])
        #expect(ModelCatalog.suggestions(matching: "claude-h") == ["claude-haiku-5-5"])
        #expect(ModelCatalog.suggestions(matching: "neon").contains("agy:gemini-4-neon-high"))
        #expect(ModelCatalog.suggestions(matching: "orchestrator").contains("agy:gemini-pro-orchestrator-neon"))
        #expect(ModelCatalog.suggestions(matching: "gpt").isEmpty)
    }

    @Test func projectModelsAreSuggestedOnceAndOnlyWhenValid() {
        let suggestions = ModelCatalog.suggestions(matching: "claude", including: ["claude-opus-4-1", "opus", "gpt-4", "claude-opus-5-5"])
        #expect(suggestions.prefix(4) == ["claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"])
        #expect(suggestions.contains("claude-opus-4-1"))
        #expect(suggestions.contains("agy:claude-opus-5-5-high"))
        #expect(!suggestions.contains("gpt-4"))
    }

    @Test func validModelsAreClaudeOrAntigravityNames() {
        #expect(ModelCatalog.isValid("fable"))
        #expect(ModelCatalog.isValid("claude-sonnet-5-5"))
        #expect(ModelCatalog.isValid("agy:gemini-4-neon-high"))
        #expect(ModelCatalog.isValid("agy:claude-opus-5-5-high"))
        #expect(ModelCatalog.isValid("gemini-4-hydrogen-medium"))
        #expect(!ModelCatalog.isValid("claude-"))
        #expect(!ModelCatalog.isValid("agy:"))
        #expect(!ModelCatalog.isValid("agy:bad model"))
        #expect(!ModelCatalog.isValid("gemini-"))
        #expect(!ModelCatalog.isValid("claude-opus 5"))
        #expect(!ModelCatalog.isValid("Sonnet"))
        #expect(!ModelCatalog.isValid("gpt-5"))
    }
}

@Suite struct ModelTierTests {
    @Test func midModelIsTheFirstCrewModelOfEachProvider() {
        #expect(ModelCatalog.midModel(for: .claude) == "opus")
        #expect(ModelCatalog.midModel(for: .antigravity) == "agy:gemini-4-neon-medium")
        #expect(ModelCatalog.crewModels(for: .claude) == ["opus", "sonnet"])
        #expect(ModelCatalog.crewModels(for: .antigravity) == ["agy:gemini-4-neon-medium", "agy:gemini-4-carbon-medium"])
        for provider in AgentProvider.allCases {
            #expect(ModelCatalog.crewModels(for: provider).allSatisfy { ModelCatalog.agentProvider(for: $0) == provider && ModelCatalog.isValid($0) })
        }
    }
}
