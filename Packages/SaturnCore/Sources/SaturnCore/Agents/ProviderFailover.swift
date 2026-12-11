import Foundation

extension AgentProvider {
    public var other: AgentProvider {
        switch self {
        case .claude: .antigravity
        case .antigravity: .claude
        }
    }

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .antigravity: "Antigravity"
        }
    }
}

public struct ProviderLimit: Codable, Sendable, Hashable {
    public var provider: AgentProvider
    public var until: Date
    public var reason: String?

    public init(provider: AgentProvider, until: Date, reason: String? = nil) {
        self.provider = provider
        self.until = until
        self.reason = reason
    }

    public func isActive(at now: Date = .now) -> Bool {
        until > now
    }
}

public enum ProviderFailover {
    public static func fallbackModel(
        from model: String,
        to target: AgentProvider,
        availableAntigravityModels: [ModelOption]? = nil
    ) -> String {
        let slug = ModelCatalog.cliModelName(for: model).lowercased()
        switch target {
        case .antigravity:
            let pool = (availableAntigravityModels?.isEmpty == false)
                ? availableAntigravityModels!
                : AntigravityModels.defaultModels
            let preferred: [String]
            if slug.contains("haiku") {
                preferred = ["agy:gemini-4-hydrogen-low", "agy:gemini-4-carbon-low", "agy:claude-sonnet-5-5-low"]
            } else if slug.contains("sonnet") {
                preferred = ["agy:claude-sonnet-5-5-medium", "agy:gemini-4-carbon-medium", "agy:gemini-4-neon-medium"]
            } else {
                preferred = ["agy:claude-opus-5-5-high", "agy:gemini-4-neon-high", "agy:gemini-4-neon-medium"]
            }
            if let match = preferred.first(where: { id in pool.contains(where: { $0.id == id }) }) {
                return match
            }
            return pool.first?.id ?? AntigravityModels.defaultModels[0].id

        case .claude:
            if slug.contains("opus") || slug.contains("neon") || slug.contains("orchestrator") {
                return AgentModel.opus.rawValue
            }
            if slug.contains("hydrogen") || slug.contains("flash") {
                return AgentModel.haiku.rawValue
            }
            return AgentModel.sonnet.rawValue
        }
    }

    public static func isLimitMessage(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard !lower.isEmpty else { return false }
        let markers = [
            "rate limit",
            "rate_limit",
            "too many requests",
            "quota",
            "resource_exhausted",
            "hit your limit",
            "usage limit",
            "limit reached",
            "out of extra usage",
            "exceeded your current quota",
            "429",
        ]
        return markers.contains { lower.contains($0) }
    }

    public static func handoffTurn(
        from source: AgentProvider,
        to target: AgentProvider,
        newModelTitle: String,
        transcript: Transcript,
        currentTurn: AgentTurn,
        maxHistoryChars: Int = 8_000
    ) -> AgentTurn {
        let exchanges = recentExchanges(from: transcript, excludingLastUserText: currentTurn.text, maxChars: maxHistoryChars)
        guard !exchanges.isEmpty else { return currentTurn }
        let note = """
        Saturn note (not written by the user): \(source.displayName) reached its subscription limit, so Saturn automatically moved this session to \(target.displayName) (\(newModelTitle)). Here is the recent conversation so far for continuity:

        \(exchanges)

        ---
        Continue helping with the latest message below:

        \(currentTurn.text)
        """
        return AgentTurn(note, images: currentTurn.images, messageId: currentTurn.messageId)
    }

    public static func switchSummary(
        from source: AgentProvider,
        to target: AgentProvider,
        newModelTitle: String
    ) -> String {
        "\(source.displayName) reached its limit — automatically switched to \(target.displayName) (\(newModelTitle))."
    }

    static func recentExchanges(
        from transcript: Transcript,
        excludingLastUserText currentText: String,
        maxChars: Int
    ) -> String {
        var pairs: [String] = []
        var hasAssistantReply = false
        for entry in transcript.entries {
            switch entry.content {
            case .user(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { pairs.append("User: \(trimmed)") }
            case .assistant(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    hasAssistantReply = true
                    pairs.append("Assistant: \(trimmed)")
                }
            case .notice(.cleared, _):
                pairs.removeAll()
                hasAssistantReply = false
            default:
                break
            }
        }
        guard hasAssistantReply else { return "" }
        let trimmedCurrent = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = pairs.last, last == "User: \(trimmedCurrent)" {
            pairs.removeLast()
        }
        guard !pairs.isEmpty else { return "" }

        var selected: [String] = []
        var total = 0
        for item in pairs.reversed() {
            let cost = item.count + 2
            if total + cost > maxChars, !selected.isEmpty { break }
            selected.append(item)
            total += cost
        }
        return selected.reversed().joined(separator: "\n\n")
    }
}
