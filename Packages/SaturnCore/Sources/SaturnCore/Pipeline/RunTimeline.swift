import Foundation
import GRDB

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
        self.init(run: run, pipeline: pipeline, steps: steps, hold: hold, inbox: inbox, decodeOutputs: true)
    }

    init(run: Run, pipeline: DeliveryPipeline, steps: [RunStep], hold: RunHold?, inbox: [ChatRequest], decodeOutputs: Bool) {
        let decoder = decodeOutputs ? JSONDecoder() : nil
        self.entries = steps.compactMap { step in
            guard let id = step.id else { return nil }
            let output = decoder.map { Self.decodeOutput(step.output, decoder: $0) } ?? StepOutput()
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

    static func decodeOutput(_ text: String?, decoder: JSONDecoder = JSONDecoder()) -> StepOutput {
        guard let text, !text.isEmpty else { return StepOutput() }
        return (try? decoder.decode(StepOutput.self, from: Data(text.utf8))) ?? StepOutput()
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
    static func decodeEngineState(_ text: String?, decoder: JSONDecoder = JSONDecoder()) -> RunEngineState {
        guard let text, !text.isEmpty, text != "{}" else { return RunEngineState() }
        return (try? decoder.decode(RunEngineState.self, from: Data(text.utf8))) ?? RunEngineState()
    }

    static func fetchEngineStates(_ db: Database, runIds: [Int64]) throws -> [Int64: RunEngineState] {
        guard !runIds.isEmpty else { return [:] }
        let decoder = JSONDecoder()
        var states: [Int64: RunEngineState] = [:]
        states.reserveCapacity(runIds.count)
        for chunk in chunkedIDs(runIds) {
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = try Row.fetchAll(db, sql: "SELECT id, engineState FROM run WHERE id IN (\(placeholders))", arguments: StatementArguments(chunk))
            for row in rows {
                let id: Int64 = row["id"]
                let text: String? = row["engineState"]
                states[id] = decodeEngineState(text, decoder: decoder)
            }
        }
        return states
    }

    static func buildTimelines(
        for runs: [Run],
        states: [Int64: RunEngineState],
        stepsByRun: [Int64: [RunStep]],
        requestsByRun: [Int64: [ChatRequest]],
        decodeOutputs: Bool = true
    ) -> [Int64: RunTimeline] {
        var timelines: [Int64: RunTimeline] = [:]
        timelines.reserveCapacity(runs.count)
        var snapshotPipelines: [String: DeliveryPipeline] = [:]
        for run in runs {
            guard let id = run.id else { continue }
            let state = states[id] ?? RunEngineState()
            let pipeline: DeliveryPipeline
            if let crew = state.crew {
                pipeline = DeliveryPipeline(crew: crew)
            } else if let cached = snapshotPipelines[run.workflowSnapshot] {
                pipeline = cached
            } else {
                let parsed = RunEngine.pipeline(for: run, crew: nil)
                snapshotPipelines[run.workflowSnapshot] = parsed
                pipeline = parsed
            }
            timelines[id] = RunTimeline(
                run: run, pipeline: pipeline, steps: stepsByRun[id] ?? [],
                hold: state.hold, inbox: requestsByRun[id] ?? [], decodeOutputs: decodeOutputs
            )
        }
        return timelines
    }

    public func timeline(for run: Run, pipeline: DeliveryPipeline) throws -> RunTimeline {
        guard let runID = run.id else { throw RunEngineError.runNotFound }
        return try writer.read { db in
            let steps = try RunStep.filter(RunStep.Columns.runId == runID).order(Column("id")).fetchAll(db)
            let stateText = try String.fetchOne(db, sql: "SELECT engineState FROM run WHERE id = ?", arguments: [runID])
            let state = try RunEngineState.decode(stateText ?? "{}")
            let inbox = try ChatRequest
                .filter(ChatRequest.Columns.runId == runID)
                .order(ChatRequest.Columns.createdAt, Column("id"))
                .fetchAll(db)
            return RunTimeline(run: run, pipeline: pipeline, steps: steps, hold: state.hold, inbox: inbox)
        }
    }
}

extension AppDatabase {
    public func pipeline(for run: Run) -> DeliveryPipeline {
        RunEngine.pipeline(for: run, crew: run.id.flatMap { try? engineState(runId: $0) }?.crew)
    }
}
