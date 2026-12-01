import Foundation

public struct ModelOption: Sendable, Hashable, Identifiable {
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

public struct ModelProvider: Sendable, Hashable, Identifiable {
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

public enum ModelCatalog {
    public static let fullNames = ["claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]

    public static let claudeProviderID = "claude-code"

    public static let providers: [ModelProvider] = [claude]

    static let claude: ModelProvider = {
        let aliases: [(AgentModel, String)] = [
            (.opus, "Best plans and specs"),
            (.sonnet, "Faster, good for small changes"),
            (.haiku, "Quick questions only"),
            (.fable, "Newest, most capable"),
        ]
        return ModelProvider(
            id: claudeProviderID,
            title: "Claude",
            models: aliases.map { ModelOption(id: $0.0.rawValue, title: $0.0.title, detail: $0.1, providerID: claudeProviderID) },
            pinned: fullNames.map { ModelOption(id: $0, title: $0, detail: "Pinned", providerID: claudeProviderID) }
        )
    }()

    public static func option(for model: String) -> ModelOption? {
        providers.lazy.flatMap(\.allModels).first { $0.id == model }
    }

    public static func provider(for model: String) -> ModelProvider? {
        if let option = option(for: model) { return providers.first { $0.id == option.providerID } }
        return model.hasPrefix("claude-") && isValid(model) ? claude : nil
    }

    public static var knownModels: [String] {
        AgentModel.allCases.map(\.rawValue) + fullNames
    }

    public static func isValid(_ model: String) -> Bool {
        AgentModel(rawValue: model) != nil || (model.hasPrefix("claude-") && model.count > "claude-".count && !model.contains(where: \.isWhitespace))
    }

    public static func suggestions(matching query: String, including extraModels: [String] = []) -> [String] {
        let candidates = (knownModels + extraModels.filter(isValid)).reduce(into: [String]()) { result, model in
            if !result.contains(model) { result.append(model) }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return candidates }
        let matches = candidates.filter { model in
            model.lowercased().contains(needle) || title(for: model).lowercased().contains(needle)
        }
        return matches.filter { $0.lowercased().hasPrefix(needle) } + matches.filter { !$0.lowercased().hasPrefix(needle) }
    }

    public static func title(for model: String) -> String {
        AgentModel(rawValue: model)?.title ?? model
    }

    public static func detail(for model: String) -> String {
        AgentModel(rawValue: model) != nil ? "Latest" : "Pinned"
    }
}
