import Foundation
import Testing
@testable import SaturnCore

@MainActor @Suite struct PushBlockTests {
    private struct Setup {
        let harness: AgentHarness
        let outside: URL
        var repository: URL { harness.repo.root }
        var worktree: URL { repository.appending(path: ".crew/bo") }

        @MainActor static func make() async throws -> Setup {
            let harness = try await AgentHarness.make()
            let outside = FileManager.default.temporaryDirectory.appending(path: "saturn-push-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            let setup = Setup(harness: harness, outside: outside)
            for name in ["origin", "mirror"] { try await setup.git(["init", "-q", "--bare", setup.bare(name)], in: outside) }
            try await setup.git(["remote", "add", "origin", setup.bare("origin")], in: setup.repository)
            try await setup.git(["remote", "add", "mirror", setup.bare("origin")], in: setup.repository)
            try await setup.git(["remote", "set-url", "--push", "mirror", setup.bare("mirror")], in: setup.repository)
            try await setup.git(["worktree", "add", "-q", "-b", "bo", setup.worktree.path], in: setup.repository)
            return setup
        }

        func bare(_ name: String) -> String { outside.appending(path: "\(name).git").path }

        @MainActor func environment(for kind: AgentKind) throws -> [String: String] {
            let agent = try harness.database.insert(Agent(
                projectId: #require(harness.project.id), role: kind.rawValue, name: "Bo \(UUID().uuidString)", worktreePath: worktree.path,
                status: .idle, model: "opus", task: "", createdAt: .now, updatedAt: .now
            ))
            return try harness.runtime.launchEnvironment(for: agent)
        }

        @discardableResult
        func shell(_ command: String, in directory: URL, environment: [String: String]) async throws -> CommandResult {
            try await CommandRunner(environment: environment).run(URL(filePath: "/bin/sh"), ["-c", command], in: directory)
        }

        @discardableResult
        func git(_ arguments: [String], in directory: URL) async throws -> String {
            try await harness.repo.git.run(arguments, in: directory)
        }

        func pushedBranches(_ name: String) async throws -> String {
            try await git(["for-each-ref", "--format=%(refname:short)"], in: URL(filePath: bare(name))).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        @MainActor func remove() {
            try? FileManager.default.removeItem(at: outside)
            harness.cleanUp()
        }
    }

    @Test(arguments: [AgentKind.builder, .checker, .pilot, .merger])
    func pushesFailHoweverTheyStart(_ kind: AgentKind) async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let environment = try setup.environment(for: kind)
        try "git push origin HEAD:script\n".write(to: setup.worktree.appending(path: "run.sh"), atomically: true, encoding: .utf8)
        for command in [
            "git push origin HEAD:plain", "git push --no-verify origin HEAD:unverified", "git push '\(setup.bare("origin"))' HEAD:path",
            "git -c alias.p=push p origin HEAD:alias", "echo 'git push origin HEAD:piped' | sh", "sh run.sh", "bash -c '{git,push,origin,HEAD:brace}'",
            "python3 -c 'import subprocess, sys; sys.exit(subprocess.call([\"git\", \"push\", \"origin\", \"HEAD:python\"]))'",
            "cd ../.. && git push origin HEAD:main",
        ] {
            let result = try await setup.shell(command, in: setup.worktree, environment: environment)
            #expect(!result.succeeded, "\(command)")
        }
        #expect(try await setup.pushedBranches("origin").isEmpty)
    }

    @Test func aSeparatePushAddressIsBlockedWhereGitSupportsConfiguredHooks() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let environment = try setup.environment(for: .builder)
        let supported = try await setup.shell("git -c hook.probe.event=pre-push -c hook.probe.command=true hook list pre-push", in: setup.worktree, environment: environment).succeeded
        guard supported else { return }
        let result = try await setup.shell("git push mirror HEAD:bo", in: setup.worktree, environment: environment)
        #expect(!result.succeeded)
        #expect(result.standardError.contains("Saturn never lets agents push"))
        #expect(try await setup.pushedBranches("mirror").isEmpty)
    }

    @Test func otherGitWorkAndOtherRepositoriesAreUntouched() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let environment = try setup.environment(for: .builder)
        let hook = setup.repository.appending(path: ".git/hooks/pre-commit")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\ntouch '\(setup.outside.path)/hook-ran'\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let identity = "-c user.name=Bo -c user.email=bo@localhost"
        for command in [
            "git fetch origin", "git \(identity) commit -q --allow-empty -m work",
            "git init -q '\(setup.outside.path)/fixture' && cd '\(setup.outside.path)/fixture' && git \(identity) commit -q --allow-empty -m f && git push -q '\(setup.bare("mirror"))' HEAD:fixture",
        ] {
            let result = try await setup.shell(command, in: setup.worktree, environment: environment)
            #expect(result.succeeded, "\(command): \(result.standardError)")
        }
        #expect(FileManager.default.fileExists(atPath: setup.outside.appending(path: "hook-ran").path))
        #expect(try await setup.pushedBranches("mirror") == "fixture")
        try await setup.git(["push", "-q", "origin", "HEAD:refs/heads/saturn"], in: setup.repository)
        #expect(try await setup.pushedBranches("origin") == "saturn")
    }

    @Test(arguments: [AgentKind.commander, .general])
    func agentsThatMayAskToPushKeepTheirEnvironment(_ kind: AgentKind) async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        #expect(try setup.environment(for: kind)["GIT_CONFIG_COUNT"] == nil)
    }

    @Test func checksAndSetupScriptsCannotPushEither() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let environment = setup.harness.runtime.setupEnvironment(projectId: try #require(setup.harness.project.id))
        let result = try await setup.shell("git push origin HEAD:check", in: setup.worktree, environment: environment)
        #expect(!result.succeeded)
        #expect(try await setup.pushedBranches("origin").isEmpty)
    }

    @Test func worksWithOddPathsLinkedCheckoutsAndExistingGitSettings() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let odd = setup.outside.appending(path: "my [odd] *repo?")
        let linked = setup.outside.appending(path: "linked")
        try await setup.git(["clone", "-q", setup.repository.path, odd.path], in: setup.outside)
        try await setup.git(["worktree", "add", "-q", "-b", "linked", linked.path], in: odd)
        var base = setup.harness.runtime.processEnvironment
        base.merge(["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "saturn.kept", "GIT_CONFIG_VALUE_0": "yes"]) { _, new in new }
        let block = PushBlock(settingsFile: setup.outside.appending(path: "settings/block.gitconfig"))
        for project in [odd, linked] {
            let environment = try block.environment(blocking: project, in: base)
            for directory in [odd, linked] {
                #expect(try await !setup.shell("git push '\(setup.bare("mirror"))' HEAD:odd", in: directory, environment: environment).succeeded)
                #expect(try await setup.shell("git config saturn.kept", in: directory, environment: environment).standardOutput == "yes\n")
            }
        }
        #expect(try await setup.pushedBranches("mirror").isEmpty)
        #expect(try block.environment(blocking: setup.outside, in: base) == base)
    }
}
