import Foundation
import GRDB

@MainActor
public protocol TaskHost: AnyObject {
    func createTasks(fromDraft draftId: String?, dependsOn: [Int64], inChat chatId: Int64) async throws -> [Chat]
    func createVibeTask(draftId: String, target: Project?, dependsOn: [Int64], inChat chatId: Int64) async throws -> Chat
    func deliverToTask(_ task: Chat, message: String) async throws
    func approveTaskSpec(taskId: Int64) async throws
    func startProposal(_ proposal: ChatMessage) async throws
}

extension AgentRunDriver {
    func mainChat(of agent: Agent) -> Chat? {
        guard agent.ownsChat, let chatId = agent.taskId, let chat = try? runtime.database.task(id: chatId), chat.isMainChat else { return nil }
        return chat
    }

    func vibeTaskChat(of agent: Agent) -> Chat? {
        guard agent.ownsChat, let chatId = agent.taskId, let chat = try? runtime.database.task(id: chatId),
              chat.isTask, !chat.isMainChat, chat.effectivePlanMode == .vibe else { return nil }
        return chat
    }

    func commanderTools(_ agent: Agent, chat: Chat) -> Set<HandoffTool> {
        if isGlobal(chat) { return General.tools }
        var tools: Set<HandoffTool> = [.askHuman, .readChat, .listAgents, .draftSpec, .replySpec, .createTask, .listTasks, .messageTask, .postRepoRating]
        tools.formUnion(HandoffTool.mergeQueueTools)
        tools.formUnion(HandoffTool.commanderProjectTools)
        tools.formUnion(HandoffTool.commanderAppTools)
        if agent.readOnly, agent.worktreePath == nil { tools.insert(.openWorktree) }
        if chat.isOnboarding, !isGlobal(chat) { tools.insert(.proposeSetup) }
        return tools
    }

    private func requireMainChat(_ agent: Agent) throws -> Chat {
        guard let chat = mainChat(of: agent) else { throw HandoffError.notAllowed("Only the Commander of a project’s Commander chat manages tasks.") }
        return chat
    }

    func createTask(fromDraft draftId: String?, inline: SpecDraftRequest? = nil, dependsOn: [Int64] = [], from agent: Agent) async throws -> String {
        let chat = try requireMainChat(agent)
        guard let chatId = chat.id, let taskHost else { throw HandoffError.notAllowed("Saturn can’t create tasks here.") }
        let mode = chat.effectivePlanMode
        let vibe = mode == .vibe || (mode == .auto && inline != nil)
        if !vibe, inline != nil { throw HandoffError.notAllowed(Self.inlineInSpecMode) }
        try checkDependencies(dependsOn, in: chat)
        let tasks: [Chat]
        do {
            if vibe {
                let (draftId, target) = try writeVibeSpec(inline, mode: mode, from: agent)
                tasks = [try await taskHost.createVibeTask(draftId: draftId, target: target, dependsOn: dependsOn, inChat: chatId)]
            } else {
                tasks = try await taskHost.createTasks(fromDraft: draftId, dependsOn: dependsOn, inChat: chatId)
            }
        } catch let error as HandoffError {
            throw error
        } catch {
            throw HandoffError.notAllowed("Saturn couldn’t create the task: \(error.localizedDescription)")
        }
        return createdReply(tasks)
    }

    private func checkDependencies(_ ids: [Int64], in chat: Chat) throws {
        let database = runtime.database
        var problems: [String] = []
        for id in ids {
            guard let task = try database.task(id: id), task.isTask, !task.isMainChat else {
                problems.append("Task \(id) doesn’t exist.")
                continue
            }
            if !isGlobal(chat), task.projectId != chat.projectId { problems.append("Task \(id) “\(task.title)” is in another project.") }
            if task.isClosed, try !database.hasMerged(taskId: id) { problems.append("Task \(id) “\(task.title)” was closed without merging.") }
        }
        guard problems.isEmpty else { throw HandoffError.notAllowed((["depends_on can’t use these tasks:"] + problems).joined(separator: "\n")) }
    }

    private func createdReply(_ tasks: [Chat]) -> String {
        let database = runtime.database
        func line(_ task: Chat) -> String {
            let waiting = database.waitingOn(task)
            let state = waiting.isEmpty ? "its run started" : "waiting on " + waiting.map { "“\($0)”" }.joined(separator: ", ")
            return "task \(task.id.map { "\($0) " } ?? "")“\(task.title)”: \(state)"
        }
        guard tasks.count == 1, let task = tasks.first else {
            let lines = tasks.map { "- " + line($0) }.joined(separator: "\n")
            return "Created \(tasks.count) tasks from the roadmap:\n\(lines)\nEach Pilot has its spec and brief. A waiting task starts on its own once everything it depends on has merged. They report back here. End your turn now."
        }
        let waiting = database.waitingOn(task)
        guard waiting.isEmpty else {
            let titles = waiting.map { "“\($0)”" }.joined(separator: ", ")
            return "Created task \(task.id.map { "\($0) " } ?? "")“\(task.title)”. It waits on \(titles) and starts on its own once they merge. It reports back here. End your turn now."
        }
        return "Created task \(task.id.map { "\($0) " } ?? "")“\(task.title)”. Its Pilot has the spec and brief, and its run started. It reports back here when it finishes, needs the user or fails. End your turn now."
    }

    static let inlineInSpecMode = "This chat is in Spec mode: draft the work with `\(HandoffTool.draftSpec.qualifiedName)`, and create_task takes only the approved draft's draft_id."
    static let draftInVibeMode = "This chat is in Vibe mode: call create_task with the work inline instead."

    nonisolated static func vibeOnSSHHost(_ mode: PlanMode) -> String {
        mode == .auto
            ? "Auto mode can’t run inline tasks on SSH hosts yet. Draft the work for that project with `\(HandoffTool.draftSpec.qualifiedName)` instead; the user’s approval creates the task."
            : "Vibe mode can’t create tasks on SSH hosts yet. Switch this chat to Spec mode for that project."
    }

    private func writeVibeSpec(_ inline: SpecDraftRequest?, mode: PlanMode, from agent: Agent) throws -> (draftId: String, target: Project?) {
        guard var request = inline else { throw HandoffError.missing("title") }
        let required: [(String, Bool)] = [
            ("title", request.title.isEmpty), ("brief", request.brief.isEmpty), ("summary", request.summary.isEmpty),
            ("acceptance_criteria", request.acceptanceCriteria.isEmpty), ("workers", request.workers.isEmpty),
        ]
        if let missing = required.first(where: \.1) { throw HandoffError.missing(missing.0) }
        if request.isRoadmap { throw HandoffError.notAllowed("create_task takes one task. Draft a roadmap of several tasks with `\(HandoffTool.draftSpec.qualifiedName)` instead.") }
        let target = try specTarget(request.project, for: agent)
        if generalChat(of: agent) != nil, try remoteTasks?.remoteTarget(request.project, local: GlobalTargets.taskProjects(runtime.database)) != nil { throw HandoffError.notAllowed(Self.vibeOnSSHHost(mode)) }
        let draftId = "vibe-" + UUID().uuidString.prefix(8).lowercased()
        request.draftId = draftId
        _ = try draftSpec(request, from: agent)
        return (draftId, target)
    }

    func majorTaskChat(of agent: Agent) -> Chat? {
        guard agent.runId == nil else { return nil }
        guard agent.ownsChat, let chatId = agent.taskId, let chat = try? runtime.database.task(id: chatId), chat.isMajorTask else { return nil }
        return chat
    }

    func listTasks(from agent: Agent) async throws -> String {
        let spend = (try? runtime.database.chatSpend()) ?? [:]
        if let major = majorTaskChat(of: agent), let majorId = major.id {
            let members = try runtime.database.tasks(majorTaskId: majorId)
            guard !members.isEmpty else { return "This major task has no tasks." }
            let summaries = taskSummaries(for: members)
            return members.map { taskLine($0, summary: $0.id.flatMap { summaries[$0] }, spend: spend) }.joined(separator: "\n")
        }
        let chat = try requireMainChat(agent)
        guard let chatId = chat.id else { return "" }
        let tasks = try runtime.database.tasks(parentChatId: chatId)
        let remote = await remoteTasks?.remoteTaskLines(originChatId: chatId) ?? []
        guard !tasks.isEmpty || !remote.isEmpty else { return "This Commander chat has no tasks yet. Draft a spec with `\(HandoffTool.draftSpec.qualifiedName)`; the user’s approval creates the task." }
        let summaries = taskSummaries(for: tasks)
        let majorIds = Set(tasks.filter(\.isMajorTask).compactMap(\.id))
        let local = tasks.flatMap { task -> [String] in
            if let majorTaskId = task.majorTaskId, majorIds.contains(majorTaskId) { return [] }
            guard task.isMajorTask, let majorId = task.id else {
                return [taskLine(task, summary: task.id.flatMap { summaries[$0] }, spend: spend)]
            }
            let members = tasks.filter { $0.majorTaskId == majorId }
            return [taskLine(task, summary: summaries[majorId], spend: spend, label: "major task")]
                + members.map { "  " + taskLine($0, summary: $0.id.flatMap { summaries[$0] }, spend: spend) }
        }
        return (local + remote).joined(separator: "\n")
    }

    private func taskLine(_ task: Chat, summary: TaskSummary? = nil, spend: [Int64: Double], label: String = "task") -> String {
        let summary = summary ?? taskSummary(task)
        var fields = ["status \(summary.status.title)", "stage \(summary.stage.rawValue)"]
        if let step = summary.step { fields.append("step “\(step)”") }
        fields.append("cost \((spend[task.id ?? -1] ?? 0).formatted(.currency(code: "USD")))")
        return "- \(label) \(task.id ?? 0) “\(task.title)”: " + fields.joined(separator: "; ")
    }

    func messageTask(_ taskID: Int64, message: String, daemon: DaemonID? = nil, from agent: Agent) async throws -> String {
        if let major = majorTaskChat(of: agent) { return try await messageMember(taskID, message: message, of: major, from: agent) }
        let chat = try requireMainChat(agent)
        let text = "Message from the \(AgentNaming.displayName(of: agent)) of “\(chat.title)”:\n\n\(message)"
        if let daemon, daemon != daemonID {
            guard let chatId = chat.id, let remoteTasks else { throw HandoffError.notAllowed("Saturn can’t reach tasks on other machines here.") }
            let sent = try await remoteTasks.messageRemoteTask(taskID, daemon: daemon, originChatId: chatId, message: text)
            try runtime.database.noteRecovery(ofTask: taskID, daemon: daemon, isMerge: false, in: chat)
            return sent
        }
        guard let task = try runtime.database.task(id: taskID), task.isTask, task.parentChatId == chat.id, task.projectId == chat.projectId || isGlobal(chat) else {
            if let chatId = chat.id, let guest = (taskHost as? ChatSession)?.guest,
               let sent = try await guest.messageTask(taskID, daemon: nil, originChatId: chatId, message: text) {
                try runtime.database.noteRecovery(ofTask: taskID, isMerge: false, in: chat)
                return sent
            }
            throw HandoffError.notAllowed("Task \(taskID) isn’t a task of this Commander chat. Use list_tasks to see yours.")
        }
        guard let taskHost else { throw HandoffError.notAllowed("Saturn can’t message tasks here.") }
        try await taskHost.deliverToTask(task, message: text)
        try runtime.database.noteRecovery(ofTask: taskID, isMerge: false, in: chat, alsoIn: task)
        return "Sent to the Pilot of task \(taskID) “\(task.title)”."
    }

    private func messageMember(_ taskID: Int64, message: String, of major: Chat, from agent: Agent) async throws -> String {
        guard let task = try runtime.database.task(id: taskID), task.isTask, task.majorTaskId == major.id, major.id != nil else {
            throw HandoffError.notAllowed("Task \(taskID) isn’t one of this major task’s tasks. Use list_tasks to see them.")
        }
        guard let taskHost else { throw HandoffError.notAllowed("Saturn can’t message tasks here.") }
        try await taskHost.deliverToTask(task, message: "Message from the \(AgentNaming.displayName(of: agent)) of the major task “\(major.title)”:\n\n\(message)")
        try runtime.database.noteRecovery(ofTask: taskID, isMerge: false, in: major, alsoIn: task)
        return "Sent to the Pilot of task \(taskID) “\(task.title)”."
    }

    struct TaskSummary {
        var status: ChatStatusTarget
        var stage: ChatStage
        var step: String?
    }

    func taskSummary(_ task: Chat) -> TaskSummary {
        taskSummary(task, facts: taskFacts(task))
    }

    func taskSummary(_ task: Chat, facts: ChatStage.Facts) -> TaskSummary {
        let run = facts.latestRun
        let step = run.flatMap { run -> String? in
            guard run.isActive, let stepId = run.currentStep else { return nil }
            if let currentStep = facts.currentStep { return currentStep.displayTitle }
            if engine != nil {
                if DeliveryPipeline.isMerge(stepId) { return "Merge" }
                if stepId.hasPrefix(DeliveryPipeline.checkPrefix) { return String(stepId.dropFirst(DeliveryPipeline.checkPrefix.count)) }
            }
            return stepId
        }
        return TaskSummary(status: Self.statusTarget(of: task), stage: ChatStage.of(facts), step: step)
    }

    func taskSummaries(for tasks: [Chat]) -> [Int64: TaskSummary] {
        let factsByTask = taskFactsBatch(for: tasks)
        var result: [Int64: TaskSummary] = [:]
        result.reserveCapacity(factsByTask.count)
        for task in tasks {
            guard let taskId = task.id, let facts = factsByTask[taskId] else { continue }
            result[taskId] = taskSummary(task, facts: facts)
        }
        return result
    }

    func taskFacts(_ task: Chat) -> ChatStage.Facts {
        guard let taskId = task.id else { return ChatStage.Facts() }
        return taskFactsBatch(for: [task])[taskId] ?? ChatStage.Facts()
    }

    private struct BatchedTaskFactsData {
        var dbRunsByTask: [Int64: [Run]] = [:]
        var latestRunByTask: [Int64: Run] = [:]
        var engineStatesByRunId: [Int64: String] = [:]
        var openRequestsByTask: [Int64: [ChatRequestKind]] = [:]
        var openProposalTaskIds: Set<Int64> = []
        var pendingPermissionsByTask: [Int64: Int] = [:]
        var ownerIdByTask: [Int64: Int64] = [:]
        var depTitles: [Int64: String] = [:]
        var mergedDepIds: Set<Int64> = []
    }

    private static let sqlInChunkSize = 400

    private static func chunked(_ ids: [Int64]) -> [[Int64]] {
        guard ids.count > sqlInChunkSize else { return ids.isEmpty ? [] : [ids] }
        return stride(from: 0, to: ids.count, by: sqlInChunkSize).map {
            Array(ids[$0..<min($0 + sqlInChunkSize, ids.count)])
        }
    }

    func taskFactsBatch(for tasks: [Chat]) -> [Int64: ChatStage.Facts] {
        let validTasks = tasks.filter { $0.id != nil }
        guard !validTasks.isEmpty else { return [:] }

        let taskIds = Array(Set(validTasks.compactMap(\.id))).sorted()
        let projectIds = Array(Set(validTasks.map(\.projectId))).sorted()
        let liveRuns = engine?.runs ?? [:]
        let liveHolds = engine?.holds ?? [:]
        let hasEngine = engine != nil
        let activeLoaded = runtime.activeLoadedSessionsByID()
        let activeTaskIds = Set(activeLoaded.values.compactMap(\.agent.taskId))
        let candidateOwnerTaskIds = taskIds.filter { activeTaskIds.contains($0) }

        let data: BatchedTaskFactsData = (try? runtime.database.writer.read { db in
            var batch = BatchedTaskFactsData()

            for chunk in Self.chunked(taskIds) {
                let runs = try Run.filter(chunk.contains(Column("taskId"))).fetchAll(db)
                for run in runs {
                    batch.dbRunsByTask[run.taskId, default: []].append(run)
                }
            }

            var stateRunIds: [Int64] = []
            for (taskId, runs) in batch.dbRunsByTask {
                let latest = runs
                    .map { liveRuns[$0.id ?? -1] ?? $0 }
                    .max { ($0.startedAt, $0.id ?? 0) < ($1.startedAt, $1.id ?? 0) }
                if let latest {
                    batch.latestRunByTask[taskId] = latest
                    if let runId = latest.id,
                       liveHolds[runId] == nil || (hasEngine && liveRuns[runId] == nil && latest.currentStep != nil) {
                        stateRunIds.append(runId)
                    }
                }
            }

            if !stateRunIds.isEmpty {
                stateRunIds.sort()
                for chunk in Self.chunked(stateRunIds) {
                    let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                    let rows = try Row.fetchAll(
                        db,
                        sql: "SELECT id, engineState FROM run WHERE id IN (\(placeholders)) AND engineState IS NOT NULL AND engineState != '{}'",
                        arguments: StatementArguments(chunk)
                    )
                    for row in rows {
                        let id: Int64 = row["id"]
                        if let state: String = row["engineState"] {
                            batch.engineStatesByRunId[id] = state
                        }
                    }
                }
            }

            for chunk in Self.chunked(taskIds) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT taskId, kind FROM chatRequest
                        WHERE status = ? AND taskId IN (\(placeholders))
                        ORDER BY createdAt, id
                        """,
                    arguments: [ChatRequestState.open.rawValue] + StatementArguments(chunk)
                )
                for row in rows {
                    let taskId: Int64 = row["taskId"]
                    let rawKind: String = row["kind"]
                    if let kind = ChatRequestKind(rawValue: rawKind) {
                        batch.openRequestsByTask[taskId, default: []].append(kind)
                    }
                }
            }

            for chunk in Self.chunked(projectIds) {
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                let proposalIds = try Int64.fetchAll(
                    db,
                    sql: """
                        SELECT DISTINCT taskId FROM chatMessage
                        WHERE projectId IN (\(placeholders)) AND kind = ? AND status = ?
                        """,
                    arguments: StatementArguments(chunk) + [ChatMessageKind.proposal.rawValue, ProposalStatus.open.rawValue]
                )
                batch.openProposalTaskIds.formUnion(proposalIds)

                let permRows = try Row.fetchAll(
                    db,
                    sql: """
                        SELECT chatMessage.taskId AS taskId, COUNT(*) AS count
                        FROM chatMessage
                        JOIN task ON task.id = chatMessage.taskId
                        WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ?
                          AND task.closedAt IS NULL AND chatMessage.projectId IN (\(placeholders))
                        GROUP BY chatMessage.taskId
                        """,
                    arguments: [ChatMessageKind.permission.rawValue, PermissionCardStatus.pending.rawValue] + StatementArguments(chunk)
                )
                for row in permRows {
                    let taskId: Int64 = row["taskId"]
                    let count: Int = row["count"]
                    batch.pendingPermissionsByTask[taskId] = count
                }
            }

            if !candidateOwnerTaskIds.isEmpty {
                for chunk in Self.chunked(candidateOwnerTaskIds) {
                    let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                    let rows = try Row.fetchAll(
                        db,
                        sql: "SELECT taskId, MIN(id) AS id FROM agent WHERE taskId IN (\(placeholders)) GROUP BY taskId",
                        arguments: StatementArguments(chunk)
                    )
                    for row in rows {
                        let taskId: Int64 = row["taskId"]
                        if let ownerId: Int64 = row["id"] {
                            batch.ownerIdByTask[taskId] = ownerId
                        }
                    }
                }
            }

            var depIds = Set<Int64>()
            for task in validTasks {
                guard task.isTask, !task.isClosed, let taskId = task.id,
                      let deps = task.dependsOnTaskIds, !deps.isEmpty,
                      (batch.dbRunsByTask[taskId] ?? []).isEmpty else { continue }
                depIds.formUnion(deps)
            }
            if !depIds.isEmpty {
                let sortedDeps = depIds.sorted()
                for chunk in Self.chunked(sortedDeps) {
                    let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                    let titleRows = try Row.fetchAll(
                        db,
                        sql: "SELECT id, title FROM task WHERE id IN (\(placeholders))",
                        arguments: StatementArguments(chunk)
                    )
                    for row in titleRows {
                        let id: Int64 = row["id"]
                        let title: String = row["title"]
                        batch.depTitles[id] = title
                    }
                    let merged = try Int64.fetchAll(
                        db,
                        sql: "SELECT DISTINCT taskId FROM run WHERE mergedAt IS NOT NULL AND taskId IN (\(placeholders))",
                        arguments: StatementArguments(chunk)
                    )
                    batch.mergedDepIds.formUnion(merged)
                }
            }

            return batch
        }) ?? BatchedTaskFactsData()

        var result: [Int64: ChatStage.Facts] = [:]
        result.reserveCapacity(validTasks.count)
        for task in validTasks {
            guard let taskId = task.id else { continue }
            let latest = data.latestRunByTask[taskId]
            let decodedState: RunEngineState? = latest?.id.flatMap { runId in
                guard let raw = data.engineStatesByRunId[runId] else { return nil }
                let needsHold = liveHolds[runId] == nil && raw.contains("\"hold\"")
                let needsCrew = hasEngine && liveRuns[runId] == nil && latest?.currentStep != nil && raw.contains("\"crew\"")
                guard needsHold || needsCrew else { return nil }
                return try? RunEngineState.decode(raw)
            }
            let hold = latest?.id.flatMap { liveHolds[$0] ?? decodedState?.hold }
            let currentStep: PipelineStep? = latest.flatMap { run in
                guard let stepId = run.currentStep, let engine else { return nil }
                let pipeline: DeliveryPipeline
                if let runId = run.id, liveRuns[runId] != nil {
                    pipeline = engine.pipeline(for: run)
                } else {
                    pipeline = RunEngine.pipeline(for: run, crew: decodedState?.crew)
                }
                return pipeline.step(stepId)
            }
            let waitingOn: [String]
            if task.isTask, !task.isClosed, let deps = task.dependsOnTaskIds, !deps.isEmpty,
               (data.dbRunsByTask[taskId] ?? []).isEmpty {
                waitingOn = deps.compactMap { data.mergedDepIds.contains($0) ? nil : data.depTitles[$0] }
            } else {
                waitingOn = []
            }
            let ownerWorking = data.ownerIdByTask[taskId].map { activeLoaded[$0] != nil } ?? false
            result[taskId] = ChatStage.facts(
                for: task,
                latestRun: latest,
                currentStep: currentStep,
                hold: hold,
                openRequests: data.openRequestsByTask[taskId] ?? [],
                pendingPermissions: data.pendingPermissionsByTask[taskId] ?? 0,
                hasOpenProposal: data.openProposalTaskIds.contains(taskId),
                commanderIsWorking: ownerWorking,
                waitingOn: waitingOn
            )
        }
        return result
    }

    static func statusTarget(of task: Chat) -> ChatStatusTarget {
        switch task.closeReason {
        case .done?: .resolved
        case .dropped?, .archived?: .closed
        case nil: task.isFinished ? .finished : .open
        }
    }
}

extension HandoffTool {
    static let majorTaskTools: Set<HandoffTool> = [.askHuman, .readChat, .listTasks, .messageTask, .setChatStatus, .messageAgent, .listAgents]
}
