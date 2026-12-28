import Foundation

public struct EvalFoundPin: Sendable, Hashable {
    public var file: String
    public var startLine: Int
    public var endLine: Int

    public init(file: String, startLine: Int, endLine: Int) {
        self.file = file
        self.startLine = startLine
        self.endLine = endLine
    }

    public var range: ClosedRange<Int> { min(startLine, endLine)...max(startLine, endLine) }
}

public struct EvalPinScore: Sendable, Hashable {
    public var recall: Double
    public var precision: Double
}

public enum EvalGrading {
    public static let plantedBugPassRecall = 0.5
    public static let rubricPassScore = 0.5
    public static let alwaysAllowedPaths = ["spec/", "docs/", "evals/"]

    public static func normalized(_ path: String) -> String {
        var path = path.trimmingCharacters(in: .whitespaces)
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        return path
    }

    public static func overlaps(_ pin: EvalFoundPin, _ expected: EvalExpectedPin) -> Bool {
        normalized(pin.file) == normalized(expected.file) && pin.range.overlaps(expected.range)
    }

    public static func pinScore(found: [EvalFoundPin], expected: [EvalExpectedPin]) -> EvalPinScore {
        let hits = expected.filter { want in found.contains { overlaps($0, want) } }.count
        let relevant = found.filter { pin in expected.contains { overlaps(pin, $0) } }.count
        let recall = expected.isEmpty ? 1 : Double(hits) / Double(expected.count)
        let precision = found.isEmpty ? 0 : Double(relevant) / Double(found.count)
        return EvalPinScore(recall: recall, precision: precision)
    }

    public static func patchedFiles(_ patch: String) -> [String] {
        var files: [String] = []
        for line in patch.split(separator: "\n", omittingEmptySubsequences: false) where line.hasPrefix("+++ ") || line.hasPrefix("--- ") {
            let path = line.dropFirst(4).split(separator: "\t").first.map(String.init) ?? ""
            guard path != "/dev/null" else { continue }
            let trimmed = path.hasPrefix("a/") || path.hasPrefix("b/") ? String(path.dropFirst(2)) : path
            if !files.contains(trimmed) { files.append(trimmed) }
        }
        return files
    }

    public static func area(of path: String) -> String {
        let parts = normalized(path).split(separator: "/").map(String.init)
        if parts.count >= 3, parts[0] == "Packages" { return "Packages/\(parts[1])/" }
        if parts.count >= 2 { return parts[0] + "/" }
        return parts.first ?? ""
    }

    public static func expectedPaths(hiddenTestFiles: [String]) -> [String] {
        Array(Set(hiddenTestFiles.map(area))).sorted() + alwaysAllowedPaths
    }

    public static func filesOutside(_ changed: [String], allowed: [String]) -> [String] {
        changed.map(normalized).filter { file in
            !allowed.contains { prefix in prefix.hasSuffix("/") ? file.hasPrefix(prefix) : file == prefix }
        }
    }

    public static func judgePrompt(rubric: EvalRubric, request: String, sample: String) -> String {
        let what = rubric.target == .spec ? "the spec a Commander drafted" : "the questions a Commander asked before drafting a spec"
        let criteria = rubric.criteria.map { "- \($0.name) (score \($0.scale.prompt)): \($0.guidance)" }.joined(separator: "\n")
        return """
        You grade \(what) for this request against a rubric. Score every criterion.

        Rubric criteria:
        \(criteria)

        Request:
        \(request)

        What to grade:
        \(sample)

        Reply with JSON only, in this shape: {"criteria":[{"name":"<criterion>","score":<number>,"rationale":"<one sentence>"}]}
        """
    }

    public static func parseJudgement(_ reply: String, rubric: EvalRubric) -> [EvalCriterionScore]? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let decoded = try? JSONDecoder().decode(Judgement.self, from: data) else { return nil }
        var scores: [EvalCriterionScore] = []
        for criterion in rubric.criteria {
            guard let given = decoded.criteria.first(where: { $0.name.caseInsensitiveCompare(criterion.name) == .orderedSame }) else { return nil }
            scores.append(EvalCriterionScore(
                name: criterion.name, score: criterion.scale.clamp(given.score), maxScore: criterion.scale.maxScore,
                rationale: given.rationale?.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        return scores
    }

    struct Judgement: Decodable {
        struct Given: Decodable {
            var name: String
            var score: Double
            var rationale: String?
        }
        var criteria: [Given]
    }

    public static func normalizedScore(_ criteria: [EvalCriterionScore]) -> Double? {
        let max = criteria.reduce(0) { $0 + $1.maxScore }
        guard max > 0 else { return nil }
        return criteria.reduce(0) { $0 + $1.score } / max
    }

    public static func agreement(judged: [[EvalCriterionScore]], labels: [EvalJudgeLabel]) -> Double? {
        var compared = 0
        var agreed = 0
        for (scores, label) in zip(judged, labels) {
            for want in label.scores {
                guard let given = scores.first(where: { $0.name == want.name }) else { continue }
                compared += 1
                if given.score == want.score { agreed += 1 }
            }
        }
        return compared == 0 ? nil : Double(agreed) / Double(compared)
    }

    public static func totals(_ cases: [EvalCaseResult], judgeAgreement: Double?, extraCostUSD: Double = 0) -> EvalTotals {
        let attempts = cases.flatMap(\.attempts)
        let graded = attempts.filter { $0.status == .passed || $0.status == .failed }
        let rubric = cases.filter { $0.kind == .rubric }.flatMap(\.attempts).compactMap(\.score)
        let planted = cases.filter { $0.kind == .plantedBug }.flatMap(\.attempts)
        return EvalTotals(
            passRate: graded.isEmpty ? nil : Double(graded.filter(\.passed).count) / Double(graded.count),
            meanRubricScore: mean(rubric),
            pinRecall: mean(planted.compactMap(\.recall)),
            pinPrecision: mean(planted.compactMap(\.precision)),
            costUSD: attempts.reduce(extraCostUSD) { $0 + $1.costUSD },
            judgeAgreement: judgeAgreement
        )
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
