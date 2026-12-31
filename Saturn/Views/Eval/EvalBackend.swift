#if DEBUG
import Foundation
import SaturnCore

@MainActor
protocol EvalBackend: AnyObject {
    var defaultVersion: String { get }
    var defaultRepoPath: String { get }
    func metrics(_ query: EvalMetricsQuery) async throws -> [EvalMetrics]
    func suiteCases() async throws -> [EvalCaseSummary]
    func estimate(caseIDs: [String], repeats: Int) async throws -> EvalEstimate
    func startRun(caseIDs: [String], repeats: Int) async throws -> String
    func cancelRun(_ runID: String) async throws
    func runs() async throws -> [EvalSuiteRun]
    func results(_ runID: String) async throws -> EvalSuiteRun
    func export(runID: String, repoPath: String, version: String) async throws -> EvalExportResult
}
#endif
