import Foundation

public struct EvalAnswer: Codable, Sendable, Hashable {
    public var match: String
    public var answer: String

    public init(match: String, answer: String) {
        self.match = match
        self.answer = answer
    }

    public func matches(_ question: String) -> Bool {
        question.range(of: match, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

public struct EvalExpectedPin: Codable, Sendable, Hashable {
    public var file: String
    public var lines: [Int]

    public init(file: String, lines: [Int]) {
        self.file = file
        self.lines = lines
    }

    public var range: ClosedRange<Int> {
        let low = lines.first ?? 0
        let high = lines.count > 1 ? lines[1] : low
        return min(low, high)...max(low, high)
    }
}

public struct EvalCase: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: EvalCaseKind
    public var title: String
    public var sourceTask: String?
    public var repoCommit: String
    public var request: String
    public var answers: [EvalAnswer]
    public var hiddenTests: String?
    public var checks: [String]
    public var rubric: String?
    public var plantedPatch: String?
    public var expectedPins: [EvalExpectedPin]?
    public var expectedPaths: [String]?
    public var timeoutMinutes: Double
    public var baselineCostUSD: Double

    public init(
        id: String, kind: EvalCaseKind, title: String, sourceTask: String? = nil, repoCommit: String, request: String,
        answers: [EvalAnswer] = [], hiddenTests: String? = nil, checks: [String] = [], rubric: String? = nil,
        plantedPatch: String? = nil, expectedPins: [EvalExpectedPin]? = nil, expectedPaths: [String]? = nil,
        timeoutMinutes: Double, baselineCostUSD: Double
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.sourceTask = sourceTask
        self.repoCommit = repoCommit
        self.request = request
        self.answers = answers
        self.hiddenTests = hiddenTests
        self.checks = checks
        self.rubric = rubric
        self.plantedPatch = plantedPatch
        self.expectedPins = expectedPins
        self.expectedPaths = expectedPaths
        self.timeoutMinutes = timeoutMinutes
        self.baselineCostUSD = baselineCostUSD
    }

    public var summary: EvalCaseSummary {
        EvalCaseSummary(id: id, kind: kind, title: title, baselineCostUSD: baselineCostUSD)
    }

    public func answer(for question: String) -> String? {
        answers.first { $0.matches(question) }?.answer
    }
}

public enum EvalRubricTarget: String, Codable, Sendable, Hashable, CaseIterable {
    case spec
    case commanderQuestions
}

public enum EvalScale: String, Codable, Sendable, Hashable, CaseIterable {
    case zeroToTwo = "0-2"
    case passFail = "pass/fail"

    public var maxScore: Double {
        switch self {
        case .zeroToTwo: 2
        case .passFail: 1
        }
    }

    public var prompt: String {
        switch self {
        case .zeroToTwo: "0, 1 or 2"
        case .passFail: "0 (fail) or 1 (pass)"
        }
    }

    public func clamp(_ score: Double) -> Double {
        let rounded = score.rounded()
        return min(max(rounded, 0), maxScore)
    }
}

public struct EvalCriterion: Codable, Sendable, Hashable {
    public var name: String
    public var scale: EvalScale
    public var guidance: String

    public init(name: String, scale: EvalScale, guidance: String) {
        self.name = name
        self.scale = scale
        self.guidance = guidance
    }
}

public struct EvalRubric: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var target: EvalRubricTarget
    public var criteria: [EvalCriterion]

    public init(id: String, target: EvalRubricTarget, criteria: [EvalCriterion]) {
        self.id = id
        self.target = target
        self.criteria = criteria
    }
}

public struct EvalLabelScore: Codable, Sendable, Hashable {
    public var name: String
    public var score: Double

    public init(name: String, score: Double) {
        self.name = name
        self.score = score
    }
}

public struct EvalJudgeLabel: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var rubric: String
    public var sample: String
    public var scores: [EvalLabelScore]

    public init(id: String, rubric: String, sample: String, scores: [EvalLabelScore]) {
        self.id = id
        self.rubric = rubric
        self.sample = sample
        self.scores = scores
    }
}

public struct EvalSuite: Sendable, Hashable {
    public var root: URL
    public var cases: [EvalCase]
    public var rubrics: [String: EvalRubric]
    public var labels: [EvalJudgeLabel]

    public init(root: URL, cases: [EvalCase], rubrics: [String: EvalRubric], labels: [EvalJudgeLabel]) {
        self.root = root
        self.cases = cases
        self.rubrics = rubrics
        self.labels = labels
    }

    public func caseDirectory(_ id: String) -> URL {
        root.appending(path: "cases/\(id)", directoryHint: .isDirectory)
    }

    public func file(_ path: String, inCase id: String) -> URL {
        caseDirectory(id).appending(path: path)
    }

    public func cases(_ ids: [String]) throws -> [EvalCase] {
        guard !ids.isEmpty else { return cases }
        return try ids.map { id in
            guard let found = cases.first(where: { $0.id == id }) else { throw EvalSuiteError.unknownCase(id) }
            return found
        }
    }
}
