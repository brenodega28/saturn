import Foundation
import Yams

enum PushPermissionMigration {
    static let savedCommanderLevels: [PermissionCapability: PermissionLevel] = [
        .editFiles: .allow, .runShell: .allow, .network: .allow, .installPackages: .ask, .gitPush: .never, .riskyCommands: .ask,
    ]

    static let notice = MigrationNotice(
        file: "\(ProjectConfig.directoryName)/\(PermissionsConfig.fileName)",
        message: "The Commander now asks before git push instead of never pushing, the new built-in default"
    )

    static func migrate(repository: URL) throws -> [MigrationNotice] {
        let file = PermissionsConfig.file(in: repository)
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let config = try? YAMLDecoder().decode(PermissionsConfig.self, from: text),
              let migrated = migrated(config) else { return [] }
        try ProjectConfigLoader.write(migrated, repository: repository)
        return [notice]
    }

    static func migrated(_ config: PermissionsConfig) -> PermissionsConfig? {
        guard config.version == nil,
              let index = config.profiles.firstIndex(where: isSavedBuiltInCommander) else { return nil }
        var config = config
        config.profiles[index].levels[.gitPush] = .ask
        config.version = PermissionsConfig.currentVersion
        return config
    }

    static func isSavedBuiltInCommander(_ profile: PermissionProfileDefinition) -> Bool {
        profile.id == AgentKind.commander.permissionProfileID && profile.name == AgentKind.commander.name
            && profile.levels == savedCommanderLevels && profile.extraCommands.isEmpty
    }
}
