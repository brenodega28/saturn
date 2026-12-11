import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct ProjectSetupTests {
    private func write(_ text: String, to path: String, in root: URL) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func djangoReactRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try write("import django\n", to: "backend/manage.py", in: root)
        try write(#"{"dependencies": {"react": "18"}, "devDependencies": {"vite": "5", "vitest": "1"}, "scripts": {"test": "vitest run", "lint": "eslint ."}}"#, to: "frontend/package.json", in: root)
        try write("[pytest]\n", to: "pytest.ini", in: root)
        try write("def test_ok(): pass\n", to: "tests/test_refunds.py", in: root)
        try write("services:\n  db:\n    image: postgres:16\n", to: "docker-compose.yml", in: root)
        try write("# Agents\n", to: "AGENTS.md", in: root)
        try write("# Roadmap\n", to: "docs/ROADMAP.md", in: root)
        return root
    }

    @Test func scanFindsTheStackAndSuggestsMatchingSkills() throws {
        let root = try djangoReactRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let scan = ProjectScanner.scanFiles(repository: root)
        let names = scan.found.map(\.name)
        #expect(names.contains("Django"))
        #expect(names.contains("React + Vite"))
        #expect(names.contains("pytest"))
        #expect(names.contains("Vitest"))
        #expect(names.contains("PostgreSQL"))
        #expect(names.contains("AGENTS.md"))
        #expect(scan.skillReasons["django-developer"] == "backend/")
        #expect(scan.skillReasons["react-developer"] == "frontend/")
        #expect(scan.suggestedSkills == ["django-developer", "react-developer"])
        #expect(scan.docs == ["AGENTS.md", "docs/ROADMAP.md"])
    }

    @Test func recommendedSetupWritesAValidConfig() throws {
        let root = try djangoReactRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        var plan = ProjectSetupPlan.recommended(for: ProjectScanner.scanFiles(repository: root))
        plan.baseBranch = "develop"
        plan.branchPrefix = "agents/"
        plan.networkWithoutAsking = true

        try plan.apply(to: root)
        let config = ProjectConfigLoader.load(repository: root)

        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(config.roles.map(\.id) == ["commander", "pilot", "builder", "checker"])
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".saturn/roles").path))
        #expect(SkillLibrary.installedSkills(in: root, home: root).isSuperset(of: ["django-developer", "react-developer"]))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".saturn/workflows").path))
        #expect(config.preferences == ProjectPreferences(baseBranch: "develop", branchPrefix: "agents"))
        #expect(config.permissions.profile("developer")?.level(.network) == .allow)
        #expect(config.permissions.profile("developer")?.level(.installPackages) == .ask)
        #expect(config.checks?.checks.contains { $0.kind == .test } == true)
        #expect(config.docs.docs.compactMap(\.path) == ["AGENTS.md", "docs/ROADMAP.md"])
    }

    @Test func setupInstallsOnlyTheSkillsYouKeep() throws {
        let root = try djangoReactRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appending(path: ".claude/skills/react-developer")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        try "mine".write(to: existing.appending(path: "notes.md"), atomically: true, encoding: .utf8)
        var plan = ProjectSetupPlan.recommended(for: ProjectScanner.scanFiles(repository: root))
        plan.skills = ["react-developer"]

        try plan.apply(to: root)
        let config = ProjectConfigLoader.load(repository: root)

        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(SkillLibrary.installedSkills(in: root, home: root) == ["react-developer"])
        #expect(try String(contentsOf: existing.appending(path: "notes.md"), encoding: .utf8) == "mine")
    }

    @Test func agentsBranchFromThePreferredBaseWithThePrefix() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try await repo.git.run(["branch", "develop"], in: repo.root)
        try ProjectConfigLoader.write(ProjectPreferences(baseBranch: "develop", branchPrefix: "agents"), repository: repo.root)

        #expect(try await repo.git.baseBranch(of: repo.root) == "develop")
        let manager = WorktreeManager(repository: repo.root, git: repo.git)
        #expect(try manager.branchName(agent: "Dev 1", slug: "refunds") == "agents/dev-1/refunds")

        try ProjectConfigLoader.write(ProjectPreferences(baseBranch: "gone"), repository: repo.root)
        #expect(try await repo.git.baseBranch(of: repo.root) == repo.git.currentBranch(in: repo.root))
    }
}

extension ProjectSetupTests {
    @Test func templatesShipRecommendedSkillsWithoutRolesOrWorkflows() throws {
        let templates = CrewTemplates.bundled
        #expect(Set(templates.map(\.id)) == ["django-react", "led-squad", "solo-with-review"])
        let django = try #require(CrewTemplates.template("django-react"))
        #expect(django.recommendedSkills == ["django-developer", "react-developer"])
        #expect(django.bundledSkills.map(\.name) == ["django-developer", "react-developer"])
        #expect(ProjectSetup.skillCatalog.map(\.name) == ["django-developer", "react-developer"])

        for template in templates {
            let root = FileManager.default.temporaryDirectory.appending(path: "saturn-template-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: root) }
            try template.install(in: root)
            let config = ProjectConfigLoader.load(repository: root)
            #expect(config.issues.isEmpty, "\(template.id): \(config.issues)")
            #expect(config.migrationNotices.isEmpty, "\(template.id)")
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".saturn/roles").path))
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".saturn/workflows").path))
            #expect(SkillLibrary.installedSkills(in: root, home: root) == Set(template.bundledSkills.map(\.name)))
        }
    }
}
