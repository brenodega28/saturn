import Foundation

extension AgentWorkflowDriver {
    func runMergeQueueTool(_ message: HandoffMessage, from agent: Agent) async throws -> String {
        guard let chat = mainChat(of: agent) else { throw HandoffError.notAllowed("Only the Commander of a project’s main chat, or the General, runs the merge queue.") }
        guard let mergeQueue else { throw HandoffError.notAllowed("Saturn’s merge queue isn’t running here.") }
        do {
            switch message {
            case .mergeQueue:
                return listMergeQueue(mergeQueue, for: chat)
            case .takeMergeConflict(let taskID):
                try requireOwner(taskID, chat: chat, queue: mergeQueue)
                let checkout = try await mergeQueue.takeConflict(taskId: taskID)
                return try await handOver(checkout, taskID: taskID, to: agent)
            case .requeueMerge(let taskID, let summary, let checks):
                try requireOwner(taskID, chat: chat, queue: mergeQueue)
                try await mergeQueue.requeue(taskId: taskID, summary: summary, checks: checks)
                releaseMergeWorktree(of: agent)
                return "Task \(taskID) is back in the merge queue at its old place. Saturn posts a note here when it merges or conflicts again."
            case .reorderMergeQueue(let taskIDs):
                let items = try taskIDs.map { try requireManaged($0, chat: chat, queue: mergeQueue) }
                guard let projectId = items.first?.projectId, items.allSatisfy({ $0.projectId == projectId }) else {
                    throw HandoffError.notAllowed("Reorder one project’s queue at a time; these tasks belong to different projects.")
                }
                try mergeQueue.reorder(projectId: projectId, taskIds: taskIDs)
                return "New order:\n" + listMergeQueue(mergeQueue, for: chat)
            case .holdMerge(let taskID, let until):
                let item = try requireManaged(taskID, chat: chat, queue: mergeQueue)
                if let until, let blocker = try mergeQueue.item(taskId: until), blocker.projectId != item.projectId {
                    throw HandoffError.notAllowed("Task \(until) merges into another project, so task \(taskID) can’t wait for it.")
                }
                try mergeQueue.hold(taskId: taskID, until: until)
                return until.map { "Task \(taskID) waits for task \($0) and merges right after it." } ?? "Released task \(taskID); it merges in its turn."
            default:
                throw HandoffError.notAllowed("Not a merge queue tool.")
            }
        } catch let error as MergeQueueError {
            throw HandoffError.notAllowed(error.localizedDescription)
        }
    }

    private func listMergeQueue(_ queue: MergeQueue, for chat: Chat) -> String {
        let entries = MergeQueueEntry.shown(in: chat, isGlobal: isGlobal(chat), entries: queue.entries)
        guard !entries.isEmpty else { return "The merge queue is empty." }
        let names = Dictionary(uniqueKeysWithValues: ((try? runtime.database.liveProjects()) ?? []).compactMap { project in project.id.map { ($0, project.name) } })
        return entries.map { entry in
            var line = "#\(entry.position) task \(entry.taskId) “\(entry.title)”: \(entry.state.chip)"
            if isGlobal(chat) { line += " (project \(names[entry.projectId] ?? String(entry.projectId)))" }
            if !entry.currentConflict.isEmpty { line += "; conflicts in \(entry.currentConflict.joined(separator: ", "))" }
            if let blocker = entry.holdUntilTaskId { line += "; waits for task \(blocker)" + (entry.holdUntilTitle.map { " “\($0)”" } ?? "") }
            if let error = entry.error { line += "; \(error)" }
            return line
        }.joined(separator: "\n")
    }

    @discardableResult
    private func requireManaged(_ taskID: Int64, chat: Chat, queue: MergeQueue) throws -> MergeQueueItem {
        guard let item = try queue.item(taskId: taskID), item.state != .merged else {
            throw HandoffError.notAllowed("Task \(taskID) isn’t waiting in a merge queue. Use \(HandoffTool.mergeQueue.rawValue) to see the queue.")
        }
        let owner = queue.ownerChat(of: item)?.id
        guard owner == chat.id || (!isGlobal(chat) && item.projectId == chat.projectId) else {
            throw HandoffError.notAllowed("Task \(taskID) belongs to another Commander chat’s merge queue.")
        }
        return item
    }

    private func requireOwner(_ taskID: Int64, chat: Chat, queue: MergeQueue) throws {
        let item = try requireManaged(taskID, chat: chat, queue: queue)
        guard queue.ownerChat(of: item)?.id == chat.id else {
            throw HandoffError.notAllowed("Task \(taskID) reports to another Commander chat, which resolves its merge.")
        }
    }

    private func handOver(_ checkout: MergeConflictCheckout, taskID: Int64, to agent: Agent) async throws -> String {
        let files = checkout.files.isEmpty
            ? "The latest \(checkout.base) merged in cleanly, so check that both changes still work together."
            : "Conflicts in: \(checkout.files.joined(separator: ", "))."
        let steps = "Resolve them, run the touched suites (with timeouts) and builds, commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(taskID), a summary and the commands you ran."
        let place = "Worktree \(checkout.path.path) on branch \(checkout.branch), with \(checkout.base) merged in. \(files)"
        guard let session = runtime.session(for: agent), let project = try runtime.database.project(id: agent.projectId), !project.isGlobal,
              session.agent.worktreeURL.map(realPath(of:)) != realPath(of: checkout.path) else {
            return "\(place) \(steps)"
        }
        let worktree = try await WorktreeManager(project: project, git: try requireGit(for: project)).list()
            .first { realPath(of: $0.path) == realPath(of: checkout.path) }
        guard let worktree else { return "\(place) \(steps)" }
        session.adoptWorktree(worktree, baseBranch: checkout.base, port: nil)
        session.send("Your merge worktree is ready. \(place) \(steps)")
        return "\(place) End your turn now; your next turn runs in that worktree with write access."
    }

    private func releaseMergeWorktree(of agent: Agent) {
        guard let session = runtime.session(for: agent), let project = try? runtime.database.project(id: agent.projectId), !project.isGlobal,
              session.agent.worktreePath?.contains("/\(WorktreeManager.directoryName)/delivery-run-") == true else { return }
        session.releaseWorktree()
    }
}
