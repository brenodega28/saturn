import Foundation

extension AgentRunDriver {
    func runMergeQueueTool(_ message: HandoffMessage, from agent: Agent) async throws -> String {
        if agent.kind == .merger { return try await runMergerTool(message, from: agent) }
        switch message {
        case .takeMergeConflict, .requeueMerge, .reportToCommander:
            throw HandoffError.notAllowed(Self.mergeAgentOnly)
        default:
            break
        }
        guard let chat = mainChat(of: agent) else { throw HandoffError.notAllowed("Only the Commander of a project’s main chat, or the General, runs the merge queue.") }
        guard let mergeQueue else { throw HandoffError.notAllowed("Saturn’s merge queue isn’t running here.") }
        do {
            switch message {
            case .mergeQueue:
                return listMergeQueue(mergeQueue, for: chat)
            case .messageMergeAgent(let text):
                return try messageMergeAgent(text, chat: chat, queue: mergeQueue)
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
            case .removeFromMergeQueue(let taskID):
                try requireManaged(taskID, chat: chat, queue: mergeQueue)
                try await mergeQueue.remove(taskId: taskID)
                return Self.removedReply(taskID)
            default:
                throw HandoffError.notAllowed("Not a merge queue tool.")
            }
        } catch let error as MergeQueueError {
            throw HandoffError.notAllowed(error.localizedDescription)
        }
    }

    static func removedReply(_ taskID: Int64) -> String {
        "Removed task \(taskID) from the merge queue. Its run is cancelled and its delivery branch is kept; the next task merges."
    }

    static let mergeAgentOnly = "The project’s merge agent resolves merge conflicts and requeues them; Commanders don’t. It reports back here when it’s done or blocked. If it needs an answer or another try, tell it with `\(HandoffTool.messageMergeAgent.qualifiedName)`."

    private func runMergerTool(_ message: HandoffMessage, from agent: Agent) async throws -> String {
        guard let mergeQueue else { throw HandoffError.notAllowed("Saturn’s merge queue isn’t running here.") }
        guard let chat = mergeQueue.commanderChat(projectId: agent.projectId) else { throw HandoffError.notAllowed("This project has no Commander chat.") }
        do {
            switch message {
            case .mergeQueue:
                return listMergeQueue(mergeQueue, for: chat)
            case .takeMergeConflict(let taskID):
                try requireProject(taskID, agent: agent, queue: mergeQueue)
                mergeQueue.mergeAgents.working(on: taskID, projectId: agent.projectId)
                let checkout = try await mergeQueue.takeConflict(taskId: taskID)
                return try await handOver(checkout, taskID: taskID, to: agent)
            case .requeueMerge(let taskID, let summary, let checks):
                try requireProject(taskID, agent: agent, queue: mergeQueue)
                mergeQueue.mergeAgents.working(on: taskID, projectId: agent.projectId)
                try await mergeQueue.requeue(taskId: taskID, summary: summary, checks: checks)
                releaseMergeWorktree(of: agent)
                return "Task \(taskID) is back in the merge queue at its old place. Now call `\(HandoffTool.reportToCommander.qualifiedName)` with what you resolved and the checks you ran."
            case .removeFromMergeQueue(let taskID):
                try requireProject(taskID, agent: agent, queue: mergeQueue)
                try await mergeQueue.remove(taskId: taskID, stopMergeAgent: false)
                releaseMergeWorktree(of: agent)
                return Self.removedReply(taskID) + " Now call `\(HandoffTool.reportToCommander.qualifiedName)` with one line saying you removed it, then end your turn."
            case .reportToCommander(let report):
                guard let taskID = reportedTask(of: agent, queue: mergeQueue) else {
                    throw HandoffError.notAllowed("There’s no merge conflict in this project to report on.")
                }
                let state = mergeQueue.report(report, taskId: taskID, projectId: agent.projectId)
                return state == .needsUser
                    ? "Reported to the Commander, who will settle it or ask the user. End your turn now; the answer arrives as your next message."
                    : "Reported to the Commander. End your turn now."
            default:
                throw HandoffError.notAllowed("The merge agent only resolves the merge queue’s conflicts.")
            }
        } catch let error as MergeQueueError {
            throw HandoffError.notAllowed(error.localizedDescription)
        }
    }

    private func requireProject(_ taskID: Int64, agent: Agent, queue: MergeQueue) throws {
        guard let item = try queue.item(taskId: taskID), item.state != .merged else {
            throw HandoffError.notAllowed("Task \(taskID) isn’t waiting in a merge queue. Use \(HandoffTool.mergeQueue.rawValue) to see the queue.")
        }
        guard item.projectId == agent.projectId else { throw HandoffError.notAllowed("Task \(taskID) merges into another project.") }
    }

    private func reportedTask(of agent: Agent, queue: MergeQueue) -> Int64? {
        if let task = queue.mergeAgents.current[agent.projectId] ?? queue.mergeAgents.lastTask[agent.projectId] { return task }
        let items = (try? queue.items(projectId: agent.projectId)) ?? []
        return items.filter { [.conflict, .resolving, .failed].contains($0.state) }.max { $0.updatedAt < $1.updatedAt }?.taskId
    }

    private func messageMergeAgent(_ text: String, chat: Chat, queue: MergeQueue) throws -> String {
        guard !isGlobal(chat) else { throw HandoffError.notAllowed("Message a project’s merge agent from that project’s Commander chat.") }
        let message = "Message from the Commander:\n\n\(text)"
        if queue.mergeAgents.isWorking(projectId: chat.projectId) {
            guard try queue.mergeAgents.send(message, projectId: chat.projectId) else {
                throw HandoffError.notAllowed("The merge agent is still starting; try again in a moment.")
            }
            noteMergeRecovery(queue.mergeAgents.current[chat.projectId], in: chat)
            return "Sent to the merge agent. It reports back here when it’s done."
        }
        guard let item = try queue.stuckItem(projectId: chat.projectId), queue.rewakeMergeAgent(item, extra: message) else {
            throw HandoffError.notAllowed("Nothing in this project’s merge queue is in conflict or failed, so there’s no merge agent to message.")
        }
        noteMergeRecovery(item.taskId, in: chat)
        let handed = item.state == .failed ? "the failed merge" : "the conflict"
        return "No merge agent was working on task \(item.taskId), so Saturn handed it \(handed) again with your message. It reports back here when it’s done."
    }

    private func noteMergeRecovery(_ taskID: Int64?, in chat: Chat) {
        guard let taskID else { return }
        try? runtime.database.noteRecovery(ofTask: taskID, isMerge: true, in: chat)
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

    private func handOver(_ checkout: MergeConflictCheckout, taskID: Int64, to agent: Agent) async throws -> String {
        let files = checkout.files.isEmpty
            ? "The latest \(checkout.base) merged in cleanly, so check that both changes still work together."
            : "Conflicts in: \(checkout.files.joined(separator: ", "))."
        let steps = "Resolve them, run only the tests the conflicting files affect (with timeouts) and the builds, commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(taskID), a summary and the commands you ran, and finally `\(HandoffTool.reportToCommander.qualifiedName)`."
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
