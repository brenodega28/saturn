import Foundation
import Testing
import Yams
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct LegacyAgentNamesTests {
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures/legacy-saturn", directoryHint: .isDirectory)

    func repositoryWithFixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "legacy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixture, to: ProjectConfig.directory(in: root))
        return root
    }

    @Test func saturnsOwnConfigUsesTheNewNames() {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(ProjectConfigLoader.hasConfig(repository: repository))
        #expect(config.legacyAgentNameFiles.isEmpty, "\(config.legacyAgentNameFiles)")
        #expect(config.permissions.profile("pilot")?.name == "Pilot")
        #expect(config.workflows.flatMap(\.steps).contains { $0.agent == .pilot })
    }

    @Test func rewritesKeepCommentsOrderAndUnknownKeys() throws {
        let preferences = """
            # Team defaults
            branch_prefix: crew
            role_models:
              lead: haiku # cheap planning
              builder: opus
              global-lead: sonnet
            role_permission_modes:
              lead: auto
              pilot: supervised
            future_key: keep me
            """
        #expect(LegacyAgentNames.preferences(preferences) == """
            # Team defaults
            branch_prefix: crew
            role_models:
              commander: haiku # cheap planning
              pilot: haiku # cheap planning
              builder: opus
              general: sonnet
            role_permission_modes:
              commander: auto
              pilot: supervised
            future_key: keep me
            """)

        let permissions = """
            # Who may do what
            profiles:
            - id: developer
              name: Developer
              edit_files: allow
            - id: lead
              name: Lead
              run_shell: ask # read-only planning
              custom_flag: true
            - id: global_lead
              name: Global Lead
              edit_files: ask
            """
        #expect(LegacyAgentNames.permissions(permissions) == """
            # Who may do what
            profiles:
            - id: developer
              name: Developer
              edit_files: allow
            - id: commander
              name: Commander
              run_shell: ask # read-only planning
              custom_flag: true
            - id: pilot
              name: Pilot
              run_shell: ask # read-only planning
              custom_flag: true
            - id: general
              name: General
              edit_files: ask
            """)
        #expect(LegacyAgentNames.permissions("profiles:\n  - id: lead\n    name: Lead\n  - id: pilot\n    name: Mine\n") == "profiles:\n  - id: commander\n    name: Commander\n  - id: pilot\n    name: Mine\n")
    }

    @Test func theMonorepoConfigLoadsWithOldNamesAndNoIssues() throws {
        let root = try repositoryWithFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = ProjectConfigLoader.load(repository: root)

        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(config.workflow("feature-delivery")?.steps.first?.agent == .pilot)
        #expect(config.workflow("verttices-delivery")?.needsPlan == true)
        #expect(config.permissions.resolve(for: .pilot, readOnly: true).id == "lead")
        #expect(config.usesLegacyAgentNames)
        #expect(config.legacyAgentNameFiles == [
            ".saturn/workflows/feature-delivery.yaml", ".saturn/workflows/verttices-delivery.yaml", ".saturn/permissions.yaml",
        ])
    }

    @Test func updatingRewritesOldNamesAndClearsTheHint() throws {
        let root = try repositoryWithFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let preferences = ProjectPreferences.file(in: root)
        try (String(contentsOf: preferences, encoding: .utf8) + "role_models:\n  lead: haiku\n  global-lead: sonnet\n").write(to: preferences, atomically: true, encoding: .utf8)
        try "docs:\n- title: Plan\n  path: PLAN.md\n  readers: leads\n".write(to: ProjectConfig.directory(in: root).appending(path: "docs.yaml"), atomically: true, encoding: .utf8)
        let before = ProjectConfigLoader.load(repository: root)

        let rewritten = try LegacyAgentNames.rewrite(in: root)

        #expect(Set(rewritten) == Set(before.legacyAgentNameFiles))
        #expect(rewritten.contains(".saturn/project.yaml") && rewritten.contains(".saturn/docs.yaml"))
        let after = ProjectConfigLoader.load(repository: root)
        #expect(!after.usesLegacyAgentNames)
        #expect(after.issues.isEmpty, "\(after.issues)")
        let workflow = try String(contentsOf: ProjectConfig.directory(in: root).appending(path: "workflows/verttices-delivery.yaml"), encoding: .utf8)
        #expect(workflow.contains("agent: pilot") && !workflow.contains("agent: lead"))
        #expect(workflow.contains("The lead plans"))
        #expect(after.workflows.map(\.steps) == before.workflows.map(\.steps))
        #expect(after.preferences.roleModels == ["commander": "haiku", "pilot": "haiku", "general": "sonnet"])
        #expect(after.permissions.profiles.map(\.id) == ["developer", "commander", "pilot"])
        #expect(after.permissions.resolve(for: .commander, readOnly: true).level(.runShell) == .allow)
        #expect(after.docs.docs.first?.readers == .commanders)
        #expect(try LegacyAgentNames.rewrite(in: root).isEmpty)
    }

    @Test func aTaskRunsOnTheOldConfigWithoutErrors() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let root = setup.harness.repo.root
        let saturn = ProjectConfig.directory(in: root)
        try FileManager.default.removeItem(at: saturn)
        try FileManager.default.copyItem(at: Self.fixture, to: saturn)
        try await setup.harness.repo.git.run(["add", "-A", ".saturn"], in: root)
        try await setup.harness.repo.git.run(["commit", "-m", "Use the monorepo config"], in: root)
        let config = ProjectConfigLoader.load(repository: root)
        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(config.usesLegacyAgentNames)

        let now = Date()
        let task = try setup.harness.database.insert(Chat(
            projectId: setup.project.id!, title: "Add alpha and beta", body: "Two files, please.", source: .chat,
            status: .incoming, kind: .task, createdAt: now, updatedAt: now
        ))
        let run = try setup.engine.start(task: task, workflow: try #require(config.workflow("feature-delivery")), project: setup.project)
        try await WorkflowDriverTests().waitForStep(setup, run: run, "build")

        let pilot = try #require(try setup.harness.database.agents(inProject: setup.project.id!).first { $0.runId == run.id && $0.ownsChat })
        #expect(pilot.role == "pilot" && pilot.kind == .pilot)
        let steps = try setup.harness.database.runSteps(runId: run.id!)
        #expect(steps.prefix(2).map(\.stepId) == ["plan", "build"] && steps.allSatisfy { $0.status != .failed })
        #expect(setup.engine.holds[run.id!] == nil)
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }

    @Test func theDaemonCommandRewritesAnOpenProject() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        let saturn = ProjectConfig.directory(in: h.repo.root)
        try? FileManager.default.removeItem(at: saturn)
        try FileManager.default.copyItem(at: Self.fixture, to: saturn)
        let project = try await h.host.perform(ProjectCommands.Open(path: h.repo.root.path))

        let files = try await h.host.perform(ProjectCommands.UpdateAgentNames(projectID: project.id!))

        #expect(files.count == 3)
        #expect(!ProjectConfigLoader.load(repository: h.repo.root).usesLegacyAgentNames)
        #expect(try await h.host.perform(ProjectCommands.UpdateAgentNames(projectID: project.id!)).isEmpty)
    }
}
