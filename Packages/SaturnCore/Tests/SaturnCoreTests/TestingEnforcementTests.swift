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
        let driver = AgentWorkflowDriver(runtime: harness.runtime)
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
