import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct TestingEnforcementTests {
    func writeTesting(_ yaml: String, in repository: URL) throws {
        try yaml.write(to: TestingExpectations.file(in: repository), atomically: true, encoding: .utf8)
    }

    func runQA(testing: String) async throws -> (StepResult, [ChatMessage], Int) {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let driver = AgentRunDriver(runtime: harness.runtime)
        driver.gitProvider = { harness.repo.git }
        let projectId = try #require(harness.project.id)
        let task = try harness.database.insert(Chat(projectId: projectId, title: "Refund button", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
        let run = try harness.database.insert(Run(projectId: projectId, taskId: try #require(task.id), status: .running, startedAt: .now, title: "Refund button"), state: RunEngineState())
        _ = try await harness.runtime.createRunAgent(in: harness.project, kind: .builder, runId: try #require(run.id), runStepId: nil, task: "Build it", git: harness.repo.git)
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: harness.project.filesRoot), withIntermediateDirectories: true)
        try writeTesting(testing, in: harness.project.filesRoot)
        let step = PipelineStep(id: DeliveryPipeline.checkID("QA"), kind: .check, title: "QA", agent: .checker, tests: true)
        let context = StepContext(
            run: run, task: task, project: harness.project, step: step, kind: .checker, iteration: 1, attempt: 1,
            runStepID: 1, start: .fresh, inputs: StepInputs(taskTitle: task.title, taskBody: "", labels: [])
        )
        let result = try await driver.runAgentStep(context)
        let notes = try harness.database.chatMessages(taskId: try #require(task.id)).filter { $0.kind == .note }
        let agents = try harness.runtime.runSessions(runId: try #require(run.id), projectId: projectId).count
        return (result, notes, agents)
    }

    @Test func profiledAgentsGetTheirTestingRulesOnceAndQAGetsTheRecordedChecks() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let driver = AgentRunDriver(runtime: harness.runtime)
        let config = ProjectConfig(agents: [
            AgentProfile(id: "dev", name: "Dev", kind: .builder, instructions: "Use services."),
            AgentProfile(id: "critic", name: "Critic", kind: .checker, instructions: "Read closely."),
        ])
        let checks = StepOutput(branchHeads: ["crew/dev-1": "abc123"], checks: [
            CheckReport(agentName: "Dev 1", branch: "crew/dev-1", results: [
                CheckResult(name: "engine", kind: .test, command: "swift test", status: .passed),
                CheckResult(name: "web", kind: .test, command: "npm test", status: .failed),
            ]),
        ])
        func message(_ profile: String, tests: Bool = false, expected: ExpectedHandoff, previous: [PreviousOutput] = []) -> String {
            let context = StepContext(
                run: Run(projectId: 1, taskId: 1, workflow: "w", status: .running, startedAt: .now),
                task: Chat(projectId: 1, title: "t", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now),
                project: harness.project, step: PipelineStep(id: "step", kind: .check, title: "Step", profile: profile, tests: tests),
                kind: nil, iteration: 1, attempt: 1, runStepID: 1, start: .fresh,
                inputs: StepInputs(taskTitle: "t", taskBody: "", previousOutputs: previous)
            ).resolvingProfile(in: config)
            return driver.stepMessage(context: context, expected: expected, config: config)
        }
        func count(_ text: String, in message: String) -> Int { message.components(separatedBy: text).count - 1 }

        #expect(count(TestingRules.builder, in: message("dev", expected: .result)) == 1)
        #expect(count(TestingRules.reviewer, in: message("critic", expected: .verdict)) == 1)
        let previous = [PreviousOutput(stepId: "checks", iteration: 1, outcome: StepOutcome.passed, output: checks)]
        let qa = message("critic", tests: true, expected: .verdict, previous: previous)
        #expect(count(TestingRules.qa, in: qa) == 1)
        #expect(qa.contains("- Dev 1: engine passed at commit `abc123`\n- Dev 1: web failed at commit `abc123`"))
        #expect(!message("critic", tests: true, expected: .verdict).contains("Check results Saturn recorded"))
    }

    @Test func yoloSkipsTheQAStepAsPassedWithANote() async throws {
        let (result, notes, agents) = try await runQA(testing: "expectations: []\n")
        #expect(result.outcome == StepOutcome.passed)
        #expect(result.output.summary == "Skipped: testing is yolo")
        #expect(result.output.verdict?.outcome == StepOutcome.passed)
        #expect(notes.map(\.text) == ["QA: Skipped: testing is yolo. .saturn/testing.yaml lists no expectations, so no QA agent ran."])
        #expect(agents == 1)
        #expect(DeliveryPipeline(crew: PipelineCrew(checkers: [PipelineChecker(name: "QA", role: "qa-tester")])).forward(from: PipelineStep(id: "check:QA", kind: .check, title: "QA"))?.id == "approve")
    }
}
