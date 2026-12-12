import Foundation

public struct RunTimeline: Sendable, Hashable {
    public struct Entry: Sendable, Hashable, Identifiable {
        public var id: Int64
        public var stepId: String
        public var title: String
        public var kind: StepKind?
        public var iteration: Int
        public var status: RunStepStatus
        public var outcome: String?
        public var summary: String?
        public var issues: [ReviewIssue]
        public var plan: Plan?
        public var costUSD: Double
        public var startedAt: Date
        public var endedAt: Date?

        public var outcomeTitle: String? { outcome.map(RunTimeline.title(forOutcome:)) }
    }

    public enum StageState: String, Sendable, Hashable {
        case done
        case current
        case waiting
        case failed
        case upcoming
    }

    public struct Stage: Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        public var state: StageState
    }

    public var entries: [Entry]
    public var stages: [Stage]
    public var currentStepTitle: String?
    public var questions: [ChatRequest]
    public var holdItem: ChatRequest?
    public var pilotFixing: String?

    public init(run: Run, pipeline: DeliveryPipeline, steps: [RunStep], hold: RunHold?, inbox: [ChatRequest] = []) {
        self.entries = steps.compactMap { step in
            guard let id = step.id else { return nil }
            let output = Self.decodeOutput(step.output)
            return Entry(
                id: id, stepId: step.stepId, title: Self.title(ofStep: step.stepId, in: pipeline),
                kind: pipeline.step(step.stepId)?.kind, iteration: step.iteration, status: step.status,
                outcome: step.outcome, summary: output.verdict?.summary ?? output.summary,
                issues: output.verdict?.issues ?? [], plan: output.plan, costUSD: step.costUSD, startedAt: step.startedAt, endedAt: step.endedAt
            )
        }
        self.stages = Self.stages(run: run, pipeline: pipeline, steps: steps, hold: hold)
        self.currentStepTitle = run.currentStep.map { Self.title(ofStep: $0, in: pipeline) }
        self.questions = inbox.filter { $0.kind == .question && $0.status == .open }
        self.holdItem = hold?.requestId.flatMap { id in inbox.first { $0.id == id } }
        self.pilotFixing = hold?.pilotFixingTitle
    }

    public var approvedPlan: Plan? {
        entries.last { $0.status == .succeeded && $0.plan != nil }?.plan
    }

    public static func title(ofStep stepId: String, in pipeline: DeliveryPipeline) -> String {
        if let step = pipeline.step(stepId) { return step.displayTitle }
        if DeliveryPipeline.isMerge(stepId) { return "Merge" }
        if stepId.hasPrefix(DeliveryPipeline.checkPrefix) { return String(stepId.dropFirst(DeliveryPipeline.checkPrefix.count)) }
        return stepId
    }

    public static func title(forOutcome outcome: String) -> String {
        let words = outcome.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func decodeOutput(_ text: String?) -> StepOutput {
        text.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) } ?? StepOutput()
    }

    static func stages(run: Run, pipeline: DeliveryPipeline, steps: [RunStep], hold: RunHold?) -> [Stage] {
        let ids = pipeline.steps.map(\.id)
        let succeeded = Set(steps.filter { $0.status == .succeeded }.map(\.stepId))
        return ids.map { id in
            let state: StageState
            if run.status == .succeeded {
                state = succeeded.contains(id) || DeliveryPipeline.isMerge(id) ? .done : .upcoming
            } else if id == run.currentStep {
                switch run.status {
                case .failed: state = .failed
                case .waitingOnYou where hold?.isPilotFixing == true: state = .current
                case .waitingOnYou: state = hold.map { [.stepFailed, .timedOut].contains($0.reason) } == true ? .failed : .waiting
                case .cancelled: state = .upcoming
                default: state = .current
                }
            } else {
                state = succeeded.contains(id) ? .done : .upcoming
            }
            return Stage(id: id, title: title(ofStep: id, in: pipeline), state: state)
        }
    }
}

extension AppDatabase {
    public func timeline(for run: Run, pipeline: DeliveryPipeline) throws -> RunTimeline {
        guard let runID = run.id else { throw RunEngineError.runNotFound }
        return RunTimeline(
            run: run, pipeline: pipeline, steps: try runSteps(runId: runID),
            hold: try engineState(runId: runID).hold, inbox: try chatRequests(runId: runID)
        )
    }
}

extension AppDatabase {
    public func pipeline(for run: Run) -> DeliveryPipeline {
        RunEngine.pipeline(for: run, crew: run.id.flatMap { try? engineState(runId: $0) }?.crew)
    }
}
