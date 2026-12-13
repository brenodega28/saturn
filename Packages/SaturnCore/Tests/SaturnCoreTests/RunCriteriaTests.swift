import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct RunCriteriaTests {
    let criteria = ["Totals add up", "Receipt prints", "Refunds are logged"]

    func makeRun(in harness: DaemonHarness, withSpec: Bool = true) async throws -> Int64 {
        let project = try await harness.host.perform(ProjectCommands.Open(path: harness.repo.root.path))
        let projectId = try #require(project.id)
        let database = harness.host.database
        let task = try database.insert(Chat(projectId: projectId, title: "Receipt", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
        let run = try database.insert(
            Run(projectId: projectId, taskId: try #require(task.id), workflow: "feature-delivery", status: .running, startedAt: .now, baseBranch: "main"),
            state: RunEngineState()
        )
        let runId = try #require(run.id)
        if withSpec {
            let store = SpecStore(paths: harness.paths)
            let spec = SpecDocument(title: "Receipt", status: .approved, linkedRuns: [runId], acceptanceCriteria: criteria.map { SpecCriterion(text: $0) })
            try store.write(spec, to: store.draftURL(projectId: projectId, taskId: task.id!))
            try store.save(RunSpecLink(projectId: projectId, taskId: task.id!, path: "spec/receipt.md", branch: RunSpecLink.branch(runId: runId)), runId: runId)
        }
        return runId
    }

    func record(_ verdict: Verdict, step: String, runId: Int64, in harness: DaemonHarness) async throws {
        let output = String(decoding: try JSONEncoder().encode(StepOutput(verdict: verdict)), as: UTF8.self)
        let recorded = RunStep(runId: runId, stepId: step, status: .succeeded, outcome: verdict.outcome, output: output, startedAt: .now, endedAt: .now)
        try await harness.host.database.writer.write { db in
            var step = recorded
            try step.insert(db)
        }
    }

    func criteria(of runId: Int64, in harness: DaemonHarness) async throws -> [RunCriterion] {
        try await harness.host.perform(RunCommands.Criteria(runId: runId))
    }

    @Test func everyCriterionIsPendingBeforeAnyVerdict() async throws {
        let harness = try await DaemonHarness.make()
        defer { Task { await harness.cleanUp() } }
        let runId = try await makeRun(in: harness)

        let result = try await criteria(of: runId, in: harness)

        #expect(result == criteria.map { RunCriterion(criterion: $0, status: .pending) })
    }

    @Test func theLatestVerdictsSetEachStatusAndUnreportedOnesStayPending() async throws {
        let harness = try await DaemonHarness.make()
        defer { Task { await harness.cleanUp() } }
        let runId = try await makeRun(in: harness)
        try await record(Verdict(outcome: "changes_requested", summary: "", criteria: [
            CriterionResult(criterion: "1. Totals add up", status: .fail, evidence: "Totals.swift:12 rounds down"),
            CriterionResult(criterion: "2. Receipt prints", status: .notVerified, evidence: "No printer"),
        ]), step: "qa-check", runId: runId, in: harness)
        try await record(Verdict(outcome: "approved", summary: "", criteria: [
            CriterionResult(criterion: "1. Totals add up", status: .pass, evidence: "TotalsTests pass"),
        ]), step: "qa-check", runId: runId, in: harness)

        let result = try await criteria(of: runId, in: harness)

        #expect(result == [
            RunCriterion(criterion: "Totals add up", status: .pass, evidence: "TotalsTests pass"),
            RunCriterion(criterion: "Receipt prints", status: .notVerified, evidence: "No printer"),
            RunCriterion(criterion: "Refunds are logged", status: .pending),
        ])
    }

    @Test func aRunWithoutASpecHasNoCriteria() async throws {
        let harness = try await DaemonHarness.make()
        defer { Task { await harness.cleanUp() } }
        let runId = try await makeRun(in: harness, withSpec: false)

        #expect(try await criteria(of: runId, in: harness).isEmpty)
    }

    @Test func statusesUseTheFrozenJSONNames() throws {
        let progress = SpecCriteria.progress(criteria: ["A", "B"], verdicts: [
            Verdict(outcome: "approved", summary: "", criteria: [CriterionResult(criterion: "A", status: .notVerified, evidence: " ")]),
        ])
        let data = try CommandCoding.encoder.encode(progress)
        let rows = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: String]])
        #expect(rows == [["criterion": "A", "status": "notVerified"], ["criterion": "B", "status": "pending"]])
    }
}
