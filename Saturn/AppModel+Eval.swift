#if DEBUG
import Foundation
import SaturnCore

extension AppModel {
    var evalBackend: any EvalBackend { LiveEvalBackend(app: self) }

    var evalSaturnProjectPath: String? {
        let projects = orderedWorkspaces.flatMap(\.openProjects)
        let named = projects.first { $0.name.localizedCaseInsensitiveCompare("Saturn") == .orderedSame }
        return named?.path
    }
}

@MainActor
final class LiveEvalBackend: EvalBackend {
    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    var defaultVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var defaultRepoPath: String { app.evalSaturnProjectPath ?? "" }

    private var suiteRepoPath: String? { defaultRepoPath.isEmpty ? nil : defaultRepoPath }

    func metrics(_ query: EvalMetricsQuery) async throws -> [EvalMetrics] {
        let targets = app.orderedWorkspaces.filter { workspace in
            workspace.isConnected && (query.project.map { $0.daemonID == workspace.id.uuidString } ?? true)
        }
        let requests = targets.map { workspace in
            Task { @MainActor in
                try await workspace.send(EvalCommands.Metrics(projectID: query.project?.projectID, since: query.since, until: query.until))
            }
        }
        var reports: [EvalMetrics] = []
        var firstError: Error?
        for request in requests {
            do { reports.append(try await request.value) } catch { firstError = firstError ?? error }
        }
        if reports.isEmpty, let firstError { throw firstError }
        return reports
    }

    func suiteCases() async throws -> [EvalCaseSummary] {
        try await app.local.send(EvalCommands.SuiteList(repoPath: suiteRepoPath)).cases
    }

    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate {
        try await app.local.send(EvalCommands.SuiteEstimate(caseIDs: caseIDs, repeats: repeats, repoPath: suiteRepoPath))
    }

    func startRun(caseIDs: [String], repeats: Int) async throws -> String {
        try await app.local.send(EvalCommands.SuiteRun(caseIDs: caseIDs, repeats: repeats, repoPath: suiteRepoPath)).runID
    }

    func cancelRun(_ runID: String) async throws {
        try await app.local.send(EvalCommands.SuiteCancel(runID: runID))
    }

    func runs() async throws -> [EvalSuiteRun] {
        try await app.local.send(EvalCommands.SuiteRuns())
    }

    func results(_ runID: String) async throws -> EvalSuiteRun {
        try await app.local.send(EvalCommands.SuiteResults(runID: runID))
    }

    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult {
        try await app.local.send(EvalCommands.SuiteExport(runID: runID, repoPath: repoPath, version: version))
    }
}
#endif
