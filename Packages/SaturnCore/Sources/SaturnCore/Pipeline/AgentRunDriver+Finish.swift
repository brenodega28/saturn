import Foundation
import GRDB

extension AgentRunDriver {
    func activeRunIDs(projectID: Int64, except runId: Int64) throws -> Set<Int64> {
        Set(try runtime.database.runs(status: [.pending, .running, .waitingOnYou, .paused, .interrupted]).filter { $0.projectId == projectID && $0.id != runId }.compactMap(\.id))
    }

    func branchHeads(of sessions: [AgentSession], in project: Project, git: GitClient) async -> [String: String] {
        var heads: [String: String] = [:]
        for branch in sessions.compactMap(\.agent.branch) {
            guard let head = try? await git.run(["rev-parse", branch], in: project.url) else { continue }
            heads[branch] = head.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return heads
    }

    public func diffInfo(_ run: Run) async -> DiffInfo {
        guard let git = try? requireGit(forRun: run), let runId = run.id,
              let builders = try? runtime.runSessions(runId: runId, projectId: run.projectId).filter({ !$0.agent.readOnly })
        else { return DiffInfo() }
        var paths: Set<String> = []
        var added = 0
        var deleted = 0
        for session in builders {
            guard let worktree = session.agent.worktreeURL, let base = session.agent.baseBranch else { continue }
            guard let output = try? await git.run(["diff", "--numstat", base], in: worktree) else { continue }
            for row in output.split(separator: "\n") {
                let columns = row.split(separator: "\t", maxSplits: 2).map(String.init)
                guard columns.count == 3 else { continue }
                added += Int(columns[0]) ?? 0
                deleted += Int(columns[1]) ?? 0
                paths.insert(columns[2])
            }
        }
        return DiffInfo(paths: paths.sorted(), added: added, deleted: deleted)
    }

    public func finish(_ run: Run) async throws -> FinishResult {
        endRelay(for: run)
        let runId = try requireRunID(run)
        report(FinishProgress(runId: runId, phase: .preparingDelivery))
        do {
            let result = try await deliver(run, runId: runId)
            if !result.queuedToMerge { settleFinish(runId: runId) }
            return result
        } catch {
            report(FinishProgress(runId: runId, phase: .failed, error: error.localizedDescription))
            throw error
        }
    }

    func deliver(_ run: Run, runId: Int64) async throws -> FinishResult {
        let git = try requireGit(forRun: run)
        guard let project = try runtime.database.project(id: run.projectId) else { throw RunDriverError.notReady("The project is gone.") }
        let branches = try builderBranches(runId: runId, projectId: run.projectId)
        let base = try await baseBranch(runId: runId, project: project, git: git)
        var result = FinishResult(summary: "No branches to deliver.")

        if !branches.isEmpty {
            let integration: (path: URL, branch: String?)
            switch try await prepareIntegrationWorktree(for: run, project: project, git: git, purpose: "delivery") {
            case .ready(let path, let branch): integration = (path, branch)
            case .conflict(let branch, let files): throw RunDriverError.mergeConflict(branch: branch, files: files)
            }
            guard let deliveryBranch = integration.branch else { throw RunDriverError.notReady("The integration worktree has no branch.") }
            try await completeSpec(for: run, in: integration.path, git: git)

            report(FinishProgress(runId: runId, phase: .queueing))
            if let mergeQueue {
                let item = try mergeQueue.enqueue(run: run, deliveryBranch: deliveryBranch, baseBranch: base)
                report(FinishProgress(runId: runId, phase: .queued, position: queuePlace(of: item, in: mergeQueue)))
                result = FinishResult(summary: "Queued \(deliveryBranch) to merge into \(base).", deliveryBranch: deliveryBranch, baseBranch: base, queuedToMerge: true)
            } else {
                try await mergeIntoBase(deliveryBranch, base: base, project: project, git: git)
                result = FinishResult(summary: "Merged \(deliveryBranch) into \(base).", baseBranch: base, mergedIntoBase: true)
            }
        }

        let cleanUpNow = !result.queuedToMerge
        if memoryUpdater == nil {
            if cleanUpNow { await cleanUp(runId: runId, project: project, git: git) }
        } else {
            updateMemoriesInBackground(after: run, cleanUp: cleanUpNow, project: project, git: git)
        }
        return result
    }

    func queuePlace(of item: MergeQueueItem, in queue: MergeQueue) -> Int? {
        try? queue.pending(projectId: item.projectId).firstIndex { $0.id == item.id }.map { $0 + 1 }
    }

    func updateMemoriesInBackground(after run: Run, cleanUp: Bool, project: Project, git: GitClient) {
        guard let runId = run.id else { return }
        let updater = memoryUpdater
        enqueueBackgroundWork(runId: runId) { [weak self] in
            await updater?.updateMemories(after: run)
            if cleanUp { await self?.cleanUp(runId: runId, project: project, git: git) }
        }
    }

    func enqueueBackgroundWork(runId: Int64, _ work: @escaping @MainActor () async -> Void) {
        let previous = memoryUpdates[runId]
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        memoryUpdates[runId] = task
        Task { [weak self] in
            await task.value
            if self?.memoryUpdates[runId] == task { self?.memoryUpdates[runId] = nil }
        }
    }

    func report(_ progress: FinishProgress) {
        guard finishProgress[progress.runId] != progress else { return }
        finishProgress[progress.runId] = progress
        onFinishProgress?()
    }

    public func settleFinish(runId: Int64) {
        guard finishProgress.removeValue(forKey: runId) != nil else { return }
        onFinishProgress?()
    }

    public func publishedFinishProgress(activeRunIDs: Set<Int64>) -> [FinishProgress]? {
        finishProgress = finishProgress.filter { activeRunIDs.contains($0.key) }
        return finishProgress.isEmpty ? nil : finishProgress.values.sorted { $0.runId < $1.runId }
    }

    func cleanUpQueuedRun(_ run: Run, project: Project, git: GitClient) async {
        guard let runId = run.id else { return }
        settleFinish(runId: runId)
        guard memoryUpdates[runId] != nil else {
            await cleanUp(runId: runId, project: project, git: git)
            return
        }
        enqueueBackgroundWork(runId: runId) { [weak self] in
            await self?.cleanUp(runId: runId, project: project, git: git)
        }
    }

    public func cancel(_ run: Run) async {
        endRelay(for: run)
        guard let runId = run.id, let sessions = try? runtime.runSessions(runId: runId, projectId: run.projectId) else { return }
        for session in sessions where session.isRunning || session.isQueued {
            session.stop()
        }
    }
}
