import SwiftUI

public enum BadgeProvider: String, Sendable, Hashable, CaseIterable {
    case claude
    case antigravity

    public var title: String {
        switch self {
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "sparkle"
        case .antigravity: "arrow.up.forward.circle"
        }
    }

    var tint: Color {
        switch self {
        case .claude: Color(red: 0.80, green: 0.42, blue: 0.27)
        case .antigravity: Color(red: 0.30, green: 0.52, blue: 0.92)
        }
    }

    public static func forModel(_ id: String) -> BadgeProvider {
        id.hasPrefix("agy:") ? .antigravity : .claude
    }

    public static func parse(_ name: String) -> BadgeProvider? {
        switch name {
        case "claude", "claude-code": .claude
        case "antigravity": .antigravity
        default: nil
        }
    }

    public static func ordered(models: [String]) -> [BadgeProvider] {
        var seen: [BadgeProvider] = []
        for model in models {
            let provider = forModel(model)
            if !seen.contains(provider) { seen.append(provider) }
        }
        return seen
    }

    public static func ordered(names: [String], fallbackModels: [String]) -> [BadgeProvider] {
        var seen: [BadgeProvider] = []
        for provider in names.compactMap(parse) where !seen.contains(provider) { seen.append(provider) }
        return seen.isEmpty ? ordered(models: fallbackModels) : seen
    }
}

public struct ProviderBadge: View {
    let provider: BadgeProvider

    public init(_ provider: BadgeProvider) { self.provider = provider }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: provider.symbol).font(.system(size: 8.5, weight: .bold))
            Text(provider.title).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(provider.tint)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(provider.tint.opacity(0.14), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(provider.title) models")
    }
}

public struct ProviderBadges: View {
    let providers: [BadgeProvider]

    public init(_ providers: [BadgeProvider]) { self.providers = providers }

    public init(models: [String]) { self.providers = BadgeProvider.ordered(models: models) }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(providers, id: \.self) { ProviderBadge($0) }
        }
    }
}
