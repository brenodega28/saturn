#if DEBUG
import Foundation
import SaturnCore

struct EvalCaseSelection: Equatable {
    var cases: [EvalCaseSummary] = []
    var selected: Set<String> = []

    var groups: [(kind: EvalCaseKind, cases: [EvalCaseSummary])] {
        EvalCaseKind.allCases.compactMap { kind in
            let members = cases.filter { $0.kind == kind }
            return members.isEmpty ? nil : (kind, members)
        }
    }

    var selectedIDs: [String] { cases.map(\.id).filter(selected.contains) }
    var isEmpty: Bool { selected.isEmpty }
    var baselineCostUSD: Double { cases.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.baselineCostUSD } }

    mutating func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    mutating func selectAll(kind: EvalCaseKind? = nil) {
        selected.formUnion(members(kind))
    }

    mutating func selectNone(kind: EvalCaseKind? = nil) {
        selected.subtract(members(kind))
    }

    func state(of kind: EvalCaseKind) -> SelectionState {
        let ids = members(kind)
        let count = ids.filter(selected.contains).count
        if count == 0 { return .none }
        return count == ids.count ? .all : .some
    }

    enum SelectionState { case none, some, all }

    private func members(_ kind: EvalCaseKind?) -> [String] {
        cases.filter { kind == nil || $0.kind == kind }.map(\.id)
    }
}

struct EvalCaseRollup: Identifiable, Equatable {
    let caseID: String
    let kind: EvalCaseKind
    let title: String
    let attempts: [EvalAttempt]

    var id: String { caseID }

    private var finished: [EvalAttempt] { attempts.filter { $0.status == .passed || $0.status == .failed } }
    var isRunning: Bool { attempts.contains { $0.status == .running } }
    var passRate: Double? {
        finished.isEmpty ? nil : Double(finished.filter(\.passed).count) / Double(finished.count)
    }
    var score: Double? { Self.mean(attempts.compactMap(\.score)) }
    var recall: Double? { Self.mean(attempts.compactMap(\.recall)) }
    var precision: Double? { Self.mean(attempts.compactMap(\.precision)) }
    var costUSD: Double { attempts.reduce(0) { $0 + $1.costUSD } }
    var minutes: Double { attempts.reduce(0) { $0 + $1.minutes } }
    var failures: [EvalFailure] { attempts.compactMap(\.failure) }

    init(_ result: EvalCaseResult) {
        caseID = result.caseID
        kind = result.kind
        title = result.title
        attempts = result.attempts
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

struct EvalMetricDelta: Identifiable, Equatable {
    enum Unit { case percent, score, dollars }

    let label: String
    let unit: Unit
    let current: Double?
    let previous: Double?
    let lowerIsBetter: Bool

    var id: String { label }

    var change: Double? {
        guard let current, let previous else { return nil }
        return current - previous
    }

    var improved: Bool? {
        guard let change, abs(change) > 1e-9 else { return nil }
        return lowerIsBetter ? change < 0 : change > 0
    }
}

struct EvalCaseDelta: Identifiable, Equatable {
    let caseID: String
    let title: String
    let current: Double?
    let previous: Double?

    var id: String { caseID }
    var change: Double? {
        guard let current, let previous else { return nil }
        return current - previous
    }
}

struct EvalRunComparison: Equatable {
    let previous: EvalSuiteRun
    let totals: [EvalMetricDelta]
    let cases: [EvalCaseDelta]

    init(current: EvalSuiteRun, previous: EvalSuiteRun) {
        self.previous = previous
        let now = current.totals
        let before = previous.totals
        totals = [
            EvalMetricDelta(label: "Pass rate", unit: .percent, current: now.passRate, previous: before.passRate, lowerIsBetter: false),
            EvalMetricDelta(label: "Rubric score", unit: .score, current: now.meanRubricScore, previous: before.meanRubricScore, lowerIsBetter: false),
            EvalMetricDelta(label: "Pin recall", unit: .percent, current: now.pinRecall, previous: before.pinRecall, lowerIsBetter: false),
            EvalMetricDelta(label: "Pin precision", unit: .percent, current: now.pinPrecision, previous: before.pinPrecision, lowerIsBetter: false),
            EvalMetricDelta(label: "Judge agreement", unit: .percent, current: now.judgeAgreement, previous: before.judgeAgreement, lowerIsBetter: false),
            EvalMetricDelta(label: "Cost", unit: .dollars, current: now.costUSD, previous: before.costUSD, lowerIsBetter: true),
        ]
        let earlier = Dictionary(previous.cases.map { ($0.caseID, EvalCaseRollup($0).passRate) }, uniquingKeysWith: { first, _ in first })
        cases = current.cases.map { result in
            EvalCaseDelta(caseID: result.caseID, title: result.title, current: EvalCaseRollup(result).passRate, previous: earlier[result.caseID] ?? nil)
        }
    }

    static func previous(of run: EvalSuiteRun, in history: [EvalSuiteRun]) -> EvalSuiteRun? {
        history
            .filter { $0.runID != run.runID && $0.state != .running && $0.startedAt < run.startedAt }
            .max { $0.startedAt < $1.startedAt }
    }
}

enum EvalFormat {
    static func percent(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–"
    }

    static func dollars(_ value: Double?) -> String {
        value.map { $0.formatted(.currency(code: "USD").precision(.fractionLength(2))) } ?? "–"
    }

    static func score(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "–"
    }

    static func minutes(_ value: Double?) -> String {
        guard let value else { return "–" }
        return value < 90 ? "\(Int(value.rounded())) min" : (value / 60).formatted(.number.precision(.fractionLength(1))) + " h"
    }

    static func signed(_ delta: EvalMetricDelta) -> String {
        guard let change = delta.change else { return "–" }
        let sign = change > 0 ? "+" : change < 0 ? "−" : ""
        let magnitude = abs(change)
        switch delta.unit {
        case .percent: return sign + (magnitude * 100).formatted(.number.precision(.fractionLength(0))) + " pts"
        case .score: return sign + magnitude.formatted(.number.precision(.fractionLength(2)))
        case .dollars: return sign + dollars(magnitude)
        }
    }

    static func signedPoints(_ change: Double?) -> String {
        guard let change else { return "–" }
        let sign = change > 0 ? "+" : change < 0 ? "−" : ""
        return sign + (abs(change) * 100).formatted(.number.precision(.fractionLength(0))) + " pts"
    }

    static func title(_ kind: EvalCaseKind) -> String {
        switch kind {
        case .replay: "Replay"
        case .rubric: "Rubric"
        case .plantedBug: "Planted bug"
        }
    }

    static func title(_ status: EvalAttemptStatus) -> String {
        status.rawValue.capitalized
    }

    static func title(_ failure: EvalFailure) -> String {
        switch failure {
        case .unansweredQuestion: "Unanswered question"
        case .timeout: "Timed out"
        case .hiddenTestsFailed: "Hidden tests failed"
        case .checkFailed: "Check failed"
        case .diffOutsideExpectedPaths: "Diff outside expected paths"
        case .pipelineFailed: "Pipeline failed"
        case .setupFailed: "Setup failed"
        case .judgeFailed: "Judge failed"
        case .cancelled: "Cancelled"
        }
    }
}
#endif
