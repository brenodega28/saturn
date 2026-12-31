import Foundation

extension AgentSession {
    var isWatchedForStalls: Bool {
        guard agent.kind == .pilot else { return !agent.ownsChat }
        return agent.status != .needsInput
    }

    func hasStalled(now: Date) -> Bool {
        guard isRunning, let lastOutputAt else { return false }
        return now.timeIntervalSince(lastOutputAt) >= Double(WorkerState.defaultStallMinutes) * 60
    }
}

extension AgentRuntime {
    func pilotToNudge(about worker: StalledWorker, now: Date) -> AgentSession? {
        guard [.builder, .checker].contains(worker.agent.kind), let runId = worker.agent.runId,
              let run = try? database.run(id: runId),
              let owner = try? database.chatOwner(taskId: run.taskId), owner.kind == .pilot, owner.archivedAt == nil,
              let pilot = session(for: owner), !pilot.isStopping,
              ![.stopped, .failed, .paused, .interrupted, .takenOver].contains(pilot.agent.status),
              !pilot.hasStalled(now: now) else { return nil }
        return pilot
    }
}
