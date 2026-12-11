import Foundation
import Testing
@testable import SaturnCore

@Suite struct ProjectConfigTests {
    func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-config-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func defaultsInstallLoadAndValidateCleanly() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }

        try ProjectSetupPlan().apply(to: repository)
        let config = ProjectConfigLoader.load(repository: repository)

        #expect(config.issues.isEmpty)
        #expect(config.migrationNotices.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: repository.appending(path: ".saturn/roles").path))
        #expect(!FileManager.default.fileExists(atPath: repository.appending(path: ".saturn/workflows").path))
        #expect(config.roles.map(\.id) == ["commander", "pilot", "builder", "checker"])
        #expect(config.roles.map(\.name) == ["Commander", "Pilot", "Builder", "Checker"])
        #expect(config.role("lead")?.canSpawn == true)
        #expect(config.role("lead")?.editsCode == false)
        #expect(config.role("lead")?.model == "opus")
        #expect(config.role("builder")?.editsCode == true)
        #expect(config.role("checker")?.editsCode == false)
        #expect(config.role("checker")?.canSpawn == false)
        #expect(config.role("tech-lead") == nil)
        for template in CrewTemplates.bundled {
            let templateRepository = try makeRepository()
            defer { try? FileManager.default.removeItem(at: templateRepository) }
            try template.install(in: templateRepository)
            let installed = ProjectConfigLoader.load(repository: templateRepository)
            #expect(installed.issues.isEmpty, "\(template.id): \(installed.issues)")
            #expect(!FileManager.default.fileExists(atPath: templateRepository.appending(path: ".saturn/workflows").path))
        }
        #expect(FileManager.default.fileExists(atPath: repository.appending(path: ".saturn/.gitignore").path))
    }

    @Test func leftoverWorkflowFilesAreIgnoredWithoutIssues() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        try LegacyWorkflows.install(repository: repository)
        let workflows = repository.appending(path: ".saturn/workflows")
        try """
        name: Bad
        steps:
          - id: a
            type: agent
            agent: reviewer
            model: gpt
            next: nowhere
        end:
          action: pull_request
        """.write(to: workflows.appending(path: "bad.yaml"), atomically: true, encoding: .utf8)

        let config = ProjectConfigLoader.load(repository: repository)

        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(ConfigValidator.validate(config).isEmpty)
    }

    @Test func docsResolvePerKind() throws {
        let config = ProjectConfig(docs: DocsIndex(docs: [
            DocEntry(title: "AGENTS.md", path: "AGENTS.md"),
            DocEntry(title: "Roadmap", path: "docs/ROADMAP.md", readers: .commanders),
            DocEntry(title: "Payments rules", prompt: "Pin payments changes.", readers: .coding),
            DocEntry(title: "Old", path: "OLD.md", enabled: false),
            DocEntry(title: "QA notes", path: "QA.md", readers: .roles(["qa-engineer"])),
            DocEntry(title: "Shared", path: "S.md", readers: .roles(["django-developer", "lead"])),
        ]))

        #expect(config.docs(for: .pilot).map(\.title) == ["AGENTS.md", "Roadmap", "Shared"])
        #expect(config.docs(for: .builder).map(\.title) == ["AGENTS.md", "Payments rules", "Shared"])
        #expect(config.docs(for: .checker).map(\.title) == ["AGENTS.md", "QA notes"])
    }

    @Test func handoffToolsDecodeArguments() throws {
        let plan = try HandoffTool.submitPlan.decode(.object([
            "summary": .string("Split it"),
            "tasks": .array([
                .object(["title": .string("API"), "agent": .string("builder"), "skills": .array([.string("django-developer")]), "files": .array([.string("api/")])]),
                .object(["title": .string("UI")]),
            ]),
        ]))
        guard case .plan(let decoded) = plan else { Issue.record("expected plan"); return }
        #expect(decoded.tasks.first?.files == ["api/"])
        #expect(decoded.tasks.first?.skills == ["django-developer"])
        #expect(decoded.tasks.map(\.agent) == [.builder, .builder])

        let pin = try HandoffTool.createPin.decode(.object([
            "file": .string("a.py"), "start_line": .number(3), "end_line": .number(9),
            "title": .string("Money"), "explanation": .string("Rounding"),
        ]))
        #expect(pin == .pin(PinDraft(file: "a.py", startLine: 3, endLine: 9, title: "Money", explanation: "Rounding")))
        #expect(throws: HandoffError.missing("question")) { try HandoffTool.askHuman.decode(.object([:])) }
    }

    @Test func planTasksDecodeLegacyRolesByKindAndEncodeAgent() throws {
        let json = """
        {"summary": "Old", "tasks": [
          {"id": "a", "title": "API", "role": "django-developer", "files": ["api/"]},
          {"id": "b", "title": "Review", "role": "pr-reviewer"},
          {"id": "c", "title": "Plan", "role": "tech-lead", "count": 2}
        ]}
        """
        let plan = try JSONDecoder().decode(Plan.self, from: Data(json.utf8))
        #expect(plan.tasks.map(\.agent) == [.builder, .checker, .pilot])
        #expect(plan.tasks.allSatisfy { $0.skills.isEmpty })
        #expect(plan.tasks.first?.files == ["api/"])

        let encoded = String(decoding: try JSONEncoder().encode(plan.tasks[0]), as: UTF8.self)
        #expect(encoded.contains("\"agent\":\"builder\""))
        #expect(!encoded.contains("\"role\""))
        #expect(try JSONDecoder().decode(PlanTask.self, from: Data(encoded.utf8)) == plan.tasks[0])
    }

    @Test func legacySnapshotsMapOntoPipelineStepKinds() throws {
        let pipeline = try #require(DeliveryPipeline.legacy(snapshot: LegacyWorkflows.featureDelivery))
        #expect(pipeline.steps.map(\.id) == ["plan", "build", "review", "qa", "approve", "end"])
        #expect(pipeline.steps.map(\.kind) == [.plan, .build, .check, .check, .approve, .merge])
        let migrated = LegacyWorkflows.featureDelivery.replacingOccurrences(of: "role: tech-lead", with: "agent: pilot")
        #expect(DeliveryPipeline.legacy(snapshot: migrated)?.steps.map(\.kind) == [.plan, .build, .check, .check, .approve, .merge])
    }

    @Test func permissionsResolveByKind() {
        let permissions = PermissionsConfig()
        #expect(permissions.resolve(for: .pilot, readOnly: true).id == "pilot")
        #expect(permissions.resolve(for: .pilot, readOnly: false).id == "developer")
        #expect(permissions.resolve(for: .builder).id == "developer")
        #expect(permissions.resolve(for: .checker).id == "reviewer")
        #expect(permissions.resolve(for: nil, readOnly: true).id == "reviewer")
        #expect(permissions.resolve(for: nil).id == "developer")
        for kind in [AgentKind.pilot, .checker] {
            let policy = PermissionPolicy(profile: permissions.resolve(for: kind, readOnly: true), readOnly: true)
            #expect(policy.level(.editFiles) == .never)
            #expect(policy.level(.gitPush) == .never)
        }
    }
}

@Suite struct YAMLNumberTests {
    @Test func writesReadableNumbers() throws {
        let yaml = try ProjectConfigLoader.encodeYAML(["x": 400.4, "y": 180])
        #expect(yaml.contains("x: 400"))
        #expect(!yaml.contains("e+"))
    }
}
