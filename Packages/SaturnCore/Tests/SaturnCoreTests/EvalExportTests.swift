import Foundation
import Testing
@testable import SaturnCore

@Suite struct EvalExportTests {
    static func run(_ id: String, passRate: Double, cost: Double, startedAt: Date) -> EvalSuiteRun {
        let attempts = [
            EvalAttempt(attempt: 1, status: .passed, passed: true, costUSD: cost, minutes: 3),
            EvalAttempt(attempt: 2, status: .failed, failure: .hiddenTestsFailed, detail: "<script>alert(1)</script>"),
        ]
        return EvalSuiteRun(
            runID: id, state: .finished, startedAt: startedAt, endedAt: startedAt.addingTimeInterval(600), configTag: nil,
            judgeModel: "sonnet", repeats: 2,
            cases: [
                EvalCaseResult(caseID: "replay-a", kind: .replay, title: "Replay A", attempts: attempts),
                EvalCaseResult(caseID: "rubric-b", kind: .rubric, title: "Rubric B", attempts: [
                    EvalAttempt(attempt: 1, status: .passed, passed: true, score: 0.75, criteria: [EvalCriterionScore(name: "scope", score: 2, maxScore: 2, rationale: "Tight")]),
                ]),
            ],
            totals: EvalTotals(passRate: passRate, meanRubricScore: 0.75, pinRecall: nil, pinPrecision: nil, costUSD: cost, judgeAgreement: 0.8)
        )
    }

    static func temporaryRepository() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "eval-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func theSuitePageIsSelfContainedAndShowsDeltas() {
        let previous = Self.run("eval-1", passRate: 0.5, cost: 4, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let current = Self.run("eval-2", passRate: 0.75, cost: 3, startedAt: Date(timeIntervalSince1970: 1_700_100_000))
        let html = EvalReportRenderer.suiteHTML(current, previous: previous)
        #expect(html.contains("eval-2"))
        #expect(html.contains("Replay A") && html.contains("Rubric B"))
        #expect(html.contains("+25 pts"))
        #expect(html.contains("Compared with eval-1"))
        #expect(html.contains("prefers-color-scheme: dark"))
        #expect(!html.contains("http://") && !html.contains("https://"))
        #expect(!html.contains("<script>alert"))
        #expect(html.contains("&lt;script&gt;"))
        let alone = EvalReportRenderer.suiteHTML(current, previous: nil)
        #expect(alone.contains("No earlier run to compare with."))
        #expect(!alone.contains(" pts<"))
    }

    @Test func exportWritesTheVersionAndRegeneratesTheIndex() throws {
        let repository = try Self.temporaryRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        let first = Self.run("eval-1", passRate: 0.5, cost: 4, startedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let second = Self.run("eval-2", passRate: 0.75, cost: 3, startedAt: Date(timeIntervalSince1970: 1_700_100_000))

        let one = try EvalExport.write(first, previous: nil, repository: repository, version: "v1.0.0")
        #expect(one.indexPath == repository.appending(path: "docs/evals/v1.0.0/index.html").path)
        #expect(one.resultsPath == repository.appending(path: "docs/evals/v1.0.0/results.json").path)
        #expect(one.versionsIndexPath == repository.appending(path: "docs/evals/index.html").path)
        let two = try EvalExport.write(second, previous: first, repository: repository, version: "v1.1.0")

        let results = try Data(contentsOf: URL(fileURLWithPath: two.resultsPath))
        #expect(try EvalRunStore.decoder.decode(EvalSuiteRun.self, from: results) == second)
        let index = try String(contentsOf: URL(fileURLWithPath: two.versionsIndexPath), encoding: .utf8)
        #expect(index.contains("v1.0.0/index.html") && index.contains("v1.1.0/index.html"))
        let table = try #require(index.range(of: "<tbody>")).upperBound
        #expect(try #require(index.range(of: "v1.1.0/", range: table..<index.endIndex)).lowerBound < (try #require(index.range(of: "v1.0.0/", range: table..<index.endIndex))).lowerBound)
        #expect(index.contains("2 versions exported."))
        #expect(!index.contains("http://") && !index.contains("https://"))
        #expect(EvalExport.versions(in: EvalExport.docsFolder(in: repository)).map(\.version).sorted() == ["v1.0.0", "v1.1.0"])
        let page = try String(contentsOf: URL(fileURLWithPath: two.indexPath), encoding: .utf8)
        #expect(page.contains("Compared with eval-1"))

        _ = try EvalExport.write(second, previous: first, repository: repository, version: "v1.1.0")
        #expect(EvalExport.versions(in: EvalExport.docsFolder(in: repository)).count == 2)
    }

    @Test func exportRefusesABadVersionOrMissingRepository() throws {
        let repository = try Self.temporaryRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        let run = Self.run("eval-1", passRate: 1, cost: 1, startedAt: .now)
        for version in ["", "..", "../x", "a/b", ".hidden"] {
            #expect(throws: EvalSuiteError.self, "\(version)") { try EvalExport.write(run, previous: nil, repository: repository, version: version) }
        }
        #expect(throws: EvalSuiteError.self) {
            try EvalExport.write(run, previous: nil, repository: repository.appending(path: "missing"), version: "v1")
        }
        #expect(!FileManager.default.fileExists(atPath: EvalExport.docsFolder(in: repository).path))
    }

    @Test func anEmptyIndexSaysSo() {
        let html = EvalReportRenderer.versionsIndexHTML([])
        #expect(html.contains("No eval runs exported yet."))
    }
}
