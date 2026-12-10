import Foundation

public enum ModelPickerTab: Hashable, Sendable {
    case favorites
    case provider(String)
}

public struct ModelPickerEntry: Sendable, Hashable, Identifiable {
    public let option: ModelOption
    public let providerTitle: String
    public let companyKeywords: String
    public let isPinned: Bool
    public let isCustom: Bool

    public var id: String { option.id }

    public init(
        option: ModelOption,
        providerTitle: String,
        companyKeywords: String = "",
        isPinned: Bool = false,
        isCustom: Bool = false
    ) {
        self.option = option
        self.providerTitle = providerTitle
        self.companyKeywords = companyKeywords
        self.isPinned = isPinned
        self.isCustom = isCustom
    }
}

public enum ModelPickerRow: Sendable, Hashable, Identifiable {
    case defaultOption(title: String)
    case model(ModelPickerEntry)
    case pinnedToggle(providerID: String, count: Int, isExpanded: Bool)

    public var id: String {
        switch self {
        case .defaultOption:
            return "__default__"
        case .model(let entry):
            return "model:\(entry.id)"
        case .pinnedToggle(let providerID, _, _):
            return "pinned:\(providerID)"
        }
    }
}

public enum ModelPickerSearch {
    private static let exactNameScore = -1000
    private static let favoriteScoreBoost = 24

    public static func companyKeywords(for providerID: String) -> String {
        switch providerID {
        case ModelCatalog.claudeProviderID:
            return "anthropic claude-code"
        case ModelCatalog.antigravityProviderID:
            return "google antigravity agy"
        default:
            return providerID
        }
    }

    public static func entries(
        in providers: [ModelProvider],
        currentSelection: String = ""
    ) -> [ModelPickerEntry] {
        var result: [ModelPickerEntry] = []
        var seen = Set<String>()
        let customProvider = customSelectionProvider(for: currentSelection, in: providers)

        for provider in providers {
            let keywords = companyKeywords(for: provider.id)
            if let custom = customProvider, custom.provider.id == provider.id, seen.insert(custom.option.id).inserted {
                result.append(ModelPickerEntry(
                    option: custom.option,
                    providerTitle: provider.title,
                    companyKeywords: keywords,
                    isPinned: false,
                    isCustom: true
                ))
            }
            for option in provider.models where seen.insert(option.id).inserted {
                result.append(ModelPickerEntry(
                    option: option,
                    providerTitle: provider.title,
                    companyKeywords: keywords,
                    isPinned: false
                ))
            }
            for option in provider.pinned where seen.insert(option.id).inserted {
                result.append(ModelPickerEntry(
                    option: option,
                    providerTitle: provider.title,
                    companyKeywords: keywords,
                    isPinned: true
                ))
            }
        }
        return result
    }

    public static func initialTab(
        selection: String,
        providers: [ModelProvider],
        favorites: Set<String>
    ) -> ModelPickerTab {
        let allIDs = Set(providers.flatMap(\.allModels).map(\.id))
        if favorites.contains(where: { allIDs.contains($0) }) {
            return .favorites
        }
        if let provider = ModelCatalog.provider(for: selection, in: providers) {
            return .provider(provider.id)
        }
        if let first = providers.first {
            return .provider(first.id)
        }
        return .favorites
    }

    public static func adjacentTab(
        from current: ModelPickerTab,
        direction: Int,
        providers: [ModelProvider]
    ) -> ModelPickerTab {
        let tabs: [ModelPickerTab] = [.favorites] + providers.map { .provider($0.id) }
        guard !tabs.isEmpty else { return .favorites }
        guard let index = tabs.firstIndex(of: current) else {
            return direction >= 0 ? tabs[0] : tabs[tabs.count - 1]
        }
        let step = direction >= 0 ? 1 : -1
        let next = (index + step + tabs.count) % tabs.count
        return tabs[next]
    }

    public static func rows(
        providers: [ModelProvider],
        tab: ModelPickerTab,
        query: String,
        favorites: Set<String>,
        expandedPinnedProviderIDs: Set<String>,
        currentSelection: String,
        defaultOptionTitle: String? = nil
    ) -> [ModelPickerRow] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let allEntries = entries(in: providers, currentSelection: currentSelection)

        if !trimmed.isEmpty {
            var rows: [ModelPickerRow] = []
            if let defaultOptionTitle, matchesDefault(title: defaultOptionTitle, query: trimmed) {
                rows.append(.defaultOption(title: defaultOptionTitle))
            }
            let ranked = rank(allEntries, query: trimmed, favorites: favorites)
            rows.append(contentsOf: ranked.map { .model($0) })
            return rows
        }

        var rows: [ModelPickerRow] = []
        if let defaultOptionTitle {
            rows.append(.defaultOption(title: defaultOptionTitle))
        }

        switch tab {
        case .favorites:
            let favs = allEntries.filter { favorites.contains($0.id) }
            rows.append(contentsOf: favs.map { .model($0) })
            return rows

        case .provider(let providerID):
            let providerEntries = allEntries.filter { $0.option.providerID == providerID }
            let primary = providerEntries.filter { !$0.isPinned || favorites.contains($0.id) }
            let pinned = providerEntries.filter { $0.isPinned && !favorites.contains($0.id) }

            let sortedPrimary = primary.filter { favorites.contains($0.id) } + primary.filter { !favorites.contains($0.id) }
            rows.append(contentsOf: sortedPrimary.map { .model($0) })

            if !pinned.isEmpty {
                let isExpanded = expandedPinnedProviderIDs.contains(providerID)
                if isExpanded {
                    rows.append(contentsOf: pinned.map { .model($0) })
                }
                rows.append(.pinnedToggle(providerID: providerID, count: pinned.count, isExpanded: isExpanded))
            }
            return rows
        }
    }

    public static func rank(
        _ entries: [ModelPickerEntry],
        query: String,
        favorites: Set<String>
    ) -> [ModelPickerEntry] {
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return entries }

        var scored: [(entry: ModelPickerEntry, score: Int, isFavorite: Bool, order: Int)] = []
        scored.reserveCapacity(entries.count)
        for (order, entry) in entries.enumerated() {
            let isFav = favorites.contains(entry.id)
            if let value = score(entry, tokens: tokens, isFavorite: isFav) {
                scored.append((entry, value, isFav, order))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite && !rhs.isFavorite }
            return lhs.order < rhs.order
        }
        return scored.map(\.entry)
    }

    public static func score(
        _ entry: ModelPickerEntry,
        query: String,
        isFavorite: Bool = false
    ) -> Int? {
        let tokens = tokenize(query)
        guard !tokens.isEmpty else { return 0 }
        return score(entry, tokens: tokens, isFavorite: isFavorite)
    }

    private static func score(
        _ entry: ModelPickerEntry,
        tokens: [String],
        isFavorite: Bool
    ) -> Int? {
        let normalizedQuery = tokens.joined(separator: " ")
        let normalizedTitle = collapseSpaces(normalize(entry.option.title))
        let normalizedCLI = collapseSpaces(normalize(ModelCatalog.cliModelName(for: entry.option.id)))
        if normalizedQuery == normalizedTitle || normalizedQuery == normalizedCLI {
            return exactNameScore
        }

        let fields = searchFields(for: entry)
        var total = 0
        for token in tokens {
            var best: Int?
            for (field, base, allowFuzzy) in fields {
                if let candidate = scoreToken(field: field, token: token, base: base, allowFuzzy: allowFuzzy) {
                    best = best.map { min($0, candidate) } ?? candidate
                }
            }
            guard let matched = best else { return nil }
            total += matched
        }
        return isFavorite ? total - favoriteScoreBoost : total
    }

    private static func searchFields(for entry: ModelPickerEntry) -> [(String, Int, Bool)] {
        let cliName = ModelCatalog.cliModelName(for: entry.option.id)
        let raw: [(String, Bool)] = [
            (entry.option.title, true),
            (cliName, true),
            (entry.option.detail, false),
            (entry.providerTitle, true),
            (entry.companyKeywords, false),
            (entry.option.id, true),
        ]

        var fields: [(String, Int, Bool)] = []
        fields.reserveCapacity(raw.count)
        for (index, item) in raw.enumerated() where !item.0.isEmpty {
            fields.append((normalize(item.0), index * 10, item.1))
        }
        return fields
    }

    private static func scoreToken(field: String, token: String, base: Int, allowFuzzy: Bool) -> Int? {
        if field == token { return base }
        if field.hasPrefix(token) { return base + 2 }
        if matchesWordBoundary(field: field, token: token) { return base + 4 }
        if field.contains(token) { return base + 6 }
        if allowFuzzy, token.count >= 3, isSubsequence(token, of: field) { return base + 100 }
        return nil
    }

    private static func matchesWordBoundary(field: String, token: String) -> Bool {
        var searchStart = field.startIndex
        while let range = field.range(of: token, range: searchStart..<field.endIndex) {
            if range.lowerBound == field.startIndex { return true }
            let before = field[field.index(before: range.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            searchStart = field.index(after: range.lowerBound)
        }
        return false
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var index = haystack.startIndex
        for char in needle {
            guard let found = haystack[index...].firstIndex(of: char) else { return false }
            index = haystack.index(after: found)
        }
        return true
    }

    private static func matchesDefault(title: String, query: String) -> Bool {
        let tokens = tokenize(query)
        let haystack = normalize("default \(title)")
        return tokens.allSatisfy { haystack.contains($0) }
    }

    private static func customSelectionProvider(
        for selection: String,
        in providers: [ModelProvider]
    ) -> (provider: ModelProvider, option: ModelOption)? {
        guard !selection.isEmpty,
              ModelCatalog.option(for: selection, in: providers) == nil,
              let provider = ModelCatalog.provider(for: selection, in: providers) else { return nil }
        let option = ModelOption(
            id: selection,
            title: ModelCatalog.cliModelName(for: selection),
            detail: "From config",
            providerID: provider.id
        )
        return (provider, option)
    }

    private static func tokenize(_ text: String) -> [String] {
        normalize(text)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func normalize(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public enum ModelFavorites {
    public static let storageKey = "modelPicker.favorites"

    public static func decode(_ raw: String) -> Set<String> {
        guard !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(ids)
    }

    public static func encode(_ ids: Set<String>) -> String {
        guard let data = try? JSONEncoder().encode(ids.sorted()),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    public static func toggle(_ modelID: String, in ids: Set<String>) -> Set<String> {
        var next = ids
        if next.remove(modelID) == nil {
            next.insert(modelID)
        }
        return next
    }
}
