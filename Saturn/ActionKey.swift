import SaturnCore

enum ActionKey {
    static func approval(_ run: Run, approved: Bool) -> String { "\(approvalGroup(run))\(approved ? "approve" : "changes")" }
    static func approvalGroup(_ run: Run) -> String { "approval:\(id(run.id)):" }
    static func failure(_ run: Run, retry: Bool) -> String { "\(failureGroup(run))\(retry ? "retry" : "end")" }
    static func failureGroup(_ run: Run) -> String { "failure:\(id(run.id)):" }
    static func loopLimit(_ run: Run, continueOnce: Bool) -> String { "loop:\(id(run.id)):\(continueOnce ? "continue" : "stop")" }
    static func planLimit(_ run: Run, resume: Bool) -> String { "planLimit:\(id(run.id)):\(resume ? "resume" : "fail")" }
    static func gates(_ run: Run, proceed: Bool) -> String { "gates:\(id(run.id)):\(proceed ? "proceed" : "stop")" }
    static func retryStep(_ run: Run) -> String { "retry:\(id(run.id))" }
    static func pause(_ run: Run) -> String { "pause:\(id(run.id))" }
    static func resume(_ run: Run) -> String { "resume:\(id(run.id))" }
    static func cancel(_ run: Run) -> String { "cancel:\(id(run.id))" }
    static func pauseAll(_ project: Project) -> String { "pauseAll:\(id(project.id))" }
    static func proposalGroup(_ message: ChatMessage) -> String { "proposal:\(id(message.id)):" }
    static func startProposal(_ message: ChatMessage) -> String { "\(proposalGroup(message))start" }
    static func rejectProposal(_ message: ChatMessage) -> String { "\(proposalGroup(message))reject" }
    static func dismissProposal(_ message: ChatMessage) -> String { "\(proposalGroup(message))dismiss" }
    static func applySetup(_ message: ChatMessage) -> String { "\(proposalGroup(message))apply" }
    static func answerGroup(_ item: ChatRequest) -> String { "answer:\(id(item.id)):" }
    static func answer(_ item: ChatRequest, text: String) -> String { "\(answerGroup(item))\(text)" }
    static func permissionGroup(_ card: ChatMessage) -> String { "permission:\(card.permissionRequestId.map(String.init) ?? "none"):" }
    static func permission(_ card: ChatMessage, _ decision: PermissionDecision) -> String { "\(permissionGroup(card))\(decision.rawValue)" }
    static func permissionGroup(_ item: ChatRequest) -> String { "request:\(id(item.id)):" }
    static func permission(_ item: ChatRequest, allow: Bool) -> String { "\(permissionGroup(item))\(allow ? "allow" : "deny")" }
    static func dismissRequest(_ item: ChatRequest) -> String { "\(permissionGroup(item))dismiss" }
    static func rerate(_ chat: Chat) -> String { "rerate:\(id(chat.id))" }
    static func finish(_ chat: Chat) -> String { "finish:\(id(chat.id))" }
    static func reopen(_ chat: Chat) -> String { "reopen:\(id(chat.id))" }
    static func approveSpec(_ chat: Chat) -> String { "approveSpec:\(id(chat.id))" }
    static func denySpec(_ chat: Chat) -> String { "denySpec:\(id(chat.id))" }
    static func updateSpecWorker(_ chat: Chat, taskKey: String?, index: Int) -> String { "updateSpecWorker:\(id(chat.id)):\(taskKey ?? "-"):\(index)" }
    static func stopTask(_ chat: Chat) -> String { "stopTask:\(id(chat.id))" }
    static func newChat(_ project: Project) -> String { "newChat:\(id(project.id))" }
    static func retrySetup(agentID: Int64) -> String { "retrySetup:\(agentID)" }
    static func reconnect(projectID: Int64) -> String { "reconnect:\(projectID)" }
    static func close(_ project: Project) -> String { "close:\(id(project.id))" }
    static func removeFromQueue(_ entry: MergeQueueEntry) -> String { "removeFromQueue:\(entry.taskId)" }

    private static func id(_ value: Int64?) -> String { value.map(String.init) ?? "none" }
}
