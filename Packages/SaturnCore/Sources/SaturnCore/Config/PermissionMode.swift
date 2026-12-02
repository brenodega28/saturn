import Foundation

public enum PermissionMode: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case supervised
    case autoAcceptEdits = "auto_accept_edits"
    case auto
    case fullAccess = "full_access"

    public static let standard: PermissionMode = .auto

    public var id: Self { self }

    public var claudeFlag: String {
        switch self {
        case .supervised: "default"
        case .autoAcceptEdits: "acceptEdits"
        case .auto: "auto"
        case .fullAccess: "bypassPermissions"
        }
    }

    public var launchFlag: String {
        self == .supervised ? "dontAsk" : claudeFlag
    }

    public var title: String {
        switch self {
        case .supervised: "Supervised"
        case .autoAcceptEdits: "Auto-accept edits"
        case .auto: "Auto"
        case .fullAccess: "Full access"
        }
    }

    public var detail: String {
        switch self {
        case .supervised: "Ask before commands and file changes."
        case .autoAcceptEdits: "Auto-approve edits, ask before other actions."
        case .auto: "Claude approves routine actions; others still ask."
        case .fullAccess: "Allow commands and edits without prompts."
        }
    }

    public var fallback: PermissionMode? {
        switch self {
        case .fullAccess: .auto
        case .auto: .supervised
        case .autoAcceptEdits, .supervised: nil
        }
    }

    public var isSupervised: Bool { self == .supervised }

    public func refused(byStartedMode started: String?) -> Bool {
        guard fallback != nil, let started else { return false }
        return started != launchFlag
    }

    public func refused(byExitMessage message: String) -> Bool {
        guard fallback != nil else { return false }
        let text = message.lowercased()
        let names = self == .fullAccess
            ? ["bypasspermissions", "bypass permissions", "dangerously-skip-permissions"]
            : ["auto mode", "permission mode auto", "--permission-mode auto", "\"auto\""]
        return names.contains(where: text.contains)
            && ["disabled", "not available", "unavailable", "not allowed", "cannot be used", "isn't available", "not supported"].contains(where: text.contains)
    }

    public func fallbackNotice(reason: String) -> String {
        "Running in \((fallback ?? self).title) mode: Claude Code refused \(title) (\(reason))."
    }
}
