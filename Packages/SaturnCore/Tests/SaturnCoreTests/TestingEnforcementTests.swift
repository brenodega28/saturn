import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct TestingEnforcementTests {
    func writeTesting(_ yaml: String, in repository: URL) throws {
        try yaml.write(to: TestingExpectations.file(in: repository), atomically: true, encoding: .utf8)
    }

    func uiWarnings(testing: String?, host: HostCapabilities? = nil, evidence: EvidenceKind? = nil) async throws -> [String] {
        let gates = GateRunnerTests()
        let (harness, driver, session, run, task) = try await gates.makeBuilder()
        defer { harness.cleanUp() }
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: harness.project.filesRoot), withIntermediateDirectories: true)
        if let testing { try writeTesting(testing, in: harness.project.filesRoot) }
        let runId = try #require(run.id)
        if let host, let expectations = TestingExpectations.load(repository: harness.project.filesRoot) {
            try harness.database.setEffectiveExpectations(.resolve(testing: expectations, capabilities: host), runId: runId)
        }
        if let evidence {
            let attached = Evidence(runId: runId, agentId: session.agent.id, kind: evidence, title: "Proof", file: "/tmp/proof", createdAt: .now)
            try await harness.database.writer.write { db in
                var row = attached
                try row.insert(db)
            }
        }
        let worktree = try #require(session.agent.worktreeURL)
        try "export const Button = () => null\n".write(to: worktree.appending(path: "Button.tsx"), atomically: true, encoding: .utf8)
        try await harness.repo.git.run(["add", "Button.tsx"], in: worktree)
        try await harness.repo.git.run(["-c", "user.name=T", "-c", "user.email=t@x", "commit", "-qm", "Button"], in: worktree)
        let result = try await driver.runGateStep(gates.context(run: run, task: task, project: harness.project))
        return (result.output.gates?.warnings ?? []).map(\.title).filter { $0 == "UI change without a screenshot" }
    }

    @Test func theScreenshotGateFiresWithoutATestingFile() async throws {
        #expect(try await uiWarnings(testing: nil) == ["UI change without a screenshot"])
    }

    @Test func theScreenshotGateFiresWhenScreenshotsAreExpected() async throws {
        #expect(try await uiWarnings(testing: "expectations: [unit, screenshots]\n") == ["UI change without a screenshot"])
    }

    @Test func theScreenshotGateIsQuietWhenScreenshotsAreNotExpected() async throws {
        #expect(try await uiWarnings(testing: "expectations: [unit]\n").isEmpty)
        #expect(try await uiWarnings(testing: "expectations: []\n").isEmpty)
    }

    static let headless = HostCapabilities(available: [.docker, .networkEgress], checkedAt: .now)

    @Test func aTerminalLogSatisfiesTheScreenshotGateOnAHostWithNoDisplay() async throws {
        let testing = "expectations: [unit, screenshots]\n"
        #expect(try await uiWarnings(testing: testing, host: Self.headless, evidence: .log).isEmpty)
        #expect(try await uiWarnings(testing: testing, host: Self.headless, evidence: .recording).isEmpty)
        #expect(try await uiWarnings(testing: testing, host: Self.headless) == ["UI change without a screenshot"])
    }

    @Test func aLogDoesntSatisfyTheScreenshotGateWhenTheHostCanTakeScreenshots() async throws {
        let testing = "expectations: [unit, screenshots]\n"
        #expect(try await uiWarnings(testing: testing, host: .all(), evidence: .log) == ["UI change without a screenshot"])
        #expect(try await uiWarnings(testing: testing, host: .all(), evidence: .screenshot).isEmpty)
    }

    func qaStep(routes: [String: WorkflowRoute]) -> WorkflowStep {
        WorkflowStep(id: "qa", type: .agent, title: "QA", agent: .checker, routes: routes)
    }

    func runQA(_ step: WorkflowStep, testing: String) async throws -> (StepResult, [LeadMessage], Int) {
        let (harness, driver, _, run, task) = try await GateRunnerTests().makeBuilder()
        defer { harness.cleanUp() }
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: harness.project.filesRoot), withIntermediateDirectories: true)
        try writeTesting(testing, in: harness.project.filesRoot)
        let context = StepContext(
            run: run, task: task, project: harness.project, step: step, kind: .checker, iteration: 1, attempt: 1,
            runStepID: 1, start: .fresh, inputs: StepInputs(taskTitle: task.title, taskBody: "", labels: [])
        )
        let result = try await driver.runAgentStep(context)
        let notes = try harness.database.leadMessages(taskId: try #require(task.id)).filter { $0.kind == .note }
        let agents = try harness.runtime.runSessions(runId: try #require(run.id), projectId: try #require(harness.project.id)).count
        return (result, notes, agents)
    }

    @Test func yoloSkipsTheQAStepAsPassedWithANote() async throws {
        let step = qaStep(routes: ["passed": WorkflowRoute(to: "approve"), "failed": WorkflowRoute(to: "build")])
        let (result, notes, agents) = try await runQA(step, testing: "expectations: []\n")
        #expect(result.outcome == StepOutcome.passed)
        #expect(result.output.summary == "Skipped: testing is yolo")
        #expect(result.output.verdict?.outcome == StepOutcome.passed)
        #expect(notes.map(\.text) == ["QA: Skipped: testing is yolo. .saturn/testing.yaml lists no expectations, so no QA agent ran."])
        #expect(agents == 1)
        let workflow = WorkflowDefinition(id: "w", name: "W", steps: [step, WorkflowStep(id: "approve", type: .approval)])
        #expect(RunEngine.target(of: step, outcome: result.outcome, in: workflow)?.stepId == "approve")
    }

    @Test func yoloTakesTheApprovedRouteWhenThereIsNoPassedRoute() async throws {
        let step = qaStep(routes: ["approved": WorkflowRoute(to: "approve"), "failed": WorkflowRoute(to: "build")])
        let (result, _, _) = try await runQA(step, testing: "expectations: []\n")
        #expect(result.outcome == StepOutcome.approved)
    }
}
