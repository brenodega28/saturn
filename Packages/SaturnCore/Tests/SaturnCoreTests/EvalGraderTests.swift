import Foundation
import Testing
@testable import SaturnCore

@Suite struct EvalGraderTests {
    static let rubric = EvalRubric(id: "r", target: .spec, criteria: [
        EvalCriterion(name: "scope", scale: .zeroToTwo, guidance: "In scope."),
        EvalCriterion(name: "leak", scale: .passFail, guidance: "No code."),
    ])

    @Test func pinRecallAndPrecisionCountOverlappingPins() {
        let expected = [EvalExpectedPin(file: "a.swift", lines: [10, 12]), EvalExpectedPin(file: "b.swift", lines: [3, 3])]
        let found = [
            EvalFoundPin(file: "./a.swift", startLine: 12, endLine: 20),
            EvalFoundPin(file: "a.swift", startLine: 1, endLine: 9),
            EvalFoundPin(file: "c.swift", startLine: 3, endLine: 3),
            EvalFoundPin(file: "/a.swift", startLine: 11, endLine: 11),
        ]
        let score = EvalGrading.pinScore(found: found, expected: expected)
        #expect(score.recall == 0.5)
        #expect(score.precision == 0.5)
        #expect(EvalGrading.pinScore(found: [], expected: expected) == EvalPinScore(recall: 0, precision: 0))
        let both = EvalGrading.pinScore(found: [EvalFoundPin(file: "b.swift", startLine: 4, endLine: 2), found[0]], expected: expected)
        #expect(both == EvalPinScore(recall: 1, precision: 1))
    }

    @Test func diffsAreCheckedAgainstTheHiddenTestAreas() {
        let patch = """
        diff --git a/Packages/SaturnCore/Tests/SaturnCoreTests/XTests.swift b/Packages/SaturnCore/Tests/SaturnCoreTests/XTests.swift
        new file mode 100644
        --- /dev/null
        +++ b/Packages/SaturnCore/Tests/SaturnCoreTests/XTests.swift
        @@ -0,0 +1 @@
        +x
        diff --git a/web/test/y.test.ts b/web/test/y.test.ts
        --- a/web/test/y.test.ts
        +++ b/web/test/y.test.ts
        """
        let files = EvalGrading.patchedFiles(patch)
        #expect(files == ["Packages/SaturnCore/Tests/SaturnCoreTests/XTests.swift", "web/test/y.test.ts"])
        let allowed = EvalGrading.expectedPaths(hiddenTestFiles: files)
        #expect(allowed == ["Packages/SaturnCore/", "web/", "spec/", "docs/", "evals/"])
        #expect(EvalGrading.area(of: "README.md") == "README.md")
        let changed = ["Packages/SaturnCore/Sources/A.swift", "spec/a.md", "Saturn/App.swift", "README.md", "web/src/b.ts"]
        #expect(EvalGrading.filesOutside(changed, allowed: allowed) == ["Saturn/App.swift", "README.md"])
    }

    @Test func theJudgeReplyIsParsedAndClamped() throws {
        let reply = """
        Here you go:
        {"criteria":[{"name":"Scope","score":5,"rationale":" Tight. "},{"name":"leak","score":0}]}
        """
        let scores = try #require(EvalGrading.parseJudgement(reply, rubric: Self.rubric))
        #expect(scores == [
            EvalCriterionScore(name: "scope", score: 2, maxScore: 2, rationale: "Tight."),
            EvalCriterionScore(name: "leak", score: 0, maxScore: 1),
        ])
        #expect(EvalGrading.normalizedScore(scores) == 2.0 / 3.0)
        #expect(EvalGrading.parseJudgement(#"{"criteria":[{"name":"scope","score":1}]}"#, rubric: Self.rubric) == nil)
        #expect(EvalGrading.parseJudgement("no json", rubric: Self.rubric) == nil)
        let prompt = EvalGrading.judgePrompt(rubric: Self.rubric, request: "Quiet hours", sample: "# Spec")
        #expect(prompt.contains("- scope (score 0, 1 or 2): In scope."))
        #expect(prompt.contains("Quiet hours") && prompt.contains("# Spec"))
    }

    @Test func judgeAgreementIsTheShareOfMatchingLabelScores() {
        let labels = [
            EvalJudgeLabel(id: "a", rubric: "r", sample: "", scores: [EvalLabelScore(name: "scope", score: 2), EvalLabelScore(name: "leak", score: 1)]),
            EvalJudgeLabel(id: "b", rubric: "r", sample: "", scores: [EvalLabelScore(name: "scope", score: 0), EvalLabelScore(name: "leak", score: 0)]),
        ]
        let judged = [
            [EvalCriterionScore(name: "scope", score: 2, maxScore: 2), EvalCriterionScore(name: "leak", score: 0, maxScore: 1)],
            [EvalCriterionScore(name: "scope", score: 0, maxScore: 2), EvalCriterionScore(name: "leak", score: 0, maxScore: 1)],
        ]
        #expect(EvalGrading.agreement(judged: judged, labels: labels) == 0.75)
        #expect(EvalGrading.agreement(judged: [[], []], labels: labels) == nil)
    }

    @Test func totalsAverageEachKindSeparately() {
        func attempt(_ status: EvalAttemptStatus, cost: Double, score: Double? = nil, recall: Double? = nil, precision: Double? = nil) -> EvalAttempt {
            var attempt = EvalAttempt(attempt: 1, status: status)
            attempt.passed = status == .passed
            attempt.costUSD = cost
            attempt.score = score
            attempt.recall = recall
            attempt.precision = precision
            return attempt
        }
        let cases = [
            EvalCaseResult(caseID: "r", kind: .replay, title: "R", attempts: [attempt(.passed, cost: 1), attempt(.cancelled, cost: 0.5)]),
            EvalCaseResult(caseID: "q", kind: .rubric, title: "Q", attempts: [attempt(.failed, cost: 0.2, score: 0.4), attempt(.passed, cost: 0.2, score: 0.8)]),
            EvalCaseResult(caseID: "p", kind: .plantedBug, title: "P", attempts: [attempt(.passed, cost: 2, recall: 1, precision: 0.5)]),
        ]
        let totals = EvalGrading.totals(cases, judgeAgreement: 0.9, extraCostUSD: 0.1)
        #expect(totals.passRate == 0.75)
        #expect(abs((totals.meanRubricScore ?? 0) - 0.6) < 1e-9)
        #expect(totals.pinRecall == 1)
        #expect(totals.pinPrecision == 0.5)
        #expect(abs(totals.costUSD - 4.0) < 1e-9)
        #expect(totals.judgeAgreement == 0.9)
    }

    @Test func theEstimateAddsBaselinesAndJudgeCalls() {
        func item(_ id: String, _ kind: EvalCaseKind, cost: Double, minutes: Double, rubric: String? = nil) -> EvalCase {
            EvalCase(
                id: id, kind: kind, title: id, repoCommit: "abcdef1", request: "", answers: [], checks: [], rubric: rubric,
                timeoutMinutes: minutes, baselineCostUSD: cost
            )
        }
        let labels = [
            EvalJudgeLabel(id: "l1", rubric: "r", sample: "", scores: []),
            EvalJudgeLabel(id: "l2", rubric: "other", sample: "", scores: []),
        ]
        let cases = [item("a", .replay, cost: 1, minutes: 10), item("b", .rubric, cost: 0.5, minutes: 5, rubric: "r")]
        let estimate = EvalSuiteRunner.estimate(cases, repeats: 2, labels: labels)
        #expect(abs(estimate.estimatedUSD - (3 + 3 * EvalSuiteRunner.judgeCallCostUSD)) < 1e-9)
        #expect(estimate.estimatedMinutes == 30)
        #expect(EvalSuiteRunner.estimate([cases[0]], repeats: 1, labels: labels).estimatedUSD == 1)
    }
}
