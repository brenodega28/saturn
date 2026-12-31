import Foundation

public enum OversightPolicy {
    public static let prefix = "[Overseer check]"

    public static func isDue(minutes: Int, lastWake: Date?, stepStartedAt: Date, now: Date) -> Bool {
        guard minutes > 0 else { return false }
        return now.timeIntervalSince(lastWake ?? stepStartedAt) >= TimeInterval(minutes * 60)
    }

    public static func minutes(from start: Date, to now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(start) / 60))
    }
}

public struct OversightDigest: Sendable, Hashable {
    public struct Worker: Sendable, Hashable {
        public var name: String
        public var role: String
        public var status: String
        public var silentMinutes: Int
        public var backgroundJobs: [LiveBackgroundJob]
    }

    public var runId: Int64
    public var runTitle: String
    public var stepTitle: String
    public var stepMinutes: Int
    public var workers: [Worker]
    public var questions: [String]
    public var holds: [String]
    public var now: Date

    public var message: String {
        [
            "\(OversightPolicy.prefix) Saturn’s periodic check of run \(runId) “\(runTitle)” (not written by the user).",
            "Step: \(stepTitle), active \(stepMinutes) min.",
            section("Agents", workers.map(line(for:))),
            section("Open questions", questions),
            section("Holds", holds),
            Self.guidance,
        ].joined(separator: "\n")
    }

    static let guidance = "If something is stuck, fix it yourself, and try a different fix when the first doesn’t work. Go to the user only when you can’t, saying what you tried and exactly what you need. If all is well, end your turn."

    private func section(_ title: String, _ lines: [String]) -> String {
        guard !lines.isEmpty else { return "\(title): none" }
        return "\(title):\n" + lines.map { "- \($0)" }.joined(separator: "\n")
    }

    private func line(for worker: Worker) -> String {
        let jobs = worker.backgroundJobs.isEmpty
            ? "no background work"
            : "background: " + worker.backgroundJobs.map {
                "\(BackgroundWait.name(of: $0)) running \(OversightPolicy.minutes(from: $0.startedAt, to: now)) min"
            }.joined(separator: "; ")
        return "\(worker.name) (\(worker.role)): \(worker.status), silent \(worker.silentMinutes) min, \(jobs)"
    }
}

@MainActor
public final class OversightScheduler {
    public let runtime: AgentRuntime
    public var interval: Duration
    public weak var driver: AgentRunDriver?
    public private(set) var lastWakes: [Int64: Date] = [:]
    private var loop: Task<Void, Never>?

    public init(runtime: AgentRuntime, interval: Duration = .seconds(60)) {
        self.runtime = runtime
        self.interval = interval
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.sweep()
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    @discardableResult
    public func sweep(now: Date = .now) async -> [Int64] {
        guard let projects = try? runtime.database.openProjects() else { return [] }
        var woken: [Int64] = []
        var watched: Set<Int64> = []
        for project in projects {
            guard let projectId = project.id, let tasks = try? runtime.database.tasks(projectId: projectId) else { continue }
            for task in tasks {
                guard let taskId = task.id, Self.isOpen(task), let run = activeRun(of: taskId) else { continue }
                watched.insert(taskId)
                guard project.settings.oversightMinutes > 0, let step = activeStep(of: run),
                      OversightPolicy.isDue(minutes: project.settings.oversightMinutes, lastWake: lastWakes[taskId], stepStartedAt: step.startedAt, now: now),
                      let pilot = idlePilot(of: taskId) else { continue }
                pilot.send(digest(run: run, step: step, pilot: pilot.agent, now: now).message)
                lastWakes[taskId] = now
                woken.append(taskId)
            }
        }
        lastWakes = lastWakes.filter { watched.contains($0.key) }
        return woken
    }

    static func isOpen(_ task: Chat) -> Bool {
        !task.isClosed && task.finishedAt == nil && ![.done, .failed, .dismissed].contains(task.status)
    }

    private func activeRun(of taskId: Int64) -> Run? {
        guard let run = (try? runtime.database.runs(taskId: taskId))?.last, run.isActive else { return nil }
        return run
    }

    private func activeStep(of run: Run) -> RunStep? {
        guard let runId = run.id, let steps = try? runtime.database.runSteps(runId: runId) else { return nil }
        switch run.status {
        case .running:
            return steps.last { $0.status == .running && $0.endedAt == nil }
        case .waitingOnYou:
            guard let hold = (try? runtime.database.engineState(runId: runId))?.hold, hold.isPilotFixing else { return nil }
            return steps.last { $0.stepId == hold.stepId }
        default:
            return nil
        }
    }

    private func idlePilot(of taskId: Int64) -> AgentSession? {
        guard let owner = try? runtime.database.chatOwner(taskId: taskId), owner.kind == .pilot, owner.archivedAt == nil,
              let session = runtime.session(for: owner) else { return nil }
        let busy = session.isRunning || session.isQueued || session.isStopping || session.isWaitingOnBackgroundWork
            || runtime.settingUp.contains(session.id)
        let pending = session.queuedMessages.contains { $0.hasPrefix(OversightPolicy.prefix) }
        return busy || pending ? nil : session
    }

    func digest(run: Run, step: RunStep, pilot: Agent, now: Date) -> OversightDigest {
        let runId = run.id ?? 0
        let state = try? runtime.database.engineState(runId: runId)
        let pipeline = RunEngine.pipeline(for: run, crew: state?.crew)
        let crew = ((try? runtime.database.requestAgents(taskId: run.taskId)) ?? [])
            .filter { $0.runId == runId && $0.id != pilot.id && $0.archivedAt == nil }
            .compactMap { runtime.session(for: $0) }
        return OversightDigest(
            runId: runId,
            runTitle: run.title,
            stepTitle: RunTimeline.title(ofStep: step.stepId, in: pipeline),
            stepMinutes: OversightPolicy.minutes(from: step.startedAt, to: now),
            workers: crew.map { worker(for: $0, now: now) },
            questions: crewQuestions(crew) + userQuestions(run),
            holds: state?.hold.map { [Self.describe($0)] } ?? [],
            now: now
        )
    }

    private func worker(for session: AgentSession, now: Date) -> OversightDigest.Worker {
        OversightDigest.Worker(
            name: AgentNaming.displayName(of: session.agent),
            role: session.agent.role,
            status: status(of: session),
            silentMinutes: OversightPolicy.minutes(from: session.lastOutputAt ?? session.agent.updatedAt, to: now),
            backgroundJobs: session.backgroundJobs
        )
    }

    private func status(of session: AgentSession) -> String {
        if awaitsPilot(session) { return "waiting for your answer" }
        if session.isWaitingOnBackgroundWork { return "waiting on its background work" }
        if session.isStopping { return "stopping" }
        if session.isRunning { return "working" }
        if session.isQueued { return "queued" }
        switch session.agent.status {
        case .needsInput: return "needs input"
        case .takenOver: return "taken over by the user"
        case let status: return status.rawValue
        }
    }

    private func awaitsPilot(_ session: AgentSession) -> Bool {
        driver?.awaitingOwner.contains(session.id) == true
    }

    private func crewQuestions(_ crew: [AgentSession]) -> [String] {
        crew.filter(awaitsPilot).map { "\(AgentNaming.displayName(of: $0.agent)) asked you a question and is waiting for your answer." }
    }

    private func userQuestions(_ run: Run) -> [String] {
        ((try? runtime.database.chatRequests(taskId: run.taskId)) ?? [])
            .filter { $0.status == .open && $0.kind == .question }
            .map { request in
                let asked = ([request.body] + (request.questions ?? []).map(\.question)).filter { !$0.isEmpty }.joined(separator: " ")
                return "Waiting on the user: \(request.title)" + (asked.isEmpty ? "" : ": \(asked)")
            }
    }

    static func describe(_ hold: RunHold) -> String {
        let handler = hold.isPilotFixing ? "yours to resolve" : "waiting on the user"
        return "\(hold.message) (\(hold.reason.rawValue.replacingOccurrences(of: "_", with: " ")), \(handler))"
    }
}
