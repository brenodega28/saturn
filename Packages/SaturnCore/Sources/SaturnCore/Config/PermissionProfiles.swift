import Foundation

public enum PermissionLevel: String, Sendable, Hashable, Codable, CaseIterable {
    case allow
    case ask
    case never

    public var title: String {
        switch self {
        case .allow: "Allow"
        case .ask: "Ask"
        case .never: "Never"
        }
    }
}

public enum PermissionCapability: String, Sendable, Hashable, Codable, CaseIterable {
    case editFiles = "edit_files"
    case runShell = "run_shell"
    case network
    case installPackages = "install_packages"
    case gitPush = "git_push"
    case riskyCommands = "risky_commands"
    case manageProjects = "manage_projects"
    case runApps = "run_apps"

    public static let alwaysAsk: Set<PermissionCapability> = [.manageProjects, .runApps]

    public static let configurable: [PermissionCapability] = allCases.filter { !$0.isAskedEveryTime }

    public var isAskedEveryTime: Bool { Self.alwaysAsk.contains(self) }

    public var title: String {
        switch self {
        case .editFiles: "Edit files"
        case .runShell: "Run shell"
        case .network: "Network"
        case .installPackages: "Install packages"
        case .gitPush: "Git push"
        case .riskyCommands: "Risky commands"
        case .manageProjects: "Manage projects"
        case .runApps: "Run apps"
        }
    }

    public var defaultLevel: PermissionLevel {
        self == .riskyCommands || isAskedEveryTime ? .ask : .never
    }

    public func describe(_ request: String) -> String {
        switch self {
        case .editFiles: "edit \(request)"
        case .runShell: "run `\(request)`"
        case .network: request.hasPrefix("http") ? "fetch \(request)" : "use the network: \(request)"
        case .installPackages: "install packages: `\(request)`"
        case .gitPush: "push: `\(request)`"
        case .riskyCommands: "run `\(request)`"
        case .manageProjects: "manage projects"
        case .runApps: request.prefix(1).lowercased() + request.dropFirst()
        }
    }
}

public struct PermissionProfileDefinition: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var levels: [PermissionCapability: PermissionLevel]
    public var extraCommands: [String]

    public init(id: String, name: String, levels: [PermissionCapability: PermissionLevel], extraCommands: [String] = []) {
        self.id = id
        self.name = name
        self.levels = levels
        self.extraCommands = extraCommands
    }

    public func level(_ capability: PermissionCapability) -> PermissionLevel {
        if capability.isAskedEveryTime { return .ask }
        return levels[capability] ?? capability.defaultLevel
    }

    public var hasAsk: Bool { levels.contains { !$0.key.isAskedEveryTime && $0.value == .ask } }

    enum CodingKeys: String, CodingKey {
        case id, name
        case extraCommands = "extra_commands"
    }

    struct CapabilityKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        self.extraCommands = try container.decodeIfPresent([String].self, forKey: .extraCommands) ?? []
        let levels = try decoder.container(keyedBy: CapabilityKey.self)
        var parsed: [PermissionCapability: PermissionLevel] = [:]
        for capability in PermissionCapability.configurable {
            parsed[capability] = try levels.decodeIfPresent(PermissionLevel.self, forKey: CapabilityKey(stringValue: capability.rawValue)) ?? capability.defaultLevel
        }
        self.levels = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        var levels = encoder.container(keyedBy: CapabilityKey.self)
        for capability in PermissionCapability.configurable {
            try levels.encode(level(capability), forKey: CapabilityKey(stringValue: capability.rawValue))
        }
        if !extraCommands.isEmpty { try container.encode(extraCommands, forKey: .extraCommands) }
    }
}

public struct PermissionsConfig: Sendable, Hashable, Codable {
    public static let fileName = "permissions.yaml"
    public static let defaultProfileID = "default"

    public static let currentVersion = 2

    public var version: Int?
    public var profiles: [PermissionProfileDefinition]

    public init(profiles: [PermissionProfileDefinition] = PermissionsConfig.builtIn, version: Int? = PermissionsConfig.currentVersion) {
        self.version = version
        self.profiles = profiles
    }

    public static let builtIn: [PermissionProfileDefinition] = [
        PermissionProfileDefinition(id: "developer", name: "Developer", levels: [
            .editFiles: .allow, .runShell: .allow, .network: .ask, .installPackages: .ask, .gitPush: .never, .riskyCommands: .ask,
        ]),
        PermissionProfileDefinition(id: "reviewer", name: "Reviewer", levels: [
            .editFiles: .never, .runShell: .allow, .network: .allow, .installPackages: .never, .gitPush: .never, .riskyCommands: .ask,
        ]),
        PermissionProfileDefinition(id: "tester", name: "Tester", levels: [
            .editFiles: .never, .runShell: .allow, .network: .allow, .installPackages: .never, .gitPush: .never, .riskyCommands: .ask,
        ]),
        PermissionProfileDefinition(id: AgentKind.commander.permissionProfileID, name: AgentKind.commander.name, levels: commanderLevels),
        PermissionProfileDefinition(id: AgentKind.pilot.permissionProfileID, name: AgentKind.pilot.name, levels: chatOwnerLevels),
        PermissionProfileDefinition(id: "app_testing", name: "App testing", levels: [
            .editFiles: .allow, .runShell: .allow, .network: .allow, .installPackages: .ask, .gitPush: .never, .riskyCommands: .ask,
        ], extraCommands: ["xcodegen", "open", "screencapture", "pkill", "killall"]),
    ]

    static let chatOwnerLevels: [PermissionCapability: PermissionLevel] = [
        .editFiles: .never, .runShell: .allow, .network: .allow, .installPackages: .never, .gitPush: .never, .riskyCommands: .ask,
    ]

    static let commanderLevels: [PermissionCapability: PermissionLevel] = [
        .editFiles: .allow, .runShell: .allow, .network: .allow, .installPackages: .ask, .gitPush: .ask, .riskyCommands: .ask,
    ]

    public static let generalProfile = PermissionProfileDefinition(id: General.permissionProfileID, name: AgentKind.general.name, levels: commanderLevels)

    public func generalPolicy() -> PermissionPolicy {
        PermissionPolicy(profile: profile(General.permissionProfileID) ?? Self.generalProfile, readOnly: false, writeGuard: .worktree)
    }

    public func profile(_ id: String) -> PermissionProfileDefinition? {
        if let exact = profiles.first(where: { $0.id == id }) { return exact }
        guard let kind = AgentKind(rawValue: id), kind.ownsChat else { return nil }
        return kind.legacyIDs.lazy.compactMap { legacy in profiles.first { $0.id == legacy } }.first
    }

    public func resolve(for kind: AgentKind?, readOnly: Bool = false) -> PermissionProfileDefinition {
        let id = kind?.ownsChat == true && kind?.editsInPlace != true && !readOnly ? AgentKind.builder.permissionProfileID : kind?.permissionProfileID ?? (readOnly ? "reviewer" : "developer")
        return profile(id) ?? (Self.builtIn + [Self.generalProfile]).first { $0.id == id }!
    }


    public var usesLegacyAgentNames: Bool {
        profiles.contains { AgentKind.legacyAliases[$0.id] != nil }
    }

    public var withCanonicalAgentNames: PermissionsConfig {
        var rewritten: [PermissionProfileDefinition] = []
        for profile in profiles {
            guard let kind = AgentKind.legacyAliases[profile.id] else {
                rewritten.append(profile)
                continue
            }
            let kinds: [AgentKind] = kind == .general ? [.general] : [.commander, .pilot]
            for kind in kinds where !profiles.contains(where: { $0.id == kind.rawValue }) && !rewritten.contains(where: { $0.id == kind.rawValue }) {
                var copy = profile
                copy.id = kind.rawValue
                if copy.name.caseInsensitiveCompare("lead") == .orderedSame || copy.name.lowercased().hasSuffix(" lead") { copy.name = kind.name }
                rewritten.append(copy)
            }
        }
        return PermissionsConfig(profiles: rewritten, version: version)
    }

    public func launchesReadOnly(_ kind: AgentKind?, readOnly: Bool) -> Bool {
        kind?.editsInPlace == true ? false : readOnly
    }

    public func policy(for kind: AgentKind?, readOnly: Bool, repository: String?) -> PermissionPolicy {
        let readOnly = launchesReadOnly(kind, readOnly: readOnly)
        let profile = resolve(for: kind, readOnly: readOnly)
        let refusesEdits = kind?.editsInPlace == true && profile.level(.editFiles) == .never
        return PermissionPolicy(
            profile: profile, readOnly: readOnly,
            writeGuard: refusesEdits ? repository.map { .sourceFiles(repo: $0) } : .for(kind, readOnly: readOnly, repository: repository)
        )
    }


    public static func file(in repository: URL) -> URL {
        ProjectConfig.directory(in: repository).appending(path: fileName)
    }
}

public struct PermissionPolicy: Sendable, Hashable {
    public var profile: PermissionProfileDefinition
    public var readOnly: Bool
    public var writeGuard: WriteGuard

    public init(profile: PermissionProfileDefinition, readOnly: Bool, writeGuard: WriteGuard? = nil) {
        self.profile = profile
        self.readOnly = readOnly
        self.writeGuard = writeGuard ?? (readOnly ? .allFiles : .worktree)
    }

    public func level(_ capability: PermissionCapability) -> PermissionLevel {
        if readOnly, [.editFiles, .installPackages, .gitPush].contains(capability) { return .never }
        return profile.level(capability)
    }

    public var hasAsk: Bool { PermissionCapability.configurable.contains { level($0) == .ask } }

    public var commands: [String] {
        let base = readOnly ? AgentPermissions.readOnlyCommands : AgentPermissions.commands
        var commands: [String]
        switch level(.runShell) {
        case .allow: commands = base.filter { !AgentPermissions.installCommands.contains($0) }
        case .ask: commands = AgentPermissions.inspectionCommands
        case .never: commands = []
        }
        if level(.installPackages) == .allow { commands += AgentPermissions.installCommands }
        if level(.gitPush) == .allow { commands.append("git push") }
        return commands + (level(.runShell) == .never ? [] : profile.extraCommands)
    }

    public func assess(tool: String, input: JSONValue?, directory: String? = nil) -> PermissionAssessment? {
        switch tool {
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            let path = input?["file_path"]?.string ?? input?["notebook_path"]?.string ?? "a file"
            let needs = TempPaths.isTemp(path, excluding: directory) ? [] : [PermissionNeed(capability: .editFiles, rule: "edit files", command: path)]
            return PermissionAssessment(request: path, needs: needs)
        case "WebFetch":
            let url = input?["url"]?.string ?? "the web"
            let host = URL(string: url)?.host() ?? url
            return PermissionAssessment(request: url, needs: [PermissionNeed(capability: .network, rule: "fetch from \(host)", command: url)])
        case "WebSearch":
            let request = "search “\(input?["query"]?.string ?? "")”"
            return PermissionAssessment(request: request, needs: [PermissionNeed(capability: .network, rule: "web search", command: request)])
        case "Bash", "Monitor":
            guard let command = input?["command"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else { return nil }
            return PermissionAssessment(request: command, needs: shellNeeds(command, directory: directory))
        default:
            return nil
        }
    }

    public func shellNeeds(_ command: String, directory: String? = nil) -> [PermissionNeed] {
        ShellRisk.needs(ofLine: command, guard: writeGuard, directory: directory)
            .filter { need in
                !profile.extraCommands.contains { Self.matches(need.command, $0) }
                    && !(need.capability == .runShell && covers(need.command))
            }
    }

    public func allowsWithoutAsking(tool: String, input: JSONValue?, directory: String? = nil) -> Bool {
        guard AgentPermissions.shellTools.contains(tool), let assessment = assess(tool: tool, input: input, directory: directory) else { return false }
        return assessment.needs.allSatisfy { $0.capability == .runShell && level(.runShell) == .allow }
    }

    public var hasBash: Bool { level(.runShell) != .never || !commands.isEmpty }

    public func covers(_ command: String) -> Bool {
        commands.contains { Self.matches(command, $0) }
    }

    static func matches(_ command: String, _ prefix: String) -> Bool {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return command == prefix || command.hasPrefix(prefix + " ")
    }
}

public struct PermissionAssessment: Sendable, Hashable {
    public var request: String
    public var needs: [PermissionNeed]
}
