import Testing
@testable import SaturnCore

@Suite("ModelPickerSearch")
struct ModelPickerSearchTests {
    private let providers = ModelCatalog.providers

    @Test("Global search matches across both Claude and Antigravity and ranks exact matches first")
    func crossProviderSearchRanking() {
        let rows = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.antigravityProviderID),
            query: "opus",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )

        let modelIDs = rows.compactMap { row -> String? in
            if case .model(let entry) = row { return entry.id }
            return nil
        }

        #expect(modelIDs.first == "opus")
        #expect(modelIDs.contains("claude-opus-5-5"))
        #expect(modelIDs.contains("agy:claude-opus-5-5-high"))
    }

    @Test("Multi-token search matches company keywords and model attributes")
    func multiTokenAndCompanySearch() {
        let googleNeon = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "google neon xhigh",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )
        let googleIDs = googleNeon.compactMap { row -> String? in
            if case .model(let entry) = row { return entry.id }
            return nil
        }
        #expect(googleIDs == ["agy:gemini-4-neon-xhigh"])

        let anthropic = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.antigravityProviderID),
            query: "anthropic haiku",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )
        let anthropicIDs = anthropic.compactMap { row -> String? in
            if case .model(let entry) = row { return entry.id }
            return nil
        }
        #expect(anthropicIDs.contains("haiku"))
        #expect(anthropicIDs.contains("claude-haiku-5-5"))
        #expect(!anthropicIDs.contains("agy:gemini-4-neon-high"))
    }

    @Test("Favorites boost search ranking and populate the Favorites tab")
    func favoritesBoostAndTab() {
        let favs: Set<String> = ["agy:gemini-4-hydrogen-low"]
        let favRows = ModelPickerSearch.rows(
            providers: providers,
            tab: .favorites,
            query: "",
            favorites: favs,
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )
        #expect(favRows.count == 1)
        if case .model(let entry) = favRows[0] {
            #expect(entry.id == "agy:gemini-4-hydrogen-low")
        } else {
            Issue.record("Expected model row")
        }

        let searchRows = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "hydrogen",
            favorites: favs,
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )
        if case .model(let first) = searchRows.first {
            #expect(first.id == "agy:gemini-4-hydrogen-low")
        } else {
            Issue.record("Expected favorited hydrogen model to rank first")
        }
    }

    @Test("Company tab collapses pinned versions behind toggle until expanded")
    func pinnedVersionsCollapseAndExpand() {
        let collapsed = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "opus"
        )
        #expect(collapsed.contains { row in
            if case .pinnedToggle(ModelCatalog.claudeProviderID, ModelCatalog.fullNames.count, false) = row { return true }
            return false
        })
        #expect(!collapsed.contains { row in
            if case .model(let entry) = row { return entry.id == "claude-opus-5-5" }
            return false
        })

        let expanded = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "",
            favorites: [],
            expandedPinnedProviderIDs: [ModelCatalog.claudeProviderID],
            currentSelection: "opus"
        )
        #expect(expanded.contains { row in
            if case .model(let entry) = row { return entry.id == "claude-opus-5-5" }
            return false
        })
        #expect(expanded.contains { row in
            if case .pinnedToggle(ModelCatalog.claudeProviderID, ModelCatalog.fullNames.count, true) = row { return true }
            return false
        })
    }

    @Test("Initial tab prefers Favorites when pickable favorites exist, otherwise active model's provider")
    func initialAndAdjacentTabSelection() {
        #expect(
            ModelPickerSearch.initialTab(selection: "agy:gemini-4-neon-high", providers: providers, favorites: [])
            == .provider(ModelCatalog.antigravityProviderID)
        )
        #expect(
            ModelPickerSearch.initialTab(selection: "opus", providers: providers, favorites: [])
            == .provider(ModelCatalog.claudeProviderID)
        )
        #expect(
            ModelPickerSearch.initialTab(selection: "opus", providers: providers, favorites: ["agy:gemini-4-neon-high"])
            == .favorites
        )

        #expect(
            ModelPickerSearch.adjacentTab(from: .favorites, direction: 1, providers: providers)
            == .provider(ModelCatalog.claudeProviderID)
        )
        #expect(
            ModelPickerSearch.adjacentTab(from: .provider(ModelCatalog.claudeProviderID), direction: 1, providers: providers)
            == .provider(ModelCatalog.antigravityProviderID)
        )
        #expect(
            ModelPickerSearch.adjacentTab(from: .favorites, direction: -1, providers: providers)
            == .provider(ModelCatalog.antigravityProviderID)
        )
    }

    @Test("Default option row appears at top and filters during search")
    func defaultOptionRow() {
        let rows = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "",
            defaultOptionTitle: "Default (Opus)"
        )
        #expect(rows.first == .defaultOption(title: "Default (Opus)"))

        let matchedSearch = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "default",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "",
            defaultOptionTitle: "Default (Opus)"
        )
        #expect(matchedSearch.first == .defaultOption(title: "Default (Opus)"))

        let unmatchedSearch = ModelPickerSearch.rows(
            providers: providers,
            tab: .provider(ModelCatalog.claudeProviderID),
            query: "neon",
            favorites: [],
            expandedPinnedProviderIDs: [],
            currentSelection: "",
            defaultOptionTitle: "Default (Opus)"
        )
        #expect(!unmatchedSearch.contains(.defaultOption(title: "Default (Opus)")))
    }

    @Test("ModelFavorites encodes, decodes, and toggles cleanly")
    func favoritesPersistenceCodec() {
        var set = ModelFavorites.decode("[]")
        #expect(set.isEmpty)
        set = ModelFavorites.toggle("opus", in: set)
        set = ModelFavorites.toggle("agy:gemini-4-neon-high", in: set)
        let encoded = ModelFavorites.encode(set)
        let decoded = ModelFavorites.decode(encoded)
        #expect(decoded == Set(["opus", "agy:gemini-4-neon-high"]))
        let removed = ModelFavorites.toggle("opus", in: decoded)
        #expect(removed == Set(["agy:gemini-4-neon-high"]))
    }
}
