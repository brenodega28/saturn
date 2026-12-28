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
                try await workspace.evalMetrics(projectID: query.project?.projectID, since: query.since, until: query.until)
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
        try await app.local.evalSuiteCases(repoPath: suiteRepoPath)
    }

    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate {
        try await app.local.evalSuiteEstimate(caseIDs: caseIDs, repeats: repeats, repoPath: suiteRepoPath)
    }

    func startRun(caseIDs: [String], repeats: Int) async throws -> String {
        try await app.local.evalSuiteRun(caseIDs: caseIDs, repeats: repeats, repoPath: suiteRepoPath)
    }

    func cancelRun(_ runID: String) async throws {
        try await app.local.evalSuiteCancel(runID: runID)
    }

    func runs() async throws -> [EvalSuiteRun] {
        try await app.local.evalSuiteRuns()
    }

    func results(_ runID: String) async throws -> EvalSuiteRun {
        try await app.local.evalSuiteResults(runID: runID)
    }

    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult {
        try await app.local.evalSuiteExport(runID: runID, repoPath: repoPath, version: version)
    }
}
#endif
