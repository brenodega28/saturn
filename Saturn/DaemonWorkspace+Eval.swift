#if DEBUG
import Foundation
import SaturnCore

extension DaemonWorkspace {
    func evalMetrics(projectID: Int64?, since: Date, until: Date) async throws -> EvalMetrics {
        try await send(EvalCommands.Metrics(projectID: projectID, since: since, until: until))
    }

    func evalSuiteCases(repoPath: String?) async throws -> [EvalCaseSummary] {
        try await send(EvalCommands.SuiteList(repoPath: repoPath)).cases
    }

    func evalSuiteEstimate(caseIDs: [String], repeats: Int, repoPath: String?) async throws -> EvalEstimate {
        try await send(EvalCommands.SuiteEstimate(caseIDs: caseIDs, repeats: repeats, repoPath: repoPath))
    }

    func evalSuiteRun(caseIDs: [String], repeats: Int, repoPath: String?) async throws -> String {
        try await send(EvalCommands.SuiteRun(caseIDs: caseIDs, repeats: repeats, repoPath: repoPath)).runID
    }

    func evalSuiteCancel(runID: String) async throws {
        try await send(EvalCommands.SuiteCancel(runID: runID))
    }

    func evalSuiteRuns() async throws -> [EvalSuiteRun] {
        try await send(EvalCommands.SuiteRuns())
    }

    func evalSuiteResults(runID: String) async throws -> EvalSuiteRun {
        try await send(EvalCommands.SuiteResults(runID: runID))
    }

    func evalSuiteExport(runID: String, repoPath: String, version: String) async throws -> EvalExportResult {
        try await send(EvalCommands.SuiteExport(runID: runID, repoPath: repoPath, version: version))
    }
}
#endif
