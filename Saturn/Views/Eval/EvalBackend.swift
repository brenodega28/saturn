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

protocol EvalHTMLRendering {
    static func metricsHTML(_ reports: [EvalMetrics], filter: EvalFilter) -> String
    static func suiteHTML(_ run: EvalSuiteRun, previous: EvalSuiteRun?) -> String
}

extension EvalHTMLRendering {
    static func metricsHTML(_ reports: [EvalMetrics], filter: EvalFilter) -> String {
        EvalFallbackHTML.page(title: "Saturn metrics", body: "The metrics renderer is not available in this build.")
    }

    static func suiteHTML(_ run: EvalSuiteRun, previous: EvalSuiteRun?) -> String {
        EvalFallbackHTML.page(title: "Saturn eval run \(run.runID)", body: "The suite renderer is not available in this build.")
    }
}

extension EvalReportRenderer: EvalHTMLRendering {}

enum EvalFallbackHTML {
    static func page(title: String, body: String) -> String {
        "<!doctype html><meta charset=\"utf-8\"><title>\(title)</title><body><h1>\(title)</h1><p>\(body)</p></body>"
    }
}

enum EvalHTML {
    static var renderer: any EvalHTMLRendering.Type { EvalReportRenderer.self }

    static func metrics(_ reports: [EvalMetrics], filter: EvalFilter) -> String {
        renderer.metricsHTML(reports, filter: filter)
    }

    static func suite(_ run: EvalSuiteRun, previous: EvalSuiteRun?) -> String {
        renderer.suiteHTML(run, previous: previous)
    }
}
#endif
