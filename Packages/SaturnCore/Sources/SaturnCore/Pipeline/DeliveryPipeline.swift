import Foundation
import Yams

public enum Pipeline {
    public static let maxRounds = 3
    public static let id = "delivery"
    static let roundsKey = "check->changes_requested"
}

public enum StepOutcome {
    public static let done = "done"
    public static let approved = "approved"
    public static let changesRequested = "changes_requested"
    public static let passed = "passed"
    public static let failed = "failed"

    public static func isPassing(_ outcome: String) -> Bool {
        [done, approved, passed].contains(outcome)
    }
}

public enum StepKind: String, Sendable, Hashable, Codable, CaseIterable {
    case plan
    case build
    case checks
    case gates
    case check
    case approve
    case merge
}

public struct PipelineStep: Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: StepKind
    public var title: String
    public var agent: AgentKind?
    public var profile: String?
    public var model: String?
    public var instructions: String
    public var tests: Bool

    public init(
        id: String, kind: StepKind, title: String, agent: AgentKind? = nil, profile: String? = nil, model: String? = nil,
        instructions: String = "", tests: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.agent = agent
        self.profile = profile
        self.model = model
        self.instructions = instructions
        self.tests = tests
    }

    public var displayTitle: String { title }
}

public struct PipelineChecker: Sendable, Hashable, Codable {
    public var name: String
    public var role: String
    public var model: String?

    public init(name: String, role: String, model: String? = nil) {
        self.name = name
        self.role = role
        self.model = model
    }

    public var stepID: String { DeliveryPipeline.checkPrefix + name }
    public var tests: Bool {
        [role, name].contains { label in
            !Self.testTokens.isDisjoint(with: label.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
    }

    static let testTokens: Set<String> = ["qa", "tester"]
}

public struct PipelineCrew: Sendable, Hashable, Codable {
    public var builder: String?
    public var checkers: [PipelineChecker]

    public init(builder: String? = nil, checkers: [PipelineChecker] = []) {
        self.builder = builder
        self.checkers = checkers
    }

    public init(workers: [SpecWorker], config: ProjectConfig? = nil) {
        func kind(of worker: SpecWorker) -> AgentKind { config?.agentProfile(worker.role)?.kind ?? worker.kind }
        self.builder = workers.first { kind(of: $0) == .builder && config?.agentProfile($0.role) != nil }?.role
        var seen = Set<String>()
        let listed = workers.filter { kind(of: $0) == .checker && seen.insert($0.name).inserted }
            .map { PipelineChecker(name: $0.name, role: $0.role, model: $0.model) }
        self.checkers = listed
    }

    public static let standardCheckers = [
        PipelineChecker(name: "Code Reviewer", role: AgentKind.checker.rawValue),
        PipelineChecker(name: "QA", role: AgentKind.checker.rawValue),
    ]
    public static let standard = PipelineCrew(checkers: standardCheckers)
}

public struct DeliveryPipeline: Sendable, Hashable {
    public static let planID = "plan"
    public static let buildID = "build"
    public static let checksID = "checks"
    public static let gatesID = "gates"
    public static let approveID = "approve"
    public static let mergeID = "merge"
    public static let checkPrefix = "check:"
    static let legacyEndID = "end"

    public var steps: [PipelineStep]

    public init(steps: [PipelineStep]) {
        self.steps = steps
    }

    public init(crew: PipelineCrew = PipelineCrew()) {
        let checks = crew.checkers.map { checker in
            PipelineStep(
                id: checker.stepID, kind: .check, title: checker.name, agent: .checker,
                profile: AgentKind(id: checker.role) == nil ? checker.role : nil, model: checker.model,
                instructions: checker.tests ? Self.qaInstructions : Self.reviewInstructions, tests: checker.tests
            )
        }
        self.steps = [
            PipelineStep(id: Self.planID, kind: .plan, title: "Plan & split the task", agent: .pilot, instructions: Self.planInstructions),
            PipelineStep(
                id: Self.buildID, kind: .build, title: "Build the plan", agent: .builder, profile: crew.builder,
                instructions: Self.buildInstructions
            ),
            PipelineStep(id: Self.checksID, kind: .checks, title: "Checks"),
            PipelineStep(id: Self.gatesID, kind: .gates, title: "Gates"),
        ] + checks + [
            PipelineStep(id: Self.approveID, kind: .approve, title: "You approve"),
            PipelineStep(id: Self.mergeID, kind: .merge, title: "Merge"),
        ]
    }

    public var firstStep: PipelineStep? { steps.first }
    public var checks: [PipelineStep] { steps.filter { $0.kind == .check } }
    public var mergeStep: PipelineStep? { steps.first { $0.kind == .merge } }

    public func step(_ id: String) -> PipelineStep? {
        steps.first { $0.id == id }
    }

    public func first(_ kind: StepKind) -> PipelineStep? {
        steps.first { $0.kind == kind }
    }

    public func forward(from step: PipelineStep) -> PipelineStep? {
        next(after: step.id)
    }

    public func next(after id: String) -> PipelineStep? {
        guard let index = steps.firstIndex(where: { $0.id == id }), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    public static func isMerge(_ stepID: String?) -> Bool {
        stepID == mergeID || stepID == legacyEndID
    }

    public static func checkID(_ name: String) -> String { checkPrefix + name }

    public static let guide = "Every run follows one fixed pipeline: you plan, the builders build in parallel, Saturn runs the project's checks (.saturn/checks.yaml) and gates, then each checker the spec lists (such as a code reviewer, then a QA tester) checks the work in order. If a checker requests changes or fails, the work goes back to the builders with its notes and through every checker again, up to \(Pipeline.maxRounds) rounds; after that the run waits for the user. Then the user approves and the work joins the project's merge queue."

    static let planInstructions = "Plan only within the approved spec’s workers. Deliver working, tested, reviewable work first; give each task distinct files, merging only tasks that would edit the same files; then split big work (especially changes spanning >2 distinct areas or >15 files) into parallel builder tasks (typically 2–3 builders) so each stays lean, and keep small work as one task. When the spec freezes exact protocol/interface shapes, split backend/engine and UI/client areas into separate parallel builders that test against that contract. Name the files each task owns and the AGENTS.md of each area it touches, assign every task to a builder, and submit the plan."
    static let buildInstructions = "Build your task from the plan in your own worktree, run the affected tests, attach screenshots for UI changes, and commit."
    static let reviewInstructions = "Read every branch against the spec. Pin real findings with confidence. Approve, or request changes naming the agent and file."
    static let qaInstructions = "Build and run the app, use the changed feature through its full flow, run only the tests the recorded check results don’t cover, attach screenshots, and report passed or failed."
}

extension DeliveryPipeline {
    public static func legacy(snapshot: String) -> DeliveryPipeline? {
        guard !snapshot.isEmpty, let legacy = try? YAMLDecoder().decode(LegacySnapshot.self, from: snapshot) else { return nil }
        var built = false
        var steps: [PipelineStep] = legacy.steps.compactMap { step in
            guard var kind = step.kind else { return nil }
            if kind == .plan, built { kind = .check }
            if kind == .build { built = true }
            return PipelineStep(
                id: step.id, kind: kind, title: step.title ?? step.id, agent: step.agentKind,
                profile: step.isProfile ? step.agent : nil, model: step.model, instructions: step.instructions ?? "",
                tests: kind == .check && step.routes.contains(StepOutcome.passed)
            )
        }
        steps.append(PipelineStep(id: legacyEndID, kind: .merge, title: "Merge"))
        return DeliveryPipeline(steps: steps)
    }

    private struct LegacySnapshot: Decodable {
        var steps: [LegacyStep]
    }

    private struct LegacyStep: Decodable {
        var id: String
        var type: String
        var title: String?
        var agent: String?
        var role: String?
        var model: String?
        var instructions: String?
        var routes: Set<String>

        enum CodingKeys: String, CodingKey {
            case id, type, title, agent, role, model, instructions, routes
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            type = try container.decode(String.self, forKey: .type)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            agent = try container.decodeIfPresent(String.self, forKey: .agent) ?? container.decodeIfPresent(String.self, forKey: .role)
            model = try container.decodeIfPresent(String.self, forKey: .model)
            instructions = try container.decodeIfPresent(String.self, forKey: .instructions)
            let routes = (try? container.decodeIfPresent([String: LegacyRoute].self, forKey: .routes)) ?? nil
            self.routes = Set(routes.map { Array($0.keys) } ?? [])
        }

        var agentKind: AgentKind? { agent.map(AgentKind.guessing(roleID:)) }
        var isProfile: Bool { agent.map { AgentKind(id: $0) == nil } ?? false }

        var kind: StepKind? {
            switch type {
            case "spawn": .build
            case "approval": .approve
            case "check": .checks
            case "gates": .gates
            case "agent" where agentKind == .pilot: .plan
            case "agent" where agentKind == .builder: .build
            case "agent": .check
            default: nil
            }
        }
    }

    private struct LegacyRoute: Decodable {
        init(from decoder: Decoder) throws {}
    }
}
