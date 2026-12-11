import Foundation

public struct RunGraph: Sendable, Hashable {
    public enum NodeState: String, Sendable, Hashable {
        case upcoming
        case visited
        case running
        case waiting
        case paused
        case failed
    }

    public struct Node: Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        public var kind: StepKind?
        public var agent: AgentKind?
        public var layer: Int
        public var column: Int
        public var visits: Int
        public var state: NodeState

        public var isEnd: Bool { kind == .merge }
    }

    public struct Edge: Sendable, Hashable, Identifiable {
        public var from: String
        public var to: String
        public var outcome: String?
        public var maxLoops: Int?
        public var isLoopBack: Bool
        public var timesTaken: Int

        public var id: String { "\(from)|\(outcome ?? "next")|\(to)" }
        public var label: String? { outcome.map(RunTimeline.title(forOutcome:)) }
    }

    public struct Transition: Sendable, Hashable {
        public var from: RunStep
        public var to: RunStep
    }

    public var nodes: [Node]
    public var edges: [Edge]

    public var layerCount: Int { (nodes.map(\.layer).max() ?? -1) + 1 }
    public var columnCount: Int {
        Dictionary(grouping: nodes, by: \.layer).values.map(\.count).max() ?? 0
    }

    public func node(_ id: String) -> Node? {
        nodes.first { $0.id == id }
    }

    public init(pipeline: DeliveryPipeline, run: Run, steps: [RunStep], hold: RunHold?) {
        let ordered = steps.sorted { ($0.id ?? 0) < ($1.id ?? 0) }
        self.nodes = pipeline.steps.enumerated().map { index, step in
            Node(
                id: step.id, title: step.displayTitle, kind: step.kind, agent: step.agent,
                layer: index, column: 0, visits: Self.visits(of: step.id, in: ordered),
                state: Self.state(of: step.id, run: run, hold: hold, steps: ordered)
            )
        }
        let candidates = Self.edges(of: pipeline)
        var taken: [String: Int] = [:]
        for transition in Self.transitions(ordered) {
            if let edge = Self.edge(for: transition, among: candidates) {
                taken[edge.id, default: 0] += 1
            }
        }
        self.edges = candidates.map { edge in
            var edge = edge
            edge.timesTaken = taken[edge.id] ?? 0
            return edge
        }
    }

    public static func edges(of pipeline: DeliveryPipeline) -> [Edge] {
        guard let build = pipeline.first(.build) else { return [] }
        var edges: [Edge] = []
        for step in pipeline.steps {
            if let next = pipeline.forward(from: step) {
                edges.append(Edge(from: step.id, to: next.id, outcome: passing(step), maxLoops: nil, isLoopBack: false, timesTaken: 0))
            }
            if step.kind == .gates || step.kind == .check || step.kind == .approve {
                let outcome = step.tests ? StepOutcome.failed : StepOutcome.changesRequested
                let limit = step.kind == .check ? Pipeline.maxRounds : nil
                edges.append(Edge(from: step.id, to: build.id, outcome: outcome, maxLoops: limit, isLoopBack: true, timesTaken: 0))
            }
        }
        return edges
    }

    static func passing(_ step: PipelineStep) -> String? {
        switch step.kind {
        case .checks, .gates: StepOutcome.passed
        case .check: step.tests ? StepOutcome.passed : StepOutcome.approved
        case .approve: StepOutcome.approved
        case .plan, .build, .merge: nil
        }
    }

    public static func transitions(_ steps: [RunStep]) -> [Transition] {
        let ordered = steps.sorted { ($0.id ?? 0) < ($1.id ?? 0) }
        return zip(ordered, ordered.dropFirst()).compactMap { previous, next in
            let isRetry = previous.stepId == next.stepId && previous.iteration == next.iteration
            guard !isRetry, previous.status == .succeeded else { return nil }
            return Transition(from: previous, to: next)
        }
    }

    static func edge(for transition: Transition, among edges: [Edge]) -> Edge? {
        let candidates = edges.filter { $0.from == transition.from.stepId && $0.to == transition.to.stepId }
        return candidates.first { $0.outcome != nil && $0.outcome == transition.from.outcome }
            ?? candidates.first { $0.outcome == nil }
            ?? candidates.first
    }

    static func visits(of stepId: String, in steps: [RunStep]) -> Int {
        Set(steps.filter { $0.stepId == stepId }.map(\.iteration)).count
    }

    static func state(of stepId: String, run: Run, hold: RunHold?, steps: [RunStep]) -> NodeState {
        let visited = steps.contains { $0.stepId == stepId }
        guard stepId == run.currentStep else { return visited ? .visited : .upcoming }
        switch run.status {
        case .pending, .running, .queuedToMerge:
            return .running
        case .waitingOnYou where hold?.isPilotFixing == true:
            return .running
        case .waitingOnYou:
            return hold.map { [.stepFailed, .timedOut].contains($0.reason) } == true ? .failed : .waiting
        case .paused, .interrupted:
            return .paused
        case .failed:
            return .failed
        case .succeeded:
            return .visited
        case .cancelled:
            return visited ? .visited : .upcoming
        }
    }
}
