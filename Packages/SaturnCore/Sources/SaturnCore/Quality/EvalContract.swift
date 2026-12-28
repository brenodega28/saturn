import Foundation

public enum EvalOutcome: String, Codable, Sendable, Hashable, CaseIterable {
    case mergedFirstTry
    case mergedAfterRework
    case closed
    case failed
}

public struct EvalConfigTag: Codable, Sendable, Hashable {
    public var saturnVersion: String
    public var promptHash: String
    public var models: [String: String]

    public init(saturnVersion: String, promptHash: String, models: [String: String]) {
        self.saturnVersion = saturnVersion
        self.promptHash = promptHash
        self.models = models
    }
}

public struct EvalMachine: Codable, Sendable, Hashable {
    public var daemonID: String
    public var name: String

    public init(daemonID: String, name: String) {
        self.daemonID = daemonID
        self.name = name
    }
}

public struct EvalOutcomeCounts: Codable, Sendable, Hashable {
    public var mergedFirstTry: Int
    public var mergedAfterRework: Int
    public var closed: Int
    public var failed: Int

    public init(mergedFirstTry: Int = 0, mergedAfterRework: Int = 0, closed: Int = 0, failed: Int = 0) {
        self.mergedFirstTry = mergedFirstTry
        self.mergedAfterRework = mergedAfterRework
        self.closed = closed
        self.failed = failed
    }
}

public struct EvalProjectMetrics: Codable, Sendable, Hashable, Identifiable {
    public var projectID: Int64
    public var name: String
    public var runs: Int
    public var outcomes: EvalOutcomeCounts
    public var firstTryRate: Double?
    public var reworkRate: Double?
    public var checkFailFirstRate: Double?
    public var sentBackRate: Double?
    public var costUSD: Double
    public var costPerApprovedUSD: Double?
    public var medianMinutesToMerge: Double?
    public var userInterventions: Int

    public var id: Int64 { projectID }

    public init(
        projectID: Int64, name: String, runs: Int, outcomes: EvalOutcomeCounts,
        firstTryRate: Double?, reworkRate: Double?, checkFailFirstRate: Double?, sentBackRate: Double?,
        costUSD: Double, costPerApprovedUSD: Double?, medianMinutesToMerge: Double?, userInterventions: Int
    ) {
        self.projectID = projectID
        self.name = name
        self.runs = runs
        self.outcomes = outcomes
        self.firstTryRate = firstTryRate
        self.reworkRate = reworkRate
        self.checkFailFirstRate = checkFailFirstRate
        self.sentBackRate = sentBackRate
        self.costUSD = costUSD
        self.costPerApprovedUSD = costPerApprovedUSD
        self.medianMinutesToMerge = medianMinutesToMerge
        self.userInterventions = userInterventions
    }
}

public struct EvalConfigMetrics: Codable, Sendable, Hashable {
    public var configTag: EvalConfigTag?
    public var runs: Int
    public var firstTryRate: Double?
    public var reworkRate: Double?
    public var costPerApprovedUSD: Double?
    public var medianMinutesToMerge: Double?

    public var label: String {
        guard let configTag else { return "untagged" }
        return "\(configTag.saturnVersion) · \(configTag.promptHash.prefix(8))"
    }

    public init(
        configTag: EvalConfigTag?, runs: Int, firstTryRate: Double?, reworkRate: Double?,
        costPerApprovedUSD: Double?, medianMinutesToMerge: Double?
    ) {
        self.configTag = configTag
        self.runs = runs
        self.firstTryRate = firstTryRate
        self.reworkRate = reworkRate
        self.costPerApprovedUSD = costPerApprovedUSD
        self.medianMinutesToMerge = medianMinutesToMerge
    }
}

public struct EvalWeekMetrics: Codable, Sendable, Hashable, Identifiable {
    public var start: Date
    public var runs: Int
    public var approvedChanges: Int
    public var firstTryRate: Double?
    public var reworkRate: Double?
    public var checkFailFirstRate: Double?
    public var costUSD: Double
    public var costPerApprovedUSD: Double?

    public var id: Date { start }

    public init(
        start: Date, runs: Int, approvedChanges: Int, firstTryRate: Double?, reworkRate: Double?,
        checkFailFirstRate: Double?, costUSD: Double, costPerApprovedUSD: Double?
    ) {
        self.start = start
        self.runs = runs
        self.approvedChanges = approvedChanges
        self.firstTryRate = firstTryRate
        self.reworkRate = reworkRate
        self.checkFailFirstRate = checkFailFirstRate
        self.costUSD = costUSD
        self.costPerApprovedUSD = costPerApprovedUSD
    }
}

public struct EvalMetrics: Codable, Sendable, Hashable {
    public var machine: EvalMachine
    public var since: Date
    public var until: Date
    public var projects: [EvalProjectMetrics]
    public var byConfig: [EvalConfigMetrics]
    public var weeks: [EvalWeekMetrics]

    public init(
        machine: EvalMachine, since: Date, until: Date, projects: [EvalProjectMetrics],
        byConfig: [EvalConfigMetrics], weeks: [EvalWeekMetrics]
    ) {
        self.machine = machine
        self.since = since
        self.until = until
        self.projects = projects
        self.byConfig = byConfig
        self.weeks = weeks
    }
}

public struct EvalFilter: Codable, Sendable, Hashable {
    public var daemonID: String?
    public var projectID: Int64?
    public var projectName: String?
    public var since: Date
    public var until: Date

    public init(daemonID: String? = nil, projectID: Int64? = nil, projectName: String? = nil, since: Date, until: Date) {
        self.daemonID = daemonID
        self.projectID = projectID
        self.projectName = projectName
        self.since = since
        self.until = until
    }
}

public enum EvalCaseKind: String, Codable, Sendable, Hashable, CaseIterable {
    case replay
    case rubric
    case plantedBug
}

public struct EvalCaseSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: EvalCaseKind
    public var title: String
    public var baselineCostUSD: Double

    public init(id: String, kind: EvalCaseKind, title: String, baselineCostUSD: Double) {
        self.id = id
        self.kind = kind
        self.title = title
        self.baselineCostUSD = baselineCostUSD
    }
}

public enum EvalAttemptStatus: String, Codable, Sendable, Hashable, CaseIterable {
    case queued
    case running
    case passed
    case failed
    case cancelled
}

public enum EvalFailure: String, Codable, Sendable, Hashable, CaseIterable {
    case unansweredQuestion
    case timeout
    case hiddenTestsFailed
    case checkFailed
    case diffOutsideExpectedPaths
    case pipelineFailed
    case setupFailed
    case judgeFailed
    case cancelled
}

public struct EvalCriterionScore: Codable, Sendable, Hashable {
    public var name: String
    public var score: Double
    public var maxScore: Double
    public var rationale: String?

    public init(name: String, score: Double, maxScore: Double, rationale: String? = nil) {
        self.name = name
        self.score = score
        self.maxScore = maxScore
        self.rationale = rationale
    }
}

public struct EvalAttempt: Codable, Sendable, Hashable {
    public var attempt: Int
    public var status: EvalAttemptStatus
    public var passed: Bool
    public var score: Double?
    public var criteria: [EvalCriterionScore]
    public var recall: Double?
    public var precision: Double?
    public var costUSD: Double
    public var minutes: Double
    public var failure: EvalFailure?
    public var detail: String?

    public init(
        attempt: Int, status: EvalAttemptStatus, passed: Bool = false, score: Double? = nil,
        criteria: [EvalCriterionScore] = [], recall: Double? = nil, precision: Double? = nil,
        costUSD: Double = 0, minutes: Double = 0, failure: EvalFailure? = nil, detail: String? = nil
    ) {
        self.attempt = attempt
        self.status = status
        self.passed = passed
        self.score = score
        self.criteria = criteria
        self.recall = recall
        self.precision = precision
        self.costUSD = costUSD
        self.minutes = minutes
        self.failure = failure
        self.detail = detail
    }
}

public struct EvalCaseResult: Codable, Sendable, Hashable, Identifiable {
    public var caseID: String
    public var kind: EvalCaseKind
    public var title: String
    public var attempts: [EvalAttempt]

    public var id: String { caseID }

    public init(caseID: String, kind: EvalCaseKind, title: String, attempts: [EvalAttempt]) {
        self.caseID = caseID
        self.kind = kind
        self.title = title
        self.attempts = attempts
    }
}

public struct EvalTotals: Codable, Sendable, Hashable {
    public var passRate: Double?
    public var meanRubricScore: Double?
    public var pinRecall: Double?
    public var pinPrecision: Double?
    public var costUSD: Double
    public var judgeAgreement: Double?

    public init(
        passRate: Double? = nil, meanRubricScore: Double? = nil, pinRecall: Double? = nil,
        pinPrecision: Double? = nil, costUSD: Double = 0, judgeAgreement: Double? = nil
    ) {
        self.passRate = passRate
        self.meanRubricScore = meanRubricScore
        self.pinRecall = pinRecall
        self.pinPrecision = pinPrecision
        self.costUSD = costUSD
        self.judgeAgreement = judgeAgreement
    }
}

public enum EvalRunState: String, Codable, Sendable, Hashable, CaseIterable {
    case running
    case finished
    case cancelled
    case failed
}

public struct EvalSuiteRun: Codable, Sendable, Hashable, Identifiable {
    public var runID: String
    public var state: EvalRunState
    public var startedAt: Date
    public var endedAt: Date?
    public var configTag: EvalConfigTag?
    public var judgeModel: String
    public var repeats: Int
    public var cases: [EvalCaseResult]
    public var totals: EvalTotals

    public var id: String { runID }

    public init(
        runID: String, state: EvalRunState, startedAt: Date, endedAt: Date?, configTag: EvalConfigTag?,
        judgeModel: String, repeats: Int, cases: [EvalCaseResult], totals: EvalTotals
    ) {
        self.runID = runID
        self.state = state
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.configTag = configTag
        self.judgeModel = judgeModel
        self.repeats = repeats
        self.cases = cases
        self.totals = totals
    }
}

public struct EvalProgress: Codable, Sendable, Hashable {
    public var runID: String
    public var caseID: String
    public var attempt: Int
    public var status: EvalAttemptStatus
    public var costUSD: Double

    public init(runID: String, caseID: String, attempt: Int, status: EvalAttemptStatus, costUSD: Double) {
        self.runID = runID
        self.caseID = caseID
        self.attempt = attempt
        self.status = status
        self.costUSD = costUSD
    }
}

public struct EvalEstimate: Codable, Sendable, Hashable {
    public var estimatedUSD: Double
    public var estimatedMinutes: Double

    public init(estimatedUSD: Double, estimatedMinutes: Double) {
        self.estimatedUSD = estimatedUSD
        self.estimatedMinutes = estimatedMinutes
    }
}

public struct EvalCaseList: Codable, Sendable, Hashable {
    public var cases: [EvalCaseSummary]

    public init(cases: [EvalCaseSummary]) {
        self.cases = cases
    }
}

public struct EvalRunStarted: Codable, Sendable, Hashable {
    public var runID: String

    public init(runID: String) {
        self.runID = runID
    }
}

public struct EvalExportResult: Codable, Sendable, Hashable {
    public var indexPath: String
    public var resultsPath: String
    public var versionsIndexPath: String

    public init(indexPath: String, resultsPath: String, versionsIndexPath: String) {
        self.indexPath = indexPath
        self.resultsPath = resultsPath
        self.versionsIndexPath = versionsIndexPath
    }
}

public enum EvalReportRenderer {}

public enum EvalCommands {
    public struct Metrics: DaemonCommand {
        public static let name = "eval.metrics"
        public typealias Response = EvalMetrics
        public var projectID: Int64?
        public var since: Date
        public var until: Date
        public init(projectID: Int64? = nil, since: Date, until: Date) {
            self.projectID = projectID
            self.since = since
            self.until = until
        }
    }

    public struct SuiteList: DaemonCommand {
        public static let name = "eval.suite.list"
        public typealias Response = EvalCaseList
        public var repoPath: String?
        public init(repoPath: String? = nil) { self.repoPath = repoPath }
    }

    public struct SuiteEstimate: DaemonCommand {
        public static let name = "eval.suite.estimate"
        public typealias Response = EvalEstimate
        public var caseIDs: [String]
        public var repeats: Int
        public var repoPath: String?
        public init(caseIDs: [String], repeats: Int, repoPath: String? = nil) {
            self.caseIDs = caseIDs
            self.repeats = repeats
            self.repoPath = repoPath
        }
    }

    public struct SuiteRun: DaemonCommand {
        public static let name = "eval.suite.run"
        public typealias Response = EvalRunStarted
        public var caseIDs: [String]
        public var repeats: Int
        public var models: [String: String]?
        public var judgeModel: String?
        public var repoPath: String?
        public init(caseIDs: [String], repeats: Int, models: [String: String]? = nil, judgeModel: String? = nil, repoPath: String? = nil) {
            self.caseIDs = caseIDs
            self.repeats = repeats
            self.models = models
            self.judgeModel = judgeModel
            self.repoPath = repoPath
        }
    }

    public struct SuiteCancel: DaemonCommand {
        public static let name = "eval.suite.cancel"
        public var runID: String
        public init(runID: String) { self.runID = runID }
    }

    public struct SuiteRuns: DaemonCommand {
        public static let name = "eval.suite.runs"
        public typealias Response = [EvalSuiteRun]
        public init() {}
    }

    public struct SuiteResults: DaemonCommand {
        public static let name = "eval.suite.results"
        public typealias Response = EvalSuiteRun
        public var runID: String
        public init(runID: String) { self.runID = runID }
    }

    public struct SuiteExport: DaemonCommand {
        public static let name = "eval.suite.export"
        public typealias Response = EvalExportResult
        public var runID: String
        public var repoPath: String
        public var version: String
        public init(runID: String, repoPath: String, version: String) {
            self.runID = runID
            self.repoPath = repoPath
            self.version = version
        }
    }
}
