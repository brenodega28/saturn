import Foundation

extension AgentRunDriver {
    func setChatStatus(_ status: ChatStatusTarget, reason: String?, from agent: Agent) throws -> String {
        guard agent.ownsChat, let taskId = agent.taskId else {
            throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can set its chat status.")
        }
        let database = runtime.database
        if status != .open, try database.runs(taskId: taskId).contains(where: \.isActive) {
            throw HandoffError.notAllowed("A run for this request is still going, so the chat can’t be marked \(status.title). Wait until the run ends, or ask the user to cancel it.")
        }
        if status == .closed, try !database.openDependents(of: taskId).isEmpty {
            throw HandoffError.notAllowed(Self.closeWithDependents)
        }
        if status == .finished || status == .resolved, try database.task(id: taskId)?.isMajorTask == true,
           try !database.openMembers(ofMajorTask: taskId).isEmpty {
            throw HandoffError.notAllowed(Self.majorTaskStillOpen)
        }
        let now = Date()
        switch status {
        case .open:
            try database.setClosed(taskId: taskId, reason: nil, at: now)
            closingTasks.remove(taskId)
        case .finished:
            try database.setFinished(taskId: taskId, at: now)
            closingTasks.remove(taskId)
        case .resolved, .closed:
            try database.setClosed(taskId: taskId, reason: status.closeReason, at: now)
            closingTasks.insert(taskId)
        }
        let note = "\(AgentNaming.displayName(of: agent)) marked this chat \(status.title)" + (reason.map { " — \($0)" } ?? "")
        try database.insert(ChatMessage(projectId: agent.projectId, taskId: taskId, kind: .note, text: note, createdAt: now))
        switch status {
        case .open:
            return "The chat is Open again."
        case .finished:
            return "The chat is marked Finished. Its agents, worktrees and branches stay so the user can review and continue."
        case .resolved, .closed:
            return "The chat is \(status.title). Its agents, worktrees and branches are deleted after your turn ends, so end your turn now."
        }
    }

    static let closeWithDependents = "This task has dependent tasks; ask the user to close it from the app."
    static let majorTaskStillOpen = "This major task still has open tasks. Saturn finishes it on its own once every one of its tasks has merged."
}
