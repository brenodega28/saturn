import Foundation

extension HandoffTool {
    public func decode(_ arguments: JSONValue) throws -> HandoffMessage {
        let data = Data(arguments.compactJSON.utf8)
        let decoder = JSONDecoder()
        switch self {
        case .submitPlan: return .plan(try decoder.decode(Plan.self, from: data))
        case .submitVerdict: return .verdict(try decoder.decode(Verdict.self, from: data))
        case .createPin: return .pin(try decoder.decode(PinDraft.self, from: data))
        case .attachEvidence: return .evidence(try decoder.decode(EvidenceDraft.self, from: data))
        case .askHuman:
            guard let question = arguments["question"]?.string, !question.isEmpty else { throw HandoffError.missing("question") }
            let questions = try arguments["questions"].map { try decoder.decode([HumanQuestion].self, from: Data($0.compactJSON.utf8)) } ?? []
            return .question(question, questions.filter { !$0.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        case .submitResult:
            guard let summary = arguments["summary"]?.string else { throw HandoffError.missing("summary") }
            return .result(summary)
        case .proposeRun:
            let proposal = try decoder.decode(RunProposal.self, from: data)
            for (field, value) in [("title", proposal.title), ("brief", proposal.brief)]
            where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw HandoffError.missing(field)
            }
            return .proposal(proposal)
        case .messageAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            guard let message = arguments["message"]?.string, !message.isEmpty else { throw HandoffError.missing("message") }
            return .agentMessage(agent: agent, message: message)
        case .listAgents:
            return .listAgents
        case .spawnAgent:
            guard arguments["agent"]?.string?.isEmpty == false || arguments["profile"]?.string?.isEmpty == false else { throw HandoffError.missing("agent") }
            let request = try decoder.decode(AgentSpawnRequest.self, from: data)
            if request.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HandoffError.missing("task") }
            return .spawnAgent(request)
        case .stopAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            return .stopAgent(agent)
        case .deleteAgent:
            guard let agent = arguments["agent"]?.string, !agent.isEmpty else { throw HandoffError.missing("agent") }
            return .deleteAgent(agent, deleteBranch: arguments["delete_branch"]?.bool ?? false)
        case .openWorktree:
            return .openWorktree
        case .readChat:
            func integer(_ key: String) -> Int? { arguments[key]?.int ?? arguments[key]?.string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
            guard let requestID = integer("request_id") else { throw HandoffError.missing("request_id") }
            let sectionName = arguments["section"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let section = sectionName.map(ChatReadRequest.Section.init(rawValue:)) ?? .overview else {
                let names = ChatReadRequest.Section.allCases.map(\.rawValue).joined(separator: ", ")
                throw HandoffError.notAllowed("Unknown section “\(sectionName ?? "")”. Use one of: \(names).")
            }
            let runID = integer("run_id")
            let agent = arguments["agent"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? integer("agent").map(String.init)
            if section == .run, runID == nil { throw HandoffError.missing("run_id") }
            if section == .transcript, agent == nil { throw HandoffError.missing("agent") }
            let daemonText = arguments["daemon"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            let daemon = daemonText.flatMap(DaemonID.init(uuidString:))
            if let daemonText, daemon == nil {
                throw HandoffError.notAllowed("“\(daemonText)” isn’t a daemon id. Pass the UUID from ?daemon= in the chat link, or leave daemon out.")
            }
            return .readChat(ChatReadRequest(
                requestID: Int64(requestID), messageID: integer("message_id").map(Int64.init), section: section,
                runID: runID.map(Int64.init), agent: agent, offset: integer("offset"), limit: integer("limit"), daemon: daemon
            ))
        case .draftSpec:
            let request = try decoder.decode(SpecDraftRequest.self, from: data)
            guard !request.title.isEmpty else { throw HandoffError.missing("title") }
            return .draftSpec(request)
        case .proposeSetup:
            do {
                return .setupProposal(try decoder.decode(SetupProposal.self, from: data))
            } catch let error as DecodingError {
                throw HandoffError.notAllowed("The setup isn’t valid: \(ProjectConfigLoader.describe(error)). Fix it and call \(rawValue) again.")
            }
        case .postRepoRating:
            do {
                return .repoRating(try decoder.decode(RepoRatingDraft.self, from: data))
            } catch let error as DecodingError {
                throw HandoffError.notAllowed("The rating isn’t valid: \(ProjectConfigLoader.describe(error)). Fix it and call \(rawValue) again.")
            }
        case .replySpec:
            guard let text = arguments["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw HandoffError.missing("text") }
            return .replySpec(text, draftId: SpecKey.normalized(arguments["draft_id"]?.string))
        case .createTask:
            let dependsOn = try (arguments["depends_on"]?.array ?? []).map { try Self.taskID($0, field: "depends_on") }
            return .createTask(
                draftId: SpecKey.normalized(arguments["draft_id"]?.string), inline: try Self.inlineSpec(arguments, decoder: decoder),
                dependsOn: Array(Set(dependsOn)).sorted()
            )
        case .listTasks:
            return .listTasks
        case .listProjects:
            return .listProjects
        case .mergeQueue:
            return .mergeQueue
        case .takeMergeConflict:
            return .takeMergeConflict(taskID: try Self.taskID(arguments["task_id"], field: "task_id"))
        case .requeueMerge:
            guard let summary = arguments["summary"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { throw HandoffError.missing("summary") }
            let checks = (arguments["checks"]?.array ?? []).compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            return .requeueMerge(taskID: try Self.taskID(arguments["task_id"], field: "task_id"), summary: summary, checks: checks)
        case .reorderMergeQueue:
            guard let ids = arguments["task_ids"]?.array, !ids.isEmpty else { throw HandoffError.missing("task_ids") }
            return .reorderMergeQueue(taskIDs: try ids.map { try Self.taskID($0, field: "task_ids") })
        case .holdMerge:
            let until = arguments["until_task_id"].flatMap { $0 == .null ? nil : $0 }
            return .holdMerge(taskID: try Self.taskID(arguments["task_id"], field: "task_id"), untilTaskID: try until.map { try Self.taskID($0, field: "until_task_id") })
        case .removeFromMergeQueue:
            return .removeFromMergeQueue(taskID: try Self.taskID(arguments["task_id"], field: "task_id"))
        case .reportToCommander:
            guard let summary = arguments["summary"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty else { throw HandoffError.missing("summary") }
            let needsUser = arguments["needs_user"]?.bool ?? false
            let question = arguments["question"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            if needsUser, question == nil { throw HandoffError.missing("question") }
            return .reportToCommander(MergeReport(summary: summary, needsUser: needsUser, question: question))
        case .messageMergeAgent:
            guard let text = arguments["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { throw HandoffError.missing("text") }
            return .messageMergeAgent(text)
        case .messageTask:
            guard let taskID = arguments["task_id"]?.int ?? arguments["task_id"]?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else {
                throw HandoffError.missing("task_id")
            }
            guard let message = arguments["message"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else { throw HandoffError.missing("message") }
            let daemonText = arguments["daemon"]?.string?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            let daemon = daemonText.flatMap(DaemonID.init(uuidString:))
            if let daemonText, daemon == nil {
                throw HandoffError.notAllowed("“\(daemonText)” isn’t a daemon id. Pass the daemon id list_tasks shows, or leave daemon out.")
            }
            return .messageTask(taskID: Int64(taskID), message: message, daemon: daemon)
        case .setChatStatus:
            let name = arguments["status"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let name, !name.isEmpty else { throw HandoffError.missing("status") }
            guard let status = ChatStatusTarget(rawValue: name) else {
                let names = ChatStatusTarget.allCases.map(\.rawValue).joined(separator: ", ")
                throw HandoffError.notAllowed("Unknown status “\(name)”. Use one of: \(names).")
            }
            let reason = arguments["reason"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return .setChatStatus(status, reason: reason)
        case .listApps, .startApp, .stopApp, .appLogs:
            return .appTool(try AppToolAction.decode(self, arguments))
        case .listEnvVars, .requestEnvVar:
            return .envTool(try EnvToolAction.decode(self, arguments))
        case .resolveRunHold:
            guard let runID = arguments["run_id"]?.int ?? arguments["run_id"]?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else {
                throw HandoffError.missing("run_id")
            }
            let name = arguments["action"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let name, !name.isEmpty else { throw HandoffError.missing("action") }
            guard let action = HoldAction(rawValue: name) else {
                throw HandoffError.notAllowed("Unknown action “\(name)”. Use one of: \(HoldAction.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            let note = arguments["note"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return .resolveRunHold(runID: Int64(runID), action: action, note: note)
        case .openProject, .cloneProject, .createProject, .renameProject, .updateProjectSettings, .closeProject, .forgetProject:
            return try decodeProjectAction(arguments)
        }
    }

    static func taskID(_ value: JSONValue?, field: String) throws -> Int64 {
        guard let id = value?.int ?? value?.string.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { throw HandoffError.missing(field) }
        return Int64(id)
    }

    static let inlineSpecKeys = ["title", "brief", "summary", "acceptance_criteria", "interfaces", "out_of_scope", "verification", "workers"]

    static func inlineSpec(_ arguments: JSONValue, decoder: JSONDecoder) throws -> SpecDraftRequest? {
        guard case .object(var fields) = arguments, inlineSpecKeys.contains(where: { fields[$0] != nil }) else { return nil }
        if fields["title"]?.string == nil { fields["title"] = .string("") }
        fields["draft_id"] = nil
        return try decoder.decode(SpecDraftRequest.self, from: Data(JSONValue.object(fields).compactJSON.utf8))
    }
}
