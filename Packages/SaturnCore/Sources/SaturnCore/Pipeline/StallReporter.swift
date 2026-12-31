import Foundation

public struct StalledWorker: Sendable, Hashable {
    public var agent: Agent
    public var lastOutputAt: Date
    public var workerOutputAt: Date?
    public var stallMinutes: Int

    public init(agent: Agent, lastOutputAt: Date, workerOutputAt: Date?, stallMinutes: Int) {
        self.agent = agent
        self.lastOutputAt = lastOutputAt
        self.workerOutputAt = workerOutputAt
        self.stallMinutes = stallMinutes
    }

    func silentMinutes(at now: Date) -> Int { Int(now.timeIntervalSince(lastOutputAt) / 60) }

    func isSilent(since date: Date, now: Date) -> Bool {
        now.timeIntervalSince(date) >= Double(stallMinutes) * 60
    }
}

@MainActor
public final class StallReporter {
    public typealias Deliver = @MainActor (String) -> Void
    public typealias FindPilot = @MainActor (StalledWorker) -> Deliver?

    public nonisolated static let nudgeLimit = 2

    private struct Silence {
        var workerOutputAt: Date?
        var nudges = 0
        var lastNudgeAt: Date?
        var cardRaised = false

        func isBroken(by output: Date?) -> Bool {
            guard let output else { return false }
            return workerOutputAt.map { output > $0 } ?? true
        }
    }

    private let database: AppDatabase
    private var silences: [Int64: Silence] = [:]

    public init(database: AppDatabase) {
        self.database = database
    }

    @discardableResult
    public func report(_ workers: [StalledWorker], now: Date = .now, pilot findPilot: FindPilot = { _ in nil }) throws -> [ChatRequest] {
        var posted: [ChatRequest] = []
        for worker in workers {
            guard let agentID = worker.agent.id, worker.isSilent(since: worker.lastOutputAt, now: now) else { continue }
            var silence = silence(of: worker, agentID: agentID)
            guard !silence.cardRaised else { continue }
            if let nudgePilot = findPilot(worker) {
                if let lastNudgeAt = silence.lastNudgeAt, !worker.isSilent(since: lastNudgeAt, now: now) { continue }
                if silence.nudges < Self.nudgeLimit {
                    silence.nudges += 1
                    silence.lastNudgeAt = now
                    silences[agentID] = silence
                    nudgePilot(Self.nudge(for: worker, number: silence.nudges, now: now))
                    continue
                }
            }
            silence.cardRaised = true
            silences[agentID] = silence
            posted.append(try raiseCard(for: worker, agentID: agentID, now: now))
        }
        return posted
    }

    private func silence(of worker: StalledWorker, agentID: Int64) -> Silence {
        guard let known = silences[agentID], !known.isBroken(by: worker.workerOutputAt) else {
            return Silence(workerOutputAt: worker.workerOutputAt)
        }
        return known
    }

    private func raiseCard(for worker: StalledWorker, agentID: Int64, now: Date) throws -> ChatRequest {
        try database.raiseOrUpdateFailure(ChatRequest(
            projectId: worker.agent.projectId, runId: worker.agent.runId, agentId: agentID, kind: .failure,
            title: "\(AgentNaming.displayName(of: worker.agent)) is stuck",
            body: "No output for \(worker.silentMinutes(at: now)) min. It may be waiting on a prompt or a hung command.",
            createdAt: now
        ), now: now)
    }

    static func nudge(for worker: StalledWorker, number: Int, now: Date) -> String {
        let name = AgentNaming.displayName(of: worker.agent)
        return """
            Saturn (not the user): \(name) has given no output for \(worker.silentMinutes(at: now)) min. It may be waiting on a prompt or a hung command.
            Find out why and get it going again: check what it was doing, message it with `\(HandoffTool.messageAgent.qualifiedName)`, or have another agent take over its work. If an earlier fix didn’t work, try a different one.
            This is message \(number) of \(nudgeLimit); if \(name) stays silent after that, Saturn tells the user. Don’t ask the user yourself unless you need something only they have.
            """
    }
}
