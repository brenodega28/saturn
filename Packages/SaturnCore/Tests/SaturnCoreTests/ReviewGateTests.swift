import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct ReviewPolicyTests {
    @Test func plansCarryAnOptionalSpec() throws {
        let arguments = JSONValue.parse(#"{"summary":"Refunds","tasks":[{"title":"API","role":"claude-code","files":["api/"]}],"spec":{"interfaces":["POST /refunds"],"acceptance_criteria":["Refunds never exceed the captured total"],"out_of_scope":["Partial refunds"],"verification":"Refund an order in the sandbox"}}"#)
        guard case .plan(let plan)? = try arguments.map(HandoffTool.submitPlan.decode) else {
            Issue.record("Expected a plan")
            return
        }
        let spec = try #require(plan.spec)
        #expect(spec.acceptanceCriteria == ["Refunds never exceed the captured total"])
        #expect(spec.markdown.contains("Out of scope:\n- Partial refunds"))

        let bare = JSONValue.parse(#"{"summary":"Typo","tasks":[{"title":"Fix typo","role":"claude-code"}],"spec":{}}"#)
        guard case .plan(let oneLiner)? = try bare.map(HandoffTool.submitPlan.decode) else {
            Issue.record("Expected a plan")
            return
        }
        #expect(oneLiner.spec == nil)
    }

    @Test func reviewerPinsCarryConfidenceAndCategory() throws {
        let arguments = JSONValue.parse(#"{"file":"a.py","start_line":3,"end_line":4,"title":"Race","explanation":"Two refunds","confidence":1.7,"category":"Correctness"}"#)
        guard case .pin(let draft)? = try arguments.map(HandoffTool.createPin.decode) else {
            Issue.record("Expected a pin")
            return
        }
        #expect(draft.confidence == 1)
        #expect(draft.category == "correctness")

        let reviewer = ReviewPolicy.Reviewer()
        #expect(reviewer.hides(confidence: 0.4, category: "correctness"))
        #expect(reviewer.hides(confidence: 0.9, category: "Style"))
        #expect(!reviewer.hides(confidence: 0.9, category: "security"))
        #expect(!reviewer.hides(confidence: nil, category: nil))
    }

    @Test func riskTiersComeFromPathsAndLabels() {
        let tiers = ReviewPolicy.RiskTiers()
        #expect(tiers.tier(of: "shop/payments/refunds.py") == .core)
        #expect(tiers.tier(of: "db/migrations/0042_refunds.py") == .core)
        #expect(tiers.tier(of: "docs/refunds.md") == .low)
        #expect(tiers.tier(of: "README.md") == .low)
        #expect(tiers.tier(of: "shop/orders/views.py") == .standard)
        #expect(tiers.tier(of: "shop/orders/views.py", labels: ["Security"]) == .core)
        #expect([RiskTier.low, .core, .standard].sorted() == [.core, .standard, .low])
    }

    @Test func reviewYAMLOverridesOnlyWhatItSets() throws {
        let repository = FileManager.default.temporaryDirectory.appending(path: "review-yaml-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: repository) }
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: repository), withIntermediateDirectories: true)
        try "size_guard:\n  max_lines: 120\nreviewer:\n  min_confidence: 1.5\nrisk_tiers:\n  core: [\"billing/**\"]\n"
            .write(to: ReviewPolicy.file(in: repository), atomically: true, encoding: .utf8)
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.review.sizeGuard.maxLines == 120)
        #expect(config.review.sizeGuard.maxFiles == 25)
        #expect(config.review.riskTiers.core == ["billing/**"])
        #expect(config.review.riskTiers.low == ReviewPolicy.RiskTiers.defaultLow)
        #expect(config.issues.map(\.message) == ["reviewer.min_confidence must be between 0 and 1"])
    }
}

@MainActor
@Suite(.serialized) struct ReviewCapacityTests {
    typealias H = WorkflowHarness

    @Test func newRunsWaitToBuildWhileTooManyChangesWaitOnYou() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.engine.capacityPollInterval = .milliseconds(50)
        var settings = ProjectSettings()
        settings.reviewCapacity = 1
        try h.database.updateSettings(settings, forProject: try #require(h.project.id))
        h.driver.script("build", H.done(), H.done())

        let first = try await h.startBuilding(H.buildersOnly)
        #expect(try h.hold(first)?.reason == .approval)
        let second = try await h.startBuilding(H.buildersOnly)
        try await waitUntil { h.engine.waitingForCapacity.contains(second) }
        #expect(h.driver.spawnCalls.count == 1)

        try h.engine.resolveApproval(try h.run(first), approved: true)
        try await waitUntil { (try? h.hold(second)?.reason) == .approval }
        #expect(h.driver.spawnCalls.count == 2)
        #expect(!h.engine.waitingForCapacity.contains(second))
    }
}

@MainActor
@Suite(.serialized) struct MissionPipelineTests {
    @Test func aBuilderReviewerAndQACrewRunsThePipelineToYourApprovalAndTheMergeQueue() async throws {
        let harness = try await AgentHarness.make(mode: "workflow")
        defer { harness.cleanUp() }
        try LegacyWorkflows.install(repository: harness.repo.root)
        try ProjectConfigLoader.write(ChecksConfig(checks: [CheckDefinition(name: "files", kind: .test, command: "ls *.txt")]), repository: harness.repo.root)
        try await harness.repo.git.run(["add", ".saturn"], in: harness.repo.root)
        try await harness.repo.git.run(["-c", "user.name=T", "-c", "user.email=t@x", "commit", "-qm", "Config"], in: harness.repo.root)
        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.gitProvider = { harness.repo.git }
        driver.pollInterval = .milliseconds(20)
        let engine = RunEngine(database: harness.database, driver: driver)
        driver.engine = engine
        let queue = MergeQueue(driver: driver, engine: engine)
        let task = try harness.database.insert(Chat(
            projectId: harness.project.id!, title: "Add alpha and beta", body: "Two files, please.", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now
        ))
        let run = try engine.start(task: task, project: harness.project, crew: WorkflowHarness.crew)

        try await waitUntil(timeout: .seconds(60)) { engine.holds[run.id!]?.reason == .approval }

        let steps = try harness.database.runSteps(runId: run.id!)
        #expect(steps.map(\.stepId) == ["plan", "build", "check:reviewer", "check:qa", "approve"])
        #expect(steps.map(\.outcome) == ["done", "done", "approved", "passed", nil])
        #expect(ProjectConfigLoader.load(repository: harness.repo.root).issues.isEmpty)

        let owner = try #require(try harness.database.agents(inProject: harness.project.id!).first { $0.runId == run.id && $0.role == "pilot" })
        let transcript = try String(contentsOf: harness.runtime.paths.transcript(owner.id!), encoding: .utf8)
        #expect(transcript.contains("## How to plan"))

        try engine.resolveApproval(try #require(try harness.database.run(id: run.id!)), approved: true)
        try await waitUntil(timeout: .seconds(60)) { (try? harness.database.run(id: run.id!))??.status != .running }
        await queue.waitUntilIdle(projectId: harness.project.id!)
        #expect(try harness.database.run(id: run.id!)?.status == .succeeded)
        #expect(try harness.database.run(id: run.id!)?.mergedAt != nil)
        #expect(try harness.database.runSteps(runId: run.id!).last?.stepId == "merge")
    }
}
