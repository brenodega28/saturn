import Foundation
import Synchronization
import Testing
@testable import SaturnCore

@Suite struct ChatOwnerWriteGuardTests {
    static let gitignore = "build/\nnode_modules/\n*.xcodeproj\n.build/\n"

    struct Repo {
        let test: TestRepository
        let root: String

        var owner: PermissionPolicy { PermissionsConfig().policy(for: .pilot, readOnly: true, repository: root) }
        var reviewer: PermissionPolicy { PermissionsConfig().policy(for: .checker, readOnly: true, repository: root) }

        func asks(_ command: String, _ policy: PermissionPolicy? = nil, in subdirectory: String? = nil) -> [String] {
            let policy = policy ?? owner
            let directory = subdirectory.map { root + "/" + $0 } ?? root
            return policy.shellNeeds(command, directory: directory).filter { policy.level($0.capability) != .allow }.map(\.rule)
        }

        func risky(_ command: String) -> [PermissionNeed] {
            owner.shellNeeds(command, directory: root).filter { $0.capability == .riskyCommands }
        }
    }

    static func makeRepo() async throws -> Repo {
        let test = try await TestRepository.make()
        let root = realPath(of: test.root)
        let files = [
            ".gitignore": gitignore, "AGENTS.md": "# Agents\n", "Sources/App/a.swift": "let a = 1\n", "web/package.json": "{}\n",
        ]
        for (path, text) in files {
            let url = test.root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try await test.git.run(["add", "."], in: test.root)
        try await test.git.run(["commit", "-m", "Layout"], in: test.root)
        try FileManager.default.createDirectory(at: test.root.appending(path: "build"), withIntermediateDirectories: true)
        return Repo(test: test, root: root)
    }

    @Test func thePilotAloneGetsTheSourceOnlyGuard() {
        let config = PermissionsConfig()
        #expect(config.policy(for: .pilot, readOnly: true, repository: "/r").writeGuard == .sourceFiles(repo: "/r"))
        #expect(config.policy(for: .checker, readOnly: true, repository: "/r").writeGuard == .allFiles)
        #expect(config.policy(for: nil, readOnly: true, repository: "/r").writeGuard == .allFiles)
        #expect(config.policy(for: .builder, readOnly: false, repository: "/r").writeGuard == .worktree)
        #expect(config.policy(for: .pilot, readOnly: false, repository: "/r").writeGuard == .worktree)
        #expect(PermissionPolicy(profile: config.resolve(for: .checker, readOnly: true), readOnly: true).writeGuard == .allFiles)
        #expect(PermissionPolicy(profile: config.resolve(for: .builder), readOnly: false).writeGuard == .worktree)
    }

    @Test func buildsTestsGeneratorsAndIgnoredOrTempWritesNeedNoOK() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }

        for command in [
            "xcodegen generate", "swift test --package-path Packages/SaturnCore", "swift test --filter ShellRiskTests 2>&1 | tail -40",
            "xcodebuild -scheme Saturn build", "xcodegen generate && xcodebuild -scheme Saturn build", "cd web && npm run build",
            "mkdir -p build/logs", "mkdir .build", "mkdir -p node_modules/.cache", "cp AGENTS.md build/", "cp -R Sources build/copy",
            "swift build > build/build.log 2>&1", "echo x > Saturn.xcodeproj/notes.txt", "touch build/stamp", "echo x | tee build/out.txt",
            "mv build/a build/b", "sed -i '' 's/a/b/' build/gen.txt", "tar -czf build/src.tgz Sources", "cd web && mkdir -p node_modules/.vite",
            "mkdir -p /tmp/lead-guard && cp AGENTS.md /tmp/lead-guard/ && echo x > /tmp/lead-guard/log",
            "D=$(mktemp -d); cp -R Sources $D/", "echo x > \(repo.root)/build/abs.txt",
        ] {
            #expect(repo.asks(command).isEmpty, "\(command)")
        }
        #expect(repo.asks("npm run build", in: "web").isEmpty)
        #expect(repo.asks("mkdir -p node_modules/.cache && echo x > dist.log", in: "web") == ["write files with >"])
    }

    @Test func sourceWritesAndRepoChangingGitStillNeedAnOK() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }

        let cases: [(String, [String])] = [
            ("sed -i '' 's/1/2/' Sources/App/a.swift", ["sed -i"]),
            ("echo x > AGENTS.md", ["write files with >"]),
            ("echo x >> AGENTS.md", ["write files with >"]),
            ("cp Sources/App/a.swift Sources/App/New.swift", ["cp"]),
            ("mkdir web/components", ["mkdir"]),
            ("touch NewFile.swift", ["touch"]),
            ("mv AGENTS.md build/AGENTS.md", ["mv"]),
            ("echo x | tee AGENTS.md", ["tee"]),
            ("git checkout -- AGENTS.md", ["git checkout"]),
            ("git commit -m wip", ["git commit"]),
            ("git merge feature", ["git merge"]),
            ("git reset --soft HEAD~1", ["git reset"]),
            ("git stash", ["git stash"]),
            ("git restore AGENTS.md", ["git restore"]),
            ("echo x > .git/hooks/pre-commit", ["write files with >"]),
            ("cd web && echo x > index.ts", ["write files with >"]),
            ("cd web; echo x > ../build/x", ["write files with >"]),
            ("cd $SOMEWHERE && touch build/x", ["touch"]),
            ("cp AGENTS.md /opt/lead-guard/", ["cp"]),
            ("echo x > /opt/lead-guard.txt", ["write files with >"]),
            ("echo x > ~/notes.txt", ["write files with >"]),
            ("sed -i '' 's/1/2/' Sources/App/*.swift", ["sed -i"]),
            ("sed -i '' 's/1/2/' $FILE", ["sed -i"]),
            ("find build -name x -exec touch {} +", ["touch"]),
            ("ls | xargs touch", ["touch"]),
            ("prettier --write web/src/a.ts", ["prettier --write"]),
            ("swiftformat .", ["swiftformat"]),
            ("cargo fmt", ["cargo fmt"]),
            ("tar -xzf a.tgz", ["tar"]),
        ]
        for (command, rules) in cases {
            #expect(repo.risky(command).map(\.rule) == rules, "\(command)")
        }
    }

    @Test func aGitIgnoredLinkToASourceFileStillNeedsAnOK() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }
        try FileManager.default.createSymbolicLink(atPath: repo.root + "/build/agents", withDestinationPath: "../AGENTS.md")

        #expect(repo.asks("echo x > build/agents") == ["write files with >"])
        #expect(repo.asks("echo x > build/other").isEmpty)
    }

    @Test func ignoredWorktreesAndNestedReposStillCountAsSource() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }
        try "/.crew/\n/vendor/\n".write(toFile: repo.root + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try await repo.test.git.run(["worktree", "add", ".crew/builder-1", "-b", "crew/builder-1"], in: repo.test.root)
        try FileManager.default.createDirectory(atPath: repo.root + "/vendor/lib/.git", withIntermediateDirectories: true)
        let ignored = try await repo.test.git.run(["check-ignore", ".crew/builder-1/AGENTS.md", "vendor/lib/x.swift"], in: repo.test.root)
        #expect(ignored.split(separator: "\n").count == 2)

        let cases: [(String, [String])] = [
            ("sed -i '' 's/1/2/' .crew/builder-1/Sources/App/a.swift", ["sed -i"]),
            ("echo x > .crew/builder-1/AGENTS.md", ["write files with >"]),
            ("cp AGENTS.md .crew/builder-1/New.swift", ["cp"]),
            ("cd .crew/builder-1 && touch build/x", ["touch"]),
            ("mv .crew/builder-1 build/moved", ["mv"]),
            ("echo x > vendor/lib/x.swift", ["write files with >"]),
        ]
        for (command, rules) in cases {
            #expect(repo.risky(command).map(\.rule) == rules, "\(command)")
        }
        #expect(repo.asks("mkdir -p build/x && echo x > build/x/log").isEmpty)
    }

    @Test func pushInstallsAndFileEditsStayBlockedForThePilot() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }
        let owner = repo.owner

        #expect(owner.shellNeeds("git push origin main", directory: repo.root).map(\.capability) == [.gitPush])
        #expect(owner.level(.gitPush) == .never && owner.level(.installPackages) == .never && owner.level(.editFiles) == .never)
        #expect(owner.shellNeeds("npm install left-pad", directory: repo.root).map(\.capability) == [.installPackages])
        let edit = owner.assess(tool: "Edit", input: .object(["file_path": .string(repo.root + "/build/x.txt")]), directory: repo.root)
        #expect(edit?.needs.map(\.capability) == [.editFiles])
        let temp = owner.assess(tool: "Write", input: .object(["file_path": .string("/tmp/lead-guard/x.txt")]), directory: repo.root)
        #expect(temp?.needs.isEmpty == true)
    }

    @Test func eachAssessmentAsksGitAtMostOnce() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }
        let calls = Mutex(0)
        let counting = GitRunner { arguments, input, directory in
            calls.withLock { $0 += 1 }
            return GitRunner.live.run(arguments, input, directory)
        }
        let sourceFiles = WriteGuard.sourceFiles(repo: repo.root)

        let ignored = ShellRisk.needs(ofLine: "mkdir -p build/a && cp AGENTS.md build/a/ && echo x > build/b && touch build/c", guard: sourceFiles, directory: repo.root, git: counting)
        #expect(ignored.allSatisfy { $0.capability == .runShell })
        #expect(calls.withLock { $0 } == 1)

        _ = ShellRisk.needs(ofLine: "swift test && xcodegen generate && echo x > /tmp/lead-guard/x", guard: sourceFiles, directory: repo.root, git: counting)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func aFailingGitLookupFallsBackToAskingFirst() {
        let broken = GitRunner { _, _, _ in nil }
        let needs = ShellRisk.needs(ofLine: "mkdir -p build/a", guard: .sourceFiles(repo: "/opt/missing-repo"), directory: "/opt/missing-repo", git: broken)
        #expect(needs.map(\.capability) == [.riskyCommands])
    }

    @Test func reviewersAndTestersKeepTheirAssessments() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }

        let cases: [(String, [String])] = [
            ("mkdir -p build/logs", ["mkdir"]),
            ("cp AGENTS.md build/", ["cp"]),
            ("swift build > build/build.log 2>&1", ["write files with >"]),
            ("echo x > AGENTS.md", ["write files with >"]),
            ("sed -i '' 's/1/2/' Sources/App/a.swift", ["sed -i"]),
            ("git commit -m wip", ["git commit"]),
            ("xcodegen generate", []),
            ("swift test", []),
            ("mkdir -p /tmp/lead-guard", []),
        ]
        for kind in [AgentKind.checker, nil] {
            let policy = PermissionsConfig().policy(for: kind, readOnly: true, repository: repo.root)
            let legacy = PermissionPolicy(profile: PermissionsConfig().resolve(for: kind, readOnly: true), readOnly: true)
            for (command, rules) in cases {
                #expect(repo.asks(command, policy) == rules, "\(command)")
                #expect(policy.shellNeeds(command, directory: repo.root) == legacy.shellNeeds(command, directory: repo.root), "\(command)")
            }
        }
    }

    @Test func thePilotIsAllowedThroughTheHookInAutoModeOnlyForPlainCommands() async throws {
        let repo = try await Self.makeRepo()
        defer { repo.test.delete() }
        func bash(_ command: String) -> JSONValue {
            .object(["hook_event_name": .string("PreToolUse"), "tool_name": .string("Bash"), "tool_input": .object(["command": .string(command)])])
        }
        func decision(_ command: String, _ policy: PermissionPolicy) -> String? {
            AgentRuntime.sourceGuardedAllowance(bash(command), policy: policy, directory: repo.root)["hookSpecificOutput"]?["permissionDecision"]?.string
        }

        for command in ["xcodegen generate", "xcodebuild -scheme Saturn build", "swift test", "cd web && npm run build", "mkdir -p build/x"] {
            #expect(decision(command, repo.owner) == "allow", "\(command)")
            #expect(decision(command, repo.reviewer) == nil, "\(command)")
        }
        for command in ["echo x > AGENTS.md", "git commit -m x", "curl https://example.com", "npm install x", "git push", "rm -rf build"] {
            #expect(decision(command, repo.owner) == nil, "\(command)")
        }
    }
}
