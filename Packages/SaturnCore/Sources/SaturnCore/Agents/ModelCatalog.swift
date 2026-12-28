import Foundation

public enum AgentProvider: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case claude = "claude-code"
    case antigravity = "antigravity"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        }
    }
}

public struct ModelOption: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    public let title: String
    public let detail: String
    public let providerID: String

    public init(id: String, title: String, detail: String, providerID: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.providerID = providerID
    }
}

public struct ModelProvider: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    public let title: String
    public let models: [ModelOption]
    public let pinned: [ModelOption]

    public init(id: String, title: String, models: [ModelOption], pinned: [ModelOption]) {
        self.id = id
        self.title = title
        self.models = models
        self.pinned = pinned
    }

    public var allModels: [ModelOption] { models + pinned }
}

public enum AntigravityModels {
    public static let idPrefix = "agy:"
    public static let defaultTitleModel = "gemini-4-hydrogen-low"

    public static let defaultModels: [ModelOption] = [
        ("gemini-4-neon-high", "Gemini 4 Neon (High)"),
        ("gemini-4-neon-xhigh", "Gemini 4 Neon (XHigh)"),
        ("gemini-4-neon-medium", "Gemini 4 Neon (Medium)"),
        ("gemini-4-neon-low", "Gemini 4 Neon (Low)"),
        ("gemini-4-carbon-high", "Gemini 4 Carbon (High)"),
        ("gemini-4-carbon-medium", "Gemini 4 Carbon (Medium)"),
        ("gemini-4-carbon-low", "Gemini 4 Carbon (Low)"),
        ("gemini-4-hydrogen-high", "Gemini 4 Hydrogen (High)"),
        ("gemini-4-hydrogen-xhigh", "Gemini 4 Hydrogen (XHigh)"),
        ("gemini-4-hydrogen-medium", "Gemini 4 Hydrogen (Medium)"),
        ("gemini-4-hydrogen-low", "Gemini 4 Hydrogen (Low)"),
        ("gemini-pro-orchestrator-neon", "Orchestrator (Neon)"),
        ("gemini-pro-orchestrator", "Orchestrator (Carbon)"),
        ("gemini-pro-orchestrator-argon", "Orchestrator (Argon)"),
        ("claude-opus-5-5-high", "Claude Opus 5.5 (High)"),
        ("claude-opus-5-5-medium", "Claude Opus 5.5 (Medium)"),
        ("claude-opus-5-5-low", "Claude Opus 5.5 (Low)"),
        ("claude-sonnet-5-5-high", "Claude Sonnet 5.5 (High)"),
        ("claude-sonnet-5-5-medium", "Claude Sonnet 5.5 (Medium)"),
        ("claude-sonnet-5-5-low", "Claude Sonnet 5.5 (Low)"),
    ].map { slug, title in
        option(slug: slug, title: title)
    }

    public static func option(slug: String, title: String) -> ModelOption {
        ModelOption(
            id: idPrefix + slug,
            title: title,
            detail: detail(for: slug),
            providerID: ModelCatalog.antigravityProviderID
        )
    }

    public static func parse(_ output: String) -> [ModelOption] {
        let cleaned = stripANSI(output)
        var seen = Set<String>()
        var options: [ModelOption] = []
        for rawLine in cleaned.split(whereSeparator: \.isNewline) {
            let segment = rawLine.split(separator: "\r").last.map(String.init) ?? String(rawLine)
            let line = segment.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  let range = line.range(of: #"(?:\t+|\s{2,})"#, options: .regularExpression) else { continue }
            let slug = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard isValidSlug(slug), !title.isEmpty, seen.insert(slug).inserted else { continue }
            options.append(option(slug: slug, title: title))
        }
        return options
    }

    static func detail(for slug: String) -> String {
        if slug.contains("orchestrator") { return "Planner + executor" }
        return ""
    }

    static func isValidSlug(_ slug: String) -> Bool {
        guard !slug.isEmpty, !slug.contains(where: \.isWhitespace) else { return false }
        return slug.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_") }
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    }
}

public enum ModelCatalog {
    public static let defaultAliasVersions: [String: String] = [
        "opus": "claude-opus-5-5",
        "sonnet": "claude-sonnet-5-5",
        "haiku": "claude-haiku-5-5",
        "fable": "claude-fable-5-2",
    ]

    public static let fullNames = ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]

    public static let claudeProviderID = AgentProvider.claude.rawValue
    public static let antigravityProviderID = AgentProvider.antigravity.rawValue

    public static let providers: [ModelProvider] = [claude, antigravity()]

    public static func providers(antigravityModels: [ModelOption]?) -> [ModelProvider] {
        providers(antigravityModels: antigravityModels, claudeAliasVersions: [:])
    }

    public static func providers(antigravityModels: [ModelOption]?, claudeAliasVersions: [String: String]) -> [ModelProvider] {
        [claude(aliasVersions: claudeAliasVersions), antigravity(models: antigravityModels)]
    }

    public static let claude: ModelProvider = claude(aliasVersions: [:])

    public static func claude(aliasVersions: [String: String]) -> ModelProvider {
        let versions = resolvedAliasVersions(aliasVersions)
        let aliases: [(AgentModel, String)] = [
            (.opus, "Best plans and specs"),
            (.sonnet, "Faster, good for small changes"),
            (.haiku, "Quick questions only"),
            (.fable, "Newest, most capable"),
        ]
        return ModelProvider(
            id: claudeProviderID,
            title: "Claude",
            models: aliases.map { alias, detail in
                ModelOption(id: alias.rawValue, title: aliasTitle(alias, versions: versions), detail: detail, providerID: claudeProviderID)
            },
            pinned: fullNames.map { ModelOption(id: $0, title: displayTitle(forFullID: $0), detail: "Pinned", providerID: claudeProviderID) }
        )
    }

    public static func resolvedAliasVersions(_ overrides: [String: String]) -> [String: String] {
        defaultAliasVersions.merging(overrides) { _, observed in observed }
    }

    static func aliasTitle(_ alias: AgentModel, versions: [String: String] = defaultAliasVersions) -> String {
        versions[alias.rawValue].map(displayTitle(forFullID:)) ?? alias.title
    }

    private static func isVersionNumber(_ part: String) -> Bool {
        !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func displayTitle(forFullID id: String) -> String {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, parts[0] == "claude", !parts[1].isEmpty,
              isVersionNumber(parts[2]), isVersionNumber(parts[3]) else { return id }
        return "\(parts[1].prefix(1).uppercased())\(parts[1].dropFirst()) \(parts[2]).\(parts[3])"
    }

    public static func antigravity(models: [ModelOption]? = nil) -> ModelProvider {
        let resolved = (models?.isEmpty == false) ? models! : AntigravityModels.defaultModels
        return ModelProvider(
            id: antigravityProviderID,
            title: "Antigravity",
            models: resolved,
            pinned: []
        )
    }

    public static func option(for model: String, in providers: [ModelProvider] = ModelCatalog.providers) -> ModelOption? {
        let all = providers.lazy.flatMap(\.allModels)
        if let exact = all.first(where: { $0.id == model }) { return exact }
        if !model.hasPrefix(AntigravityModels.idPrefix) {
            return all.first(where: { $0.id == AntigravityModels.idPrefix + model })
        }
        return nil
    }

    public static func midModel(for provider: AgentProvider) -> String {
        crewModels(for: provider)[0]
    }

    public static func crewModels(for provider: AgentProvider) -> [String] {
        switch provider {
        case .claude: [AgentModel.opus.rawValue, AgentModel.sonnet.rawValue]
        case .antigravity: [AntigravityModels.idPrefix + "gemini-4-neon-medium", AntigravityModels.idPrefix + "gemini-4-carbon-medium"]
        }
    }

    public static func crewModelList(for provider: AgentProvider) -> String {
        crewModels(for: provider).joined(separator: " or ")
    }

    public static func agentProvider(for model: String) -> AgentProvider {
        if model.hasPrefix(AntigravityModels.idPrefix) || model.hasPrefix("gemini-") {
            return .antigravity
        }
        return .claude
    }

    public static func provider(for model: String, in providers: [ModelProvider] = ModelCatalog.providers) -> ModelProvider? {
        if let option = option(for: model, in: providers) {
            return providers.first { $0.id == option.providerID }
        }
        guard isValid(model) else { return nil }
        let id = agentProvider(for: model).rawValue
        return providers.first { $0.id == id }
    }

    public static func cliModelName(for model: String) -> String {
        if model.hasPrefix(AntigravityModels.idPrefix) {
            return String(model.dropFirst(AntigravityModels.idPrefix.count))
        }
        return model
    }

    public static func supportsEffort(_ model: String) -> Bool {
        agentProvider(for: model) == .claude
    }

    public static var knownModels: [String] {
        knownModels(in: providers)
    }

    public static func knownModels(in providers: [ModelProvider]) -> [String] {
        var result: [String] = []
        for model in AgentModel.allCases.map(\.rawValue) + fullNames {
            if !result.contains(model) { result.append(model) }
        }
        for option in providers.flatMap(\.allModels) where !result.contains(option.id) {
            result.append(option.id)
        }
        return result
    }

    public static func isValid(_ model: String) -> Bool {
        if AgentModel(rawValue: model) != nil { return true }
        if model.hasPrefix("claude-") {
            return model.count > "claude-".count && !model.contains(where: \.isWhitespace)
        }
        if model.hasPrefix(AntigravityModels.idPrefix) {
            let slug = String(model.dropFirst(AntigravityModels.idPrefix.count))
            return AntigravityModels.isValidSlug(slug)
        }
        if model.hasPrefix("gemini-") {
            return model.count > "gemini-".count && AntigravityModels.isValidSlug(model)
        }
        return false
    }

    public static func suggestions(
        matching query: String,
        including extraModels: [String] = [],
        in providers: [ModelProvider] = ModelCatalog.providers
    ) -> [String] {
        let candidates = (knownModels(in: providers) + extraModels.filter(isValid)).reduce(into: [String]()) { result, model in
            if !result.contains(model) { result.append(model) }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return candidates }
        let matches = candidates.filter { model in
            model.lowercased().contains(needle)
                || cliModelName(for: model).lowercased().contains(needle)
                || title(for: model, in: providers).lowercased().contains(needle)
        }
        return matches.filter {
            $0.lowercased().hasPrefix(needle) || cliModelName(for: $0).lowercased().hasPrefix(needle)
        } + matches.filter {
            !$0.lowercased().hasPrefix(needle) && !cliModelName(for: $0).lowercased().hasPrefix(needle)
        }
    }

    public static func title(for model: String, in providers: [ModelProvider] = ModelCatalog.providers) -> String {
        if let option = option(for: model, in: providers) { return option.title }
        if let alias = AgentModel(rawValue: model) { return aliasTitle(alias) }
        if model.hasPrefix("claude-") { return displayTitle(forFullID: model) }
        return cliModelName(for: model)
    }

    public static func detail(for model: String, in providers: [ModelProvider] = ModelCatalog.providers) -> String {
        if let option = option(for: model, in: providers) {
            if option.providerID == antigravityProviderID {
                return option.detail.isEmpty ? "Antigravity" : "Antigravity · \(option.detail)"
            }
            return AgentModel(rawValue: model) != nil ? "Latest" : option.detail
        }
        if agentProvider(for: model) == .antigravity { return "Antigravity" }
        return AgentModel(rawValue: model) != nil ? "Latest" : "Pinned"
    }
}
