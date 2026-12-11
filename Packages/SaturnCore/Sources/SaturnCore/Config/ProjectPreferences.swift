import Foundation
import Yams

public struct ProjectPreferences: Sendable, Hashable, Codable {
    public static let fileName = "project.yaml"
    public static let defaultBranchPrefix = "crew"

    public var baseBranch: String?
    public var branchPrefix: String
    public var defaultWorkflow: String?
    public var approvePlans: Bool
    public var roleModels: [String: String]
    public var rolePermissionModes: [String: PermissionMode]

    public init(
        baseBranch: String? = nil, branchPrefix: String = ProjectPreferences.defaultBranchPrefix,
        defaultWorkflow: String? = nil, approvePlans: Bool = true, roleModels: [String: String] = [:],
        rolePermissionModes: [String: PermissionMode] = [:]
    ) {
        self.baseBranch = baseBranch
        self.branchPrefix = branchPrefix
        self.defaultWorkflow = defaultWorkflow
        self.approvePlans = approvePlans
        self.roleModels = Self.cleanRoleModels(roleModels)
        self.rolePermissionModes = rolePermissionModes
    }

    enum CodingKeys: String, CodingKey {
        case baseBranch = "base_branch"
        case branchPrefix = "branch_prefix"
        case defaultWorkflow = "default_workflow"
        case approvePlans = "approve_plans"
        case roleModels = "role_models"
        case rolePermissionModes = "role_permission_modes"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.baseBranch = try container.decodeIfPresent(String.self, forKey: .baseBranch)?.nilIfBlank
        self.branchPrefix = Self.cleanPrefix(try container.decodeIfPresent(String.self, forKey: .branchPrefix))
        self.defaultWorkflow = try container.decodeIfPresent(String.self, forKey: .defaultWorkflow)?.nilIfBlank
        self.approvePlans = try container.decodeIfPresent(Bool.self, forKey: .approvePlans) ?? true
        self.roleModels = Self.cleanRoleModels((try? container.decodeIfPresent([String: String].self, forKey: .roleModels)) ?? [:])
        let modes = (try? container.decodeIfPresent([String: String].self, forKey: .rolePermissionModes)) ?? [:]
        self.rolePermissionModes = modes.compactMapValues(PermissionMode.init(rawValue:))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(baseBranch, forKey: .baseBranch)
        try container.encode(branchPrefix, forKey: .branchPrefix)
        try container.encodeIfPresent(defaultWorkflow, forKey: .defaultWorkflow)
        try container.encode(approvePlans, forKey: .approvePlans)
        if !roleModels.isEmpty { try container.encode(roleModels, forKey: .roleModels) }
        if !rolePermissionModes.isEmpty { try container.encode(rolePermissionModes.mapValues(\.rawValue), forKey: .rolePermissionModes) }
    }

    static func cleanRoleModels(_ models: [String: String]) -> [String: String] {
        models.compactMapValues(\.nilIfBlank)
    }

    public func model(for kind: AgentKind) -> String? {
        Self.value(for: kind, in: roleModels).flatMap { ModelCatalog.isValid($0) ? $0 : nil }
    }

    public func permissionMode(for kind: AgentKind) -> PermissionMode? {
        Self.value(for: kind, in: rolePermissionModes)
    }

    public func role(for kind: AgentKind) -> RoleDefinition {
        var role = kind.builtInRole
        if let model = model(for: kind) { role.model = model }
        if let mode = permissionMode(for: kind) { role.permissionMode = mode }
        return role
    }

    public func settingModel(_ model: String?, for kind: AgentKind) -> ProjectPreferences {
        var copy = self
        copy.roleModels = Self.setting(model?.nilIfBlank, for: kind, in: roleModels)
        return copy
    }

    public func settingPermissionMode(_ mode: PermissionMode, for kind: AgentKind) -> ProjectPreferences {
        var copy = self
        copy.rolePermissionModes = Self.setting(mode == .standard ? nil : mode, for: kind, in: rolePermissionModes)
        return copy
    }

    public var usesLegacyAgentNames: Bool {
        let legacy = Set(AgentKind.legacyAliases.keys)
        return !legacy.isDisjoint(with: roleModels.keys) || !legacy.isDisjoint(with: rolePermissionModes.keys)
    }

    public var withCanonicalAgentNames: ProjectPreferences {
        var copy = self
        copy.roleModels = Self.canonical(roleModels)
        copy.rolePermissionModes = Self.canonical(rolePermissionModes)
        return copy
    }

    static func value<Value>(for kind: AgentKind, in values: [String: Value]) -> Value? {
        values[kind.rawValue] ?? kind.legacyIDs.lazy.compactMap { values[$0] }.first
    }

    static func setting<Value>(_ value: Value?, for kind: AgentKind, in values: [String: Value]) -> [String: Value] {
        var values = values
        for legacy in kind.legacyIDs {
            guard let shared = values.removeValue(forKey: legacy) else { continue }
            for sibling in AgentKind.chatOwners where sibling != kind && sibling.legacyIDs.contains(legacy) && values[sibling.rawValue] == nil {
                values[sibling.rawValue] = shared
            }
        }
        values[kind.rawValue] = value
        return values
    }

    static func canonical<Value>(_ values: [String: Value]) -> [String: Value] {
        var result = values.filter { AgentKind.legacyAliases[$0.key] == nil }
        for kind in AgentKind.chatOwners where result[kind.rawValue] == nil {
            if let value = kind.legacyIDs.lazy.compactMap({ values[$0] }).first { result[kind.rawValue] = value }
        }
        return result
    }

    public static func cleanPrefix(_ prefix: String?) -> String {
        let trimmed = (prefix ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
        return trimmed.isEmpty ? defaultBranchPrefix : trimmed
    }

    public static func file(in repository: URL) -> URL {
        ProjectConfig.directory(in: repository).appending(path: fileName)
    }

    public static func load(repository: URL) -> ProjectPreferences {
        guard let text = try? String(contentsOf: file(in: repository), encoding: .utf8) else { return ProjectPreferences() }
        return parse(text)
    }

    public static func parse(_ text: String) -> ProjectPreferences {
        (try? YAMLDecoder().decode(ProjectPreferences.self, from: text)) ?? ProjectPreferences()
    }
}

extension ProjectConfigLoader {
    public static func write(_ preferences: ProjectPreferences, repository: URL) throws {
        try writeYAML(preferences, to: ProjectPreferences.file(in: repository))
    }
}

public enum ModelChoiceEdit {
    public static func settingRoleModel(_ model: String, for kind: AgentKind, inPreferences text: String?) throws -> String {
        let current = try text?.nilIfBlank.map { try YAMLDecoder().decode(ProjectPreferences.self, from: $0) } ?? ProjectPreferences()
        return try ProjectConfigLoader.encodeYAML(current.settingModel(model, for: kind))
    }

    public static func settingProfileModel(_ model: String, inProfile text: String) throws -> String {
        var profile = try YAMLDecoder().decode(AgentProfile.self, from: text)
        profile.model = model.nilIfBlank
        return try ProjectConfigLoader.encodeYAML(profile)
    }
}

public enum PermissionModeEdit {
    public static func settingRoleMode(_ mode: PermissionMode, for kind: AgentKind, inPreferences text: String?) throws -> String {
        let current = try text?.nilIfBlank.map { try YAMLDecoder().decode(ProjectPreferences.self, from: $0) } ?? ProjectPreferences()
        return try ProjectConfigLoader.encodeYAML(current.settingPermissionMode(mode, for: kind))
    }

    public static func settingProfileMode(_ mode: PermissionMode, inProfile text: String) throws -> String {
        var profile = try YAMLDecoder().decode(AgentProfile.self, from: text)
        profile.permissionMode = mode
        return try ProjectConfigLoader.encodeYAML(profile)
    }
}

extension GitClient {
    public func baseBranch(of repository: URL) async throws -> String? {
        if let preferred = ProjectPreferences.load(repository: repository).baseBranch,
           (try? await hasCommit("refs/heads/\(preferred)", in: repository)) == true {
            return preferred
        }
        return try await currentBranch(in: repository)
    }
}

extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
