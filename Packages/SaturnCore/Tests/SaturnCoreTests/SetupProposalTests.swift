import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SetupProposalTests {
    static let arguments: JSONValue = .object([
        "mission": .string("# Todo\n\n## Mission\nTodos for teams.\n\n## Vision\nThe team's daily plan."),
        "spec_folder": .string(".saturn/specs"),
        "agents": .array([
            .object([
                "id": .string("developer"), "name": .string("Developer"), "kind": .string("builder"), "model": .string("opus"),
                "description": .string("Builds every task."), "instructions": .string("Follow the AGENTS.md of the area you change."),
            ]),
            .object([
                "id": .string("api-reviewer"), "name": .string("API Reviewer"), "kind": .string("checker"),
                "description": .string("Reviews the API."), "instructions": .string("Check auth on every endpoint."),
            ]),
        ]),
        "workflow": .object([
            "id": .string("django-delivery"), "name": .string("Django delivery"), "description": .string("Plan, build, review."),
            "steps": .array([
                .object(["id": .string("plan"), "type": .string("agent"), "agent": .string("lead"), "next": .string("build")]),
                .object(["id": .string("build"), "type": .string("spawn"), "agent": .string("developer"), "next": .string("review")]),
                .object([
                    "id": .string("review"), "type": .string("agent"), "agent": .string("api-reviewer"),
                    "routes": .object(["approved": .string("end"), "changes_requested": .string("build")]),
                ]),
            ]),
        ]),
        "make_default": .bool(true),
        "agents_md": .object([
            "commands": .string("- Test: `pytest`\n- Lint: `ruff check .`"),
            "conventions": .string("- Keep views thin."),
            "stack": .string("Python 3.12, Django 5, PostgreSQL. An API/backend."),
            "purpose": .string("A shared todo API for small teams."),
            "testing": .string("Unit tests for new logic and integration tests against Postgres."),
        ]),
        "testing": .object(["expectations": .array([.string("unit"), .string("integration")])]),
        "area_docs": .array([.object(["path": .string("api/AGENTS.md"), "body": .string("# API\n\n- Use the service layer.")])]),
    ])

    func arguments(_ change: (inout [String: JSONValue]) -> Void) -> JSONValue {
        guard case .object(var arguments) = Self.arguments else { return Self.arguments }
        change(&arguments)
        return .object(arguments)
    }

    func validationErrors(_ arguments: JSONValue) throws -> [String] {
        guard case .setupProposal(let proposal) = try HandoffTool.proposeSetup.decode(arguments) else { return ["not a setup"] }
        return proposal.validate(against: ProjectConfig())
    }

    func proposal() throws -> SetupProposal {
        guard case .setupProposal(let proposal) = try HandoffTool.proposeSetup.decode(Self.arguments) else {
            Issue.record("propose_setup didn’t decode to a setup proposal")
            throw HandoffError.missing("setup")
        }
        return proposal
    }

    func makeRepository() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ProjectConfigLoader.installDefaults(repository: root)
        return root
    }

    @Test func theToolArgumentsDecodeWithTheWorkflowID() throws {
        let proposal = try proposal()
        #expect(proposal.specFolder == ".saturn/specs")
        #expect(proposal.agents.map(\.id) == ["developer", "api-reviewer"])
        #expect(proposal.agents.first?.kind == .builder)
        #expect(proposal.workflow.id == "django-delivery")
        #expect(proposal.workflow.step("build")?.profile == "developer")
        #expect(proposal.agentsMd.commands == "- Test: `pytest`\n- Lint: `ruff check .`")
        #expect(proposal.areaDocs == [AreaDoc(path: "api/AGENTS.md", body: "# API\n\n- Use the service layer.")])
        #expect(proposal.makeDefault)
        #expect(proposal.agentsMd.purpose == "A shared todo API for small teams.")
        #expect(proposal.testing.expectations == [.unit, .integration])
        #expect(SetupProposal.decode(json: proposal.json) == proposal)
        let required = ["mission", "spec_folder", "agents", "workflow", "make_default", "agents_md", "testing"]
        #expect(HandoffTool.proposeSetup.inputSchema["required"] == .array(required.map(JSONValue.string)))
        #expect(HandoffTool.proposeSetup.inputSchema["properties"]?["agents_md"]?["required"] == .array(["commands", "stack", "purpose", "testing"].map(JSONValue.string)))
    }

    @Test func aValidProposalHasNoErrors() throws {
        #expect(try proposal().validate(against: ProjectConfig()) == [])
    }

    @Test func validationCatchesBadFoldersIDsAndWorkflows() throws {
        var bad = try proposal()
        bad.specFolder = "docs"
        bad.agents.append(bad.agents[0])
        bad.agents.append(AgentProfile(id: "builder", name: "B", kind: .builder, instructions: "x"))
        bad.agents.append(AgentProfile(id: "Big_Agent", name: "C", kind: .checker, instructions: "y"))
        bad.workflow.steps[2].routes["changes_requested"] = WorkflowRoute(to: "nowhere")
        bad.workflow.steps.append(WorkflowStep(id: "qa", type: .agent, profile: "ghost"))

        let errors = bad.validate(against: ProjectConfig())
        #expect(errors.contains("spec_folder must be “spec” or “.saturn/specs”, not “docs”"))
        #expect(errors.contains("agent id “developer” is used more than once"))
        #expect(errors.contains("agent “builder”: “builder” is reserved for the built-in agent kinds"))
        #expect(errors.contains("agent “Big_Agent”: “Big_Agent” must be lowercase kebab-case, like django-builder"))
        #expect(errors.contains("workflow: steps.review: routes to unknown step “nowhere”"))
        #expect(errors.contains("workflow: steps.qa: agent “ghost” isn’t pilot, builder, checker or an agent profile in .saturn/agents"))

        var unnamed = try proposal()
        unnamed.workflow.id = ""
        #expect(unnamed.validate(against: ProjectConfig()) == ["workflow: needs an id in lowercase kebab-case, like django-delivery"])
    }

    @Test func missingAgentsMdOrTestingAreValidationErrors() throws {
        let missing = try validationErrors(arguments { $0["agents_md"] = nil; $0["testing"] = nil })
        #expect(missing == ["agents_md is required", "testing is required"])

        let empty = try validationErrors(arguments {
            $0["agents_md"] = .object(["commands": .string("- `pytest`"), "stack": .string("Django"), "purpose": .string("  ")])
            $0["testing"] = .object(["expectations": .array([.string("unit"), .string("vibes")])])
        })
        #expect(empty == [
            "agents_md.purpose can’t be empty", "agents_md.testing can’t be empty",
            "testing: expectation “vibes” isn’t one of unit, integration, e2e, screenshots, use_app",
        ])

        let yolo = try validationErrors(arguments { $0["testing"] = .object(["expectations": .array([])]) })
        #expect(yolo == [])
    }

    @Test func onboardingProposesExactlyOneDeveloperBuilder() throws {
        let perArea = try validationErrors(arguments {
            $0["agents"] = .array([
                .object(["id": .string("django-builder"), "name": .string("Django"), "kind": .string("builder"), "description": .string("API"), "instructions": .string("i")]),
                .object(["id": .string("react-builder"), "name": .string("React"), "kind": .string("builder"), "description": .string("UI"), "instructions": .string("i")]),
            ])
            $0["workflow"] = .object([
                "id": .string("django-delivery"), "name": .string("Django delivery"),
                "steps": .array([.object(["id": .string("build"), "type": .string("spawn"), "agent": .string("django-builder")])]),
            ])
        })
        #expect(perArea.contains("agents: propose exactly one builder profile, with the id developer (found “django-builder”, “react-builder”); put each area’s rules in area_docs instead of a builder per area"))
        #expect(perArea.contains("workflow: steps.build: build steps must use agent developer, not django-builder"))

        var renamed = try proposal()
        renamed.agents[0].id = "engineer"
        renamed.workflow.steps[1].agentChoice = "engineer"
        #expect(renamed.validate(against: ProjectConfig()).contains { $0.hasPrefix("agents: propose exactly one builder profile, with the id developer (found “engineer”)") })

        var plainBuilder = try proposal()
        plainBuilder.workflow.steps[1].agentChoice = "builder"
        #expect(plainBuilder.validate(against: ProjectConfig()) == ["workflow: steps.build: build steps must use agent developer, not builder"])

        let valid = try proposal()
        #expect(valid.agents.filter { $0.kind == .builder }.map(\.id) == [SetupProposal.developerID])
        #expect(valid.validate(against: ProjectConfig()) == [])
    }

    @Test func areaDocsMustBeNestedAgentsFilesInsideTheRepo() throws {
        var bad = try proposal()
        bad.areaDocs = [
            AreaDoc(path: "AGENTS.md", body: "root"),
            AreaDoc(path: "../elsewhere/AGENTS.md", body: "x"),
            AreaDoc(path: "/etc/AGENTS.md", body: "x"),
            AreaDoc(path: "web/README.md", body: "x"),
            AreaDoc(path: ".saturn/AGENTS.md", body: "x"),
            AreaDoc(path: "web/AGENTS.md", body: ""),
            AreaDoc(path: "api/AGENTS.md", body: "a"),
            AreaDoc(path: "api/AGENTS.md", body: "b"),
        ]
        let shape = "must be a relative <dir>/AGENTS.md path inside the repo, like backend/AGENTS.md"
        #expect(bad.validate(against: ProjectConfig()) == [
            "area_docs “AGENTS.md”: \(shape)",
            "area_docs “../elsewhere/AGENTS.md”: \(shape)",
            "area_docs “/etc/AGENTS.md”: \(shape)",
            "area_docs “web/README.md”: \(shape)",
            "area_docs “.saturn/AGENTS.md”: can’t be inside .saturn/",
            "area_docs “web/AGENTS.md”: body can’t be empty",
            "area_docs “api/AGENTS.md” is listed more than once",
        ])
    }

    @Test func applyWritesNestedAreaDocsAndRefusesSymlinksOutOfTheRepo() throws {
        let repository = try makeRepository()
        let outside = FileManager.default.temporaryDirectory.appending(path: "saturn-outside-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            try? FileManager.default.removeItem(at: repository)
            try? FileManager.default.removeItem(at: outside)
        }
        var proposal = try proposal()
        proposal.areaDocs = [
            AreaDoc(path: "backend/AGENTS.md", body: "# Backend\n\n- Run `pytest` here."),
            AreaDoc(path: "apps/web/AGENTS.md", body: "# Web\n\n- Run `pnpm test` here."),
        ]
        try "old".write(to: repository.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: repository.appending(path: "backend"), withIntermediateDirectories: true)
        try "# Old".write(to: repository.appending(path: "backend/AGENTS.md"), atomically: true, encoding: .utf8)

        let files = try proposal.apply(to: repository)
        #expect(files.first { $0.path == "backend/AGENTS.md" }?.overwrites == true)
        #expect(files.first { $0.path == "apps/web/AGENTS.md" }?.overwrites == false)
        #expect(try String(contentsOf: repository.appending(path: "backend/AGENTS.md"), encoding: .utf8) == "# Backend\n\n- Run `pytest` here.\n")
        #expect(try String(contentsOf: repository.appending(path: "apps/web/AGENTS.md"), encoding: .utf8) == "# Web\n\n- Run `pnpm test` here.\n")

        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: repository.appending(path: "linked"), withDestinationURL: outside)
        proposal.areaDocs = [AreaDoc(path: "linked/AGENTS.md", body: "escape")]
        #expect(throws: SetupProposalError.outsideRepository(["linked/AGENTS.md"])) { try proposal.apply(to: repository) }
        #expect(!FileManager.default.fileExists(atPath: outside.appending(path: "AGENTS.md").path))
    }

    @Test func aMalformedTestingFieldIsAReadableToolError() {
        do {
            _ = try HandoffTool.proposeSetup.decode(arguments { $0["testing"] = .string("unit") })
            Issue.record("a string testing field decoded")
        } catch {
            #expect(error.localizedDescription.hasPrefix("The setup isn’t valid: testing:"))
        }
    }

    @Test func aWrongKindIsReportedAsAToolError() {
        guard case .object(var arguments) = Self.arguments else { return }
        arguments["agents"] = .array([.object(["id": .string("x"), "name": .string("X"), "kind": .string("lead"), "description": .string(""), "instructions": .string("i")])])
        #expect(throws: HandoffError.self) { try HandoffTool.proposeSetup.decode(.object(arguments)) }
    }

    @Test func filesListsEveryFileAndMarksOverwrites() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        let files = try proposal().files(in: repository, onboardingVersion: 1, now: Date(timeIntervalSince1970: 0))
        #expect(files.map(\.path) == [
            ".saturn/specs/mission.md", ".saturn/specs.yaml", ".saturn/agents/developer.yaml", ".saturn/agents/api-reviewer.yaml",
            ".saturn/workflows/django-delivery.yaml", ".saturn/project.yaml", "AGENTS.md", "CLAUDE.md", "api/AGENTS.md", ".saturn/testing.yaml", ".saturn/onboarding.yaml",
        ])
        #expect(files.filter(\.overwrites).map(\.path) == [])
        #expect(files[1].contents == "folder: .saturn/specs\n")
        #expect(files.last?.contents == "version: 1\ncompleted_at: '1970-01-01T00:00:00Z'\n")
        let agents = try #require(files.first { $0.path == "AGENTS.md" }?.contents)
        #expect(agents.hasPrefix("# Agent instructions"))
        #expect(agents.contains("## Commands\n\n- Test: `pytest`\n- Lint: `ruff check .`\n\n## Conventions\n\n- Keep views thin.\n\n## Gotchas\n"))
        #expect(files.first { $0.path == "api/AGENTS.md" }?.contents == "# API\n\n- Use the service layer.\n")
        #expect(agents.hasSuffix("## Stack\n\nPython 3.12, Django 5, PostgreSQL. An API/backend.\n\n## Purpose\n\nA shared todo API for small teams.\n\n## Testing\n\nUnit tests for new logic and integration tests against Postgres.\n"))
        #expect(files.first { $0.path == "CLAUDE.md" }?.contents == "@AGENTS.md\n")
        #expect(files.first { $0.path == ".saturn/testing.yaml" }?.contents == "expectations:\n- unit\n- integration\n")

        try ProjectConfigLoader.write(ProjectPreferences(defaultWorkflow: "feature-delivery"), repository: repository)
        try "# Rules\n\n- Be kind.\n".write(to: repository.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
        try "@AGENTS.md\n".write(to: repository.appending(path: "CLAUDE.md"), atomically: true, encoding: .utf8)
        let again = try proposal().files(in: repository)
        #expect(again.filter(\.overwrites).map(\.path) == [".saturn/project.yaml", "AGENTS.md"])
        #expect(!again.contains { $0.path == "CLAUDE.md" })
        #expect(again.first { $0.path == "AGENTS.md" }?.contents.hasPrefix("# Rules\n\n- Be kind.\n\n## Commands\n\n- Test: `pytest`") == true)
        #expect(!FileManager.default.fileExists(atPath: repository.appending(path: ".saturn/specs/mission.md").path))
    }

    @Test func applyWritesTheSetupAndTheConfigFollowsIt() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        let proposal = try proposal()

        try proposal.apply(to: repository, onboardingVersion: OnboardingDefinition.bundled.version)
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.issues.isEmpty)
        #expect(config.specs.folder == ".saturn/specs")
        #expect(config.agents.map(\.id) == ["api-reviewer", "developer"])
        #expect(try String(contentsOf: repository.appending(path: "api/AGENTS.md"), encoding: .utf8) == "# API\n\n- Use the service layer.\n")
        #expect(config.workflow("django-delivery")?.step("review")?.profile == "api-reviewer")
        #expect(config.workflow("feature-delivery") != nil)
        #expect(config.preferences.defaultWorkflow == "django-delivery")
        #expect(config.testing == TestingExpectations(expectations: [.unit, .integration]))
        #expect(AgentInstructions.status(repository: repository).isSetUp)
        #expect(OnboardingRecord.recordedVersion(in: repository) == 2)
        #expect(!OnboardingDefinition.bundled.needsOnboarding(repository: repository))
        #expect(try String(contentsOf: repository.appending(path: ".saturn/specs/mission.md"), encoding: .utf8).hasPrefix("# Todo"))
        #expect(SpecStore.files(in: repository, config: config.specs).map(\.relativePath) == [".saturn/specs/mission.md"])
        #expect(SpecStore.availablePath(title: "Add login", folder: config.specs.folder, repository: repository) == ".saturn/specs/add-login.md")

        var repoFolder = proposal
        repoFolder.specFolder = "spec"
        repoFolder.makeDefault = false
        let files = try repoFolder.apply(to: repository)
        #expect(!files.contains { $0.path == ".saturn/project.yaml" })
        #expect(files.first { $0.path == ".saturn/workflows/django-delivery.yaml" }?.overwrites == true)
        #expect(ProjectConfigLoader.load(repository: repository).specs.folder == "spec")
        #expect(FileManager.default.fileExists(atPath: repository.appending(path: "spec/mission.md").path))
    }

    func makeOnboarding() async throws -> (WorkflowDriverTests.Setup, ChatSession, Chat, Agent) {
        let setup = try await WorkflowDriverTests().makeSetup()
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        let onboarding = try await chat.openOnboarding(in: setup.project, scan: ProjectScanner.scanFiles(repository: setup.project.filesRoot))
        let owner = try #require(try setup.harness.database.chatOwner(taskId: onboarding.id!))
        return (setup, chat, onboarding, owner)
    }

    func cards(_ setup: WorkflowDriverTests.Setup, _ chat: Chat) throws -> [ChatMessage] {
        try setup.harness.database.chatMessages(taskId: chat.id!).filter { $0.kind == .setupProposal }
    }

    @Test func anInvalidProposalGoesBackToThePilotWithoutACard() async throws {
        let (setup, _, onboarding, owner) = try await makeOnboarding()
        defer { setup.harness.cleanUp() }
        var bad = try proposal()
        bad.specFolder = "docs"

        await #expect(throws: HandoffError.self) { try await setup.driver.receive(.setupProposal(bad), from: owner.id!) }
        do {
            _ = try await setup.driver.receive(.setupProposal(bad), from: owner.id!)
        } catch {
            #expect(error.localizedDescription.contains("spec_folder must be “spec” or “.saturn/specs”, not “docs”"))
        }
        #expect(try cards(setup, onboarding).isEmpty)
    }

    @Test func aValidProposalPostsACardAndApplyWritesTheFiles() async throws {
        let (setup, chat, onboarding, owner) = try await makeOnboarding()
        defer { setup.harness.cleanUp() }
        let root = setup.project.filesRoot

        let reply = try await setup.driver.receive(.setupProposal(try proposal()), from: owner.id!)
        #expect(reply.contains("Nothing is written until they click Apply"))
        let card = try #require(try cards(setup, onboarding).first)
        #expect(card.status == .open)
        #expect(card.setupProposal == (try proposal()))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".saturn/specs/mission.md").path))
        #expect(!FileManager.default.fileExists(atPath: OnboardingRecord.file(in: root).path))

        _ = try await setup.driver.receive(.setupProposal(try proposal()), from: owner.id!)
        #expect(try cards(setup, onboarding).map(\.status) == [.dismissed, .open])
        let latest = try #require(try cards(setup, onboarding).last)

        let session = try #require(setup.harness.runtime.session(for: owner))
        try await waitUntil { !session.isRunning }
        let files = try chat.applySetup(latest, in: setup.project)
        #expect(files.map(\.path).contains("AGENTS.md"))
        #expect(files.map(\.path).contains(".saturn/testing.yaml"))
        #expect(ProjectConfigLoader.load(repository: root).testing?.expectations == [.unit, .integration])
        #expect(try cards(setup, onboarding).last?.status == .applied)
        let config = ProjectConfigLoader.load(repository: root)
        #expect(config.preferences.defaultWorkflow == "django-delivery")
        #expect(config.agents.count == 2)
        #expect(OnboardingRecord.recordedVersion(in: root) == OnboardingDefinition.bundled.version)
        let transcript = setup.harness.runtime.paths.transcript(owner.id!)
        try await waitUntil { ((try? String(contentsOf: transcript, encoding: .utf8)) ?? "").contains("the user applied your setup") }

        #expect(throws: ChatSessionError.setupClosed) { try chat.applySetup(latest, in: setup.project) }
        #expect(throws: ChatSessionError.setupClosed) { try chat.dismissSetup(latest) }
    }

    @Test func dismissingLeavesTheProjectUntouched() async throws {
        let (setup, chat, onboarding, owner) = try await makeOnboarding()
        defer { setup.harness.cleanUp() }
        _ = try await setup.driver.receive(.setupProposal(try proposal()), from: owner.id!)
        let card = try #require(try cards(setup, onboarding).first)
        try chat.dismissSetup(card)
        #expect(try cards(setup, onboarding).first?.status == .dismissed)
        #expect(ProjectConfigLoader.load(repository: setup.project.filesRoot).agents.isEmpty)
    }

    @Test func theSpecCommitNoteFollowsTheChosenFolder() async throws {
        let (setup, _, _, owner) = try await makeOnboarding()
        defer { setup.harness.cleanUp() }
        try proposal().apply(to: setup.project.filesRoot)
        let note = setup.driver.specDraftReply(SpecDocument(title: "Add login"), review: SpecReviewStatus(reason: "off"), agent: owner)
        #expect(note.contains("Saturn commits it as .saturn/specs/add-login.md"))
    }
}
