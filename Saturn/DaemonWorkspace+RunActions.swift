import SaturnCore
import Foundation

extension DaemonWorkspace {
    private func heldRequestID(_ run: Run) -> Int64? {
        run.id.flatMap { connection.hold(runID: $0)?.requestId }
    }

    func resolveApproval(_ run: Run, approved: Bool, note: String?) {
        guard let id = run.id else { return }
        dispatch("Couldn’t answer the approval", key: ActionKey.approval(run, approved: approved), RunCommands.ResolveApproval(runID: id, approved: approved, note: note, requestID: heldRequestID(run)))
    }

    func resolveGates(_ run: Run, proceed: Bool) {
        guard let id = run.id else { return }
        dispatch("Couldn’t answer the gate findings", key: ActionKey.gates(run, proceed: proceed), RunCommands.ResolveGates(runID: id, proceed: proceed, requestID: heldRequestID(run)))
    }

    func resolveLoopLimit(_ run: Run, continueOnce: Bool) {
        guard let id = run.id else { return }
        dispatch("Couldn’t answer the loop limit", key: ActionKey.loopLimit(run, continueOnce: continueOnce), RunCommands.ResolveLoopLimit(runID: id, continueOnce: continueOnce, requestID: heldRequestID(run)))
    }

    func resolveFailure(_ run: Run, retry: Bool) {
        guard let id = run.id else { return }
        dispatch(retry ? "Couldn’t retry the step" : "Couldn’t end the run", key: ActionKey.failure(run, retry: retry), RunCommands.ResolveFailure(runID: id, retry: retry, requestID: heldRequestID(run)))
    }

    func retryStep(_ run: Run) {
        guard let id = run.id else { return }
        dispatch("Couldn’t retry the step", key: ActionKey.retryStep(run), RunCommands.RetryStep(runID: id))
    }

    func pauseRun(_ run: Run) {
        guard let id = run.id else { return }
        dispatch("Couldn’t pause the run", key: ActionKey.pause(run), RunCommands.Pause(runID: id))
    }

    func resumeRun(_ run: Run) {
        guard let id = run.id else { return }
        dispatch("Couldn’t resume the run", key: ActionKey.resume(run), RunCommands.Resume(runID: id))
    }

    func removeFromMergeQueue(_ entry: MergeQueueEntry) {
        dispatch("Couldn’t remove the task from the merge queue", key: ActionKey.removeFromQueue(entry), MergeQueueCommands.Remove(taskId: entry.taskId))
    }

    func cancelRun(_ run: Run) {
        guard let id = run.id else { return }
        dispatch("Couldn’t stop the run", key: ActionKey.cancel(run), RunCommands.Cancel(runID: id))
    }

    func mergeRun(_ run: Run, method: MergeMethod) async {
        guard let id = run.id else { return }
        await command("Couldn’t merge", RunCommands.Merge(runID: id, method: method))
    }

    func pushRun(_ run: Run, baseName: String) async {
        guard let id = run.id else { return }
        await command("Couldn’t push \(baseName)", RunCommands.Push(runID: id))
    }

    func stopTask(_ task: Chat) {
        guard let id = task.id else { return }
        dispatch("Couldn’t stop the task", key: ActionKey.stopTask(task), PendingChatCommands.StopTask(chatID: id))
    }

    func diffInfo(_ run: Run) async -> DiffInfo {
        guard let id = run.id else { return DiffInfo() }
        return (try? await send(RunCommands.DiffSummary(runID: id))) ?? DiffInfo()
    }
}
