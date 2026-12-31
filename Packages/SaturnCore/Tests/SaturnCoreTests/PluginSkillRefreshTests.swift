import Foundation
import Testing
@testable import SaturnCore

@Suite(.serialized) @MainActor struct PluginSkillRefreshTests {
    private struct Setup {
        let root: URL
        let repo: URL
        let release: URL
        let log: URL
        let paths: AppPaths
        let options: HostOptions

        var settings: URL { repo.appending(path: ".claude/settings.json") }

        func enable(_ plugins: String) throws {
            try "{\"enabledPlugins\":{\(plugins)}}".write(to: settings, atomically: true, encoding: .utf8)
        }

        func letClaudeAnswer() throws { try Data().write(to: release) }

        func listCalls() -> Int {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").count
        }

        func start() async throws -> SaturnHost {
            try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options)
        }

        func delete() { try? FileManager.default.removeItem(at: root) }
    }

    private func makeSetup() async throws -> Setup {
        let root = DaemonTestPaths.shortDirectory("plugref")
        let repo = root.appending(path: "repo", directoryHint: .isDirectory)
        let install = root.appending(path: "install", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo.appending(path: ".claude"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: install.appending(path: "skills/review"), withIntermediateDirectories: true)
        try "---\nname: review\n---\n".write(to: install.appending(path: "skills/review/SKILL.md"), atomically: true, encoding: .utf8)
        let git = GitClient(executable: try #require(ToolLocator().locate("git")), runner: CommandRunner())
        try await git.run(["init", "-b", "main"], in: repo)

        let release = root.appending(path: "release")
        let log = root.appending(path: "claude.log")
        let claude = root.appending(path: "fake-claude")
        let listing = #"[{"id":"demo@market","enabled":true,"installPath":"\#(install.path)","projectPath":"\#(realPath(of: repo))","projectEnabled":true}]"#
        try """
        #!/bin/sh
        if [ "$1" = "plugin" ] && [ "$2" = "list" ]; then
          echo "$*" >> '\(log.path)'
          while [ ! -f '\(release.path)' ]; do sleep 0.02; done
          echo '\(listing)'
          exit 0
        fi
        echo '{}'
        """.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        var options = HostOptions()
        options.claudeExecutable = claude
        let paths = AppPaths(root: root.appending(path: "daemon", directoryHint: .isDirectory))
        return Setup(root: root, repo: repo, release: release, log: log, paths: paths, options: options)
    }

    @Test func aPluginDisabledDuringTheRefreshStaysDisabled() async throws {
        let setup = try await makeSetup()
        defer { setup.delete() }
        try setup.enable(#""demo@market":true"#)
        let host = try await setup.start()
        let id = try #require(try host.database.openProject(at: setup.repo).id)
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        try await waitUntil(timeout: .seconds(30)) { setup.listCalls() == 1 }

        try setup.enable("")
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        try setup.letClaudeAnswer()
        try await Task.sleep(for: .seconds(1))

        #expect(host.pluginSkillCache[id] == [])
        #expect(setup.listCalls() == 1)
        await host.stop()
    }

    @Test func aPluginChangeDuringTheRefreshIsListedAgain() async throws {
        let setup = try await makeSetup()
        defer { setup.delete() }
        try setup.enable(#""old@market":true"#)
        let host = try await setup.start()
        let id = try #require(try host.database.openProject(at: setup.repo).id)
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        try await waitUntil(timeout: .seconds(30)) { setup.listCalls() == 1 }

        try setup.enable(#""demo@market":true"#)
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        try setup.letClaudeAnswer()

        try await waitUntil(timeout: .seconds(30)) { host.pluginSkillCache[id] == ["demo:review"] }
        #expect(setup.listCalls() == 2)
        await host.stop()
    }

    @Test func aRestartedDaemonListsThePluginsAgain() async throws {
        let setup = try await makeSetup()
        defer { setup.delete() }
        try setup.enable(#""demo@market":true"#)
        try setup.letClaudeAnswer()
        for _ in 0..<2 {
            let host = try await setup.start()
            let id = try #require(try host.database.openProject(at: setup.repo).id)
            _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
            try? await waitUntil(timeout: .seconds(15)) { host.pluginSkillCache[id] == ["demo:review"] }
            #expect(host.pluginSkillCache[id] == ["demo:review"])
            await host.stop()
        }
        #expect(setup.listCalls() == 2)
    }
}
