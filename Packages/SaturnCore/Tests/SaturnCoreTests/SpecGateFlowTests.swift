import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SpecGateFlowTests {
    @Test func draftEditApproveGateStopResumeAndAllowReachTheReplica() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        try ProjectConfigLoader.write(ReviewPolicy(sizeGuard: ReviewPolicy.SizeGuard(maxLines: 1, maxFiles: 10)), repository: h.repo.root)
        try await h.repo.git.run(["add", ".saturn"], in: h.repo.root)
        try await h.repo.git.run(["commit", "-m", "Tiny size guard"], in: h.repo.root)
        try "".write(to: h.bin.appending(path: "touch-readme"), atomically: true, encoding: .utf8)
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let database = h.host.database
        let task = try database.insert(Chat(
            projectId: projectID, title: "Add alpha and beta", body: "Two files, please.", source: .chat, status: .incoming,
            kind: .task, createdAt: .now, updatedAt: .now
        ))
        let taskID = try #require(task.id)
        let workers = [
            SpecWorker(role: "builder", name: "Builder", reason: "Writes alpha", model: "opus"),
            SpecWorker(role: "builder", name: "Builder 2", reason: "Writes beta", model: "opus"),
            SpecWorker(role: "checker", name: "Checker", reason: "Checks it", model: "sonnet"),
        ]
        let document = SpecDocument(
            title: "Add alpha and beta", workers: workers, summary: "Add two files.",
            acceptanceCriteria: [SpecCriterion(text: "alpha.txt exists")], verification: "ls"
        )
        let store = SpecStore(paths: h.paths, database: database)
        try store.write(document, to: store.draftURL(projectId: projectID, taskId: taskID))
        let drafted = SpecDraftInfo(document: document, review: SpecReviewStatus(reason: "offline"))
        try database.insertSpecDraft(projectId: projectID, taskId: taskID, title: document.title, info: drafted)

        func card() -> ChatMessage? { ((try? client.database?.chatMessages(taskId: taskID)) ?? []).last { $0.kind == .specDraft } }
        func replicatedTask() -> Chat? { (try? client.database?.task(id: taskID)) ?? nil }
        try await waitUntil(timeout: .seconds(10)) { card()?.status == .open }
        #expect(card()?.specDraft?.workers == workers)

        let edited = try await client.send(ChatCommands.UpdateSpecWorker(chatID: taskID, index: 2, model: "haiku"))
        #expect(edited.workers?[2].model == "haiku" && edited.workers?[2].leadModel == "sonnet" && edited.workers?[2].isChanged == true)
        try await waitUntil(timeout: .seconds(10)) { card()?.specDraft?.workers?[2].model == "haiku" }
        #expect(card()?.status == .open)

        let runID = try await client.send(ChatCommands.ApproveSpec(chatID: taskID))
        try await waitUntil(timeout: .seconds(10)) { card()?.status == .started }
        #expect(card()?.runId == runID)
        let crew = try #require(try database.engineState(runId: runID).crew)
        #expect(crew.checkers.map(\.model) == ["haiku"])

        func hold() -> RunHold? { try? database.engineState(runId: runID).hold }
        func gateRequest() -> ChatRequest? { ((try? client.database?.chatRequests(taskId: taskID)) ?? []).last { $0.kind == .gate } }
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .gates }
        try await waitUntil(timeout: .seconds(10)) { gateRequest()?.status == .open }
        let gateStepID = try #require(hold()?.runStepId)
        let gateStep = try #require(try database.runStep(id: gateStepID))
        let report = try #require(gateStep.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)).gates })
        let size = try #require(report.findings.first { $0.kind == .size })
        #expect(size.severity == .blocking && size.value != nil && size.limit == 1)
        #expect(size.files?.isEmpty == false)

        let stopped = try await client.send(ChatCommands.StopTask(chatID: taskID))
        try await waitUntil(timeout: .seconds(10)) { replicatedTask()?.stoppedAt != nil }
        #expect(abs((replicatedTask()?.stoppedAt ?? .distantPast).timeIntervalSince(stopped.stoppedAt)) < 1)
        #expect(hold()?.reason == .gates)
        #expect(gateRequest()?.status == .open)

        _ = try await client.send(ChatCommands.Send(chatID: taskID, text: "carry on"))
        try await waitUntil(timeout: .seconds(10)) { replicatedTask()?.stoppedAt == nil }
        #expect(hold()?.reason == .gates)
        #expect(gateRequest()?.status == .open)

        _ = try await client.send(RunCommands.ResolveGates(runID: runID, proceed: true, requestID: gateRequest()?.id))
        try await waitUntil(timeout: .seconds(10)) { gateRequest()?.status == .answered }
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason != .gates }
        #expect(gateRequest()?.resolvedAt != nil)

        try? await client.send(RunCommands.Cancel(runID: runID))
        await h.cleanUp()
    }
}
