import Foundation
import Testing
import Yams
@testable import SaturnCore

@Suite struct PushPermissionMigrationTests {
    static func savedBuiltIns() -> PermissionsConfig {
        var config = PermissionsConfig(version: nil)
        let index = config.profiles.firstIndex { $0.id == "commander" }!
        config.profiles[index].levels = PushPermissionMigration.savedCommanderLevels
        return config
    }

    static func repository(with config: PermissionsConfig) throws -> URL {
        let repo = FileManager.default.temporaryDirectory.appending(path: "push-migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: repo), withIntermediateDirectories: true)
        try ProjectConfigLoader.write(config, repository: repo)
        return repo
    }

    static func stored(in repo: URL) throws -> PermissionsConfig {
        try YAMLDecoder().decode(PermissionsConfig.self, from: String(contentsOf: PermissionsConfig.file(in: repo), encoding: .utf8))
    }

    @Test func aSavedBuiltInCommanderProfileNowAsksToPush() throws {
        let repo = try Self.repository(with: Self.savedBuiltIns())
        defer { try? FileManager.default.removeItem(at: repo) }
        let notices = try RoleMigration.migrate(repository: repo)
        #expect(notices.count == 1)
        let stored = try Self.stored(in: repo)
        #expect(stored.version == PermissionsConfig.currentVersion)
        #expect(stored.profile("commander")?.levels == PermissionsConfig.commanderLevels)
        #expect(stored.profile("developer")?.level(.gitPush) == .never)
        #expect(ProjectConfigLoader.load(repository: repo).permissions.resolve(for: .commander).level(.gitPush) == .ask)
        #expect(try RoleMigration.migrate(repository: repo).isEmpty)
    }

    @Test func aCustomizedCommanderProfileIsLeftAlone() throws {
        var config = Self.savedBuiltIns()
        let index = config.profiles.firstIndex { $0.id == "commander" }!
        config.profiles[index].levels[.network] = .ask
        let repo = try Self.repository(with: config)
        defer { try? FileManager.default.removeItem(at: repo) }
        let before = try String(contentsOf: PermissionsConfig.file(in: repo), encoding: .utf8)
        #expect(try RoleMigration.migrate(repository: repo).isEmpty)
        #expect(try String(contentsOf: PermissionsConfig.file(in: repo), encoding: .utf8) == before)
        #expect(try Self.stored(in: repo).profile("commander")?.level(.gitPush) == .never)
    }

    @Test func aGeneralNeverPushIsAlwaysTheUsersChoice() {
        var config = Self.savedBuiltIns()
        config.profiles[config.profiles.firstIndex { $0.id == "commander" }!].levels = PermissionsConfig.commanderLevels
        config.profiles.append(PermissionProfileDefinition(id: "general", name: "General", levels: PushPermissionMigration.savedCommanderLevels))
        #expect(PushPermissionMigration.migrated(config) == nil)
    }

    @Test func aVersionedFileIsNeverMigratedAgain() {
        var config = Self.savedBuiltIns()
        config.version = PermissionsConfig.currentVersion
        #expect(PushPermissionMigration.migrated(config) == nil)
    }

    @Test func newConfigsAreWrittenWithTheCurrentVersion() throws {
        #expect(PermissionsConfig().version == PermissionsConfig.currentVersion)
        let yaml = try YAMLEncoder().encode(PermissionsConfig())
        #expect(try YAMLDecoder().decode(PermissionsConfig.self, from: yaml).version == PermissionsConfig.currentVersion)
        #expect(try YAMLDecoder().decode(PermissionsConfig.self, from: "profiles: []\n").version == nil)
    }
}
