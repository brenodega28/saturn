import Foundation
import GRDB

public struct SidebarSnapshot: Sendable {
    public struct ProjectData: Sendable {
        public var chats: [Chat] = []
        public var lastActivity: [Int64: Date] = [:]
        public var openProposalChatIDs: Set<Int64> = []
        public var runsByChat: [Int64: [Run]] = [:]
        public var latestRunByChat: [Int64: Run] = [:]
        public var finishedRunIDsByChat: [Int64: Set<Int64>] = [:]
        public var ownerAgentsByChat: [Int64: Agent] = [:]
        public var workersByChat: [Int64: [Agent]] = [:]
        public var latestRunHoldByChat: [Int64: RunHold] = [:]
        public var latestRunCurrentStepByChat: [Int64: PipelineStep] = [:]
        public var waitingOnByChat: [Int64: [String]] = [:]

        public init() {}
    }

    public var byProject: [Int64: ProjectData]

    public init(byProject: [Int64: ProjectData] = [:]) {
        self.byProject = byProject
    }
}

extension AppDatabase {
    private static let sqlInChunkSize = 400

    /// Fetches all sidebar data for the given projects inside a single SQLite read transaction,
    /// avoiding per-chat N+1 queries and skipping engineState/pipeline decoding for closed chats.
    public func sidebarSnapshot(projectIds: [Int64]) throws -> SidebarSnapshot {
        let uniqueProjectIDs = Array(Set(projectIds))
        guard !uniqueProjectIDs.isEmpty else { return SidebarSnapshot() }

        return try writer.read { db in
            var byProject: [Int64: SidebarSnapshot.ProjectData] = Dictionary(
                uniqueKeysWithValues: uniqueProjectIDs.map { ($0, SidebarSnapshot.ProjectData()) }
            )

            // 1. All chats with runs, messages, or requests across the target projects.
            var openChats: [Chat] = []
            var openChatIDs: [Int64] = []
            var openChatProjectByID: [Int64: Int64] = [:]

            for chunk in uniqueProjectIDs.chunked(size: Self.sqlInChunkSize) {
                let placeholders = Self.placeholders(count: chunk.count)
                let chats = try Chat.fetchAll(db, sql: """
                    SELECT task.* FROM task
                    WHERE task.projectId IN (\(placeholders))
                      AND (EXISTS (SELECT 1 FROM run WHERE run.taskId = task.id)
                           OR EXISTS (SELECT 1 FROM chatMessage WHERE chatMessage.taskId = task.id)
                           OR EXISTS (SELECT 1 FROM chatRequest WHERE chatRequest.taskId = task.id))
                    ORDER BY task.updatedAt DESC, task.id DESC
                    """, arguments: StatementArguments(chunk))
                for chat in chats {
                    byProject[chat.projectId, default: SidebarSnapshot.ProjectData()].chats.append(chat)
                    if !chat.isClosed, let chatID = chat.id {
                        openChats.append(chat)
                        openChatIDs.append(chatID)
                        openChatProjectByID[chatID] = chat.projectId
                    }
                }
            }

            // 2. Bulk lastActivity timestamps across messages, requests, and runs.
            for chunk in uniqueProjectIDs.chunked(size: Self.sqlInChunkSize) {
                let placeholders = Self.placeholders(count: chunk.count)
                let rows = try Row.fetchAll(db, sql: """
                    SELECT projectId, taskId, MAX(at) AS at FROM (
                        SELECT chatMessage.projectId AS projectId, chatMessage.taskId AS taskId, chatMessage.createdAt AS at
                        FROM chatMessage
                        WHERE chatMessage.projectId IN (\(placeholders)) AND chatMessage.kind <> 'user'
                        UNION ALL
                        SELECT chatRequest.projectId, chatRequest.taskId, chatRequest.createdAt
                        FROM chatRequest
                        WHERE chatRequest.projectId IN (\(placeholders)) AND chatRequest.taskId IS NOT NULL
                        UNION ALL
                        SELECT run.projectId, run.taskId, COALESCE(run.endedAt, run.startedAt)
                        FROM run
                        WHERE run.projectId IN (\(placeholders))
                    ) GROUP BY projectId, taskId
                    """, arguments: StatementArguments(chunk + chunk + chunk))
                for row in rows {
                    let pid: Int64 = row["projectId"]
                    let chatID: Int64 = row["taskId"]
                    guard let at: Date = row["at"] else { continue }
                    let existing = byProject[pid]?.lastActivity[chatID]
                    byProject[pid, default: SidebarSnapshot.ProjectData()].lastActivity[chatID] = existing.map { max($0, at) } ?? at
                }
            }

            // 3. Bulk open proposal chat IDs.
            for chunk in uniqueProjectIDs.chunked(size: Self.sqlInChunkSize) {
                let placeholders = Self.placeholders(count: chunk.count)
                let rows = try Row.fetchAll(db, sql: """
                    SELECT DISTINCT projectId, taskId FROM chatMessage
                    WHERE projectId IN (\(placeholders)) AND kind = 'proposal' AND status = 'open'
                    """, arguments: StatementArguments(chunk))
                for row in rows {
                    let pid: Int64 = row["projectId"]
                    let chatID: Int64 = row["taskId"]
                    byProject[pid, default: SidebarSnapshot.ProjectData()].openProposalChatIDs.insert(chatID)
                }
            }

            // 4. Bulk runs for open chats (skipping closed chats' runs to avoid unnecessary decoding).
            var chatOfRun: [Int64: (projectID: Int64, chatID: Int64)] = [:]
            var latestOpenRunByID: [Int64: Run] = [:]

            if !openChatIDs.isEmpty {
                for chunk in openChatIDs.chunked(size: Self.sqlInChunkSize) {
                    let placeholders = Self.placeholders(count: chunk.count)
                    let runs = try Run.fetchAll(db, sql: """
                        SELECT * FROM run
                        WHERE taskId IN (\(placeholders))
                        ORDER BY startedAt, id
                        """, arguments: StatementArguments(chunk))
                    for run in runs {
                        let pid = run.projectId
                        let chatID = run.taskId
                        byProject[pid, default: SidebarSnapshot.ProjectData()].runsByChat[chatID, default: []].append(run)
                        if let runID = run.id {
                            chatOfRun[runID] = (pid, chatID)
                            if !run.isActive {
                                byProject[pid, default: SidebarSnapshot.ProjectData()].finishedRunIDsByChat[chatID, default: []].insert(runID)
                            }
                        }
                        if let existing = byProject[pid]?.latestRunByChat[chatID] {
                            if (existing.startedAt, existing.id ?? 0) < (run.startedAt, run.id ?? 0) {
                                byProject[pid]?.latestRunByChat[chatID] = run
                            }
                        } else {
                            byProject[pid, default: SidebarSnapshot.ProjectData()].latestRunByChat[chatID] = run
                        }
                    }
                }
            }

            for chatID in openChatIDs {
                guard let pid = openChatProjectByID[chatID],
                      let latest = byProject[pid]?.latestRunByChat[chatID],
                      let runID = latest.id else { continue }
                latestOpenRunByID[runID] = latest
            }

            // 5. Decode engineState ONCE per open chat's latest run (skipping empty "{}" states and closed chats).
            if !latestOpenRunByID.isEmpty {
                let decoder = JSONDecoder()
                let latestRunIDs = Array(latestOpenRunByID.keys)
                for chunk in latestRunIDs.chunked(size: Self.sqlInChunkSize) {
                    let placeholders = Self.placeholders(count: chunk.count)
                    let rows = try Row.fetchAll(db, sql: """
                        SELECT id, engineState FROM run WHERE id IN (\(placeholders))
                        """, arguments: StatementArguments(chunk))
                    for row in rows {
                        let runID: Int64 = row["id"]
                        guard let run = latestOpenRunByID[runID] else { continue }
                        let json: String = row["engineState"] ?? "{}"
                        let state: RunEngineState
                        if json.count <= 2 {
                            state = RunEngineState()
                        } else {
                            state = (try? decoder.decode(RunEngineState.self, from: Data(json.utf8))) ?? RunEngineState()
                        }
                        if let hold = state.hold {
                            byProject[run.projectId, default: SidebarSnapshot.ProjectData()].latestRunHoldByChat[run.taskId] = hold
                        }
                        if run.isActive, let stepID = run.currentStep {
                            let pipeline = RunEngine.pipeline(for: run, crew: state.crew)
                            if let step = pipeline.step(stepID) {
                                byProject[run.projectId, default: SidebarSnapshot.ProjectData()].latestRunCurrentStepByChat[run.taskId] = step
                            }
                        }
                    }
                }
            }

            // 6. Bulk non-archived worker agents for target projects.
            var unresolvedRunAgents: [(agent: Agent, runID: Int64)] = []
            for chunk in uniqueProjectIDs.chunked(size: Self.sqlInChunkSize) {
                let placeholders = Self.placeholders(count: chunk.count)
                let agents = try Agent.fetchAll(db, sql: """
                    SELECT * FROM agent
                    WHERE projectId IN (\(placeholders)) AND archivedAt IS NULL
                    ORDER BY createdAt, id
                    """, arguments: StatementArguments(chunk))
                for agent in agents where !agent.isHidden && !agent.ownsChat {
                    if let chatID = agent.taskId {
                        byProject[agent.projectId, default: SidebarSnapshot.ProjectData()].workersByChat[chatID, default: []].append(agent)
                    } else if let runID = agent.runId {
                        if let target = chatOfRun[runID] {
                            byProject[target.projectID, default: SidebarSnapshot.ProjectData()].workersByChat[target.chatID, default: []].append(agent)
                        } else {
                            unresolvedRunAgents.append((agent, runID))
                        }
                    }
                }
            }

            if !unresolvedRunAgents.isEmpty {
                let missingRunIDs = Array(Set(unresolvedRunAgents.map(\.runID)))
                var extraChatOfRun: [Int64: (projectID: Int64, chatID: Int64)] = [:]
                for chunk in missingRunIDs.chunked(size: Self.sqlInChunkSize) {
                    let placeholders = Self.placeholders(count: chunk.count)
                    let rows = try Row.fetchAll(db, sql: """
                        SELECT id, projectId, taskId FROM run WHERE id IN (\(placeholders))
                        """, arguments: StatementArguments(chunk))
                    for row in rows {
                        let rid: Int64 = row["id"]
                        let pid: Int64 = row["projectId"]
                        let tid: Int64 = row["taskId"]
                        extraChatOfRun[rid] = (pid, tid)
                    }
                }
                for (agent, runID) in unresolvedRunAgents {
                    guard let target = extraChatOfRun[runID] else { continue }
                    byProject[target.projectID, default: SidebarSnapshot.ProjectData()].workersByChat[target.chatID, default: []].append(agent)
                }
            }

            // 7. Bulk owner agents (lowest id per taskId) for open chats.
            if !openChatIDs.isEmpty {
                for chunk in openChatIDs.chunked(size: Self.sqlInChunkSize) {
                    let placeholders = Self.placeholders(count: chunk.count)
                    let owners = try Agent.fetchAll(db, sql: """
                        SELECT a.* FROM agent a
                        JOIN (
                            SELECT taskId, MIN(id) AS minId
                            FROM agent
                            WHERE taskId IN (\(placeholders))
                            GROUP BY taskId
                        ) m ON m.minId = a.id
                        """, arguments: StatementArguments(chunk))
                    for owner in owners {
                        guard let chatID = owner.taskId, let pid = openChatProjectByID[chatID] else { continue }
                        byProject[pid, default: SidebarSnapshot.ProjectData()].ownerAgentsByChat[chatID] = owner
                    }
                }
            }

            // 8. Bulk waitingOn dependencies for open tasks that have dependencies and no runs yet.
            let waitingCandidates = openChats.filter { chat in
                guard chat.isTask, let chatID = chat.id, let deps = chat.dependsOnTaskIds, !deps.isEmpty else { return false }
                return (byProject[chat.projectId]?.runsByChat[chatID] ?? []).isEmpty
            }
            if !waitingCandidates.isEmpty {
                let allDepIDs = Array(Set(waitingCandidates.flatMap { $0.dependsOnTaskIds ?? [] }))
                var unmergedTitles: [Int64: String] = [:]
                for chunk in allDepIDs.chunked(size: Self.sqlInChunkSize) {
                    let placeholders = Self.placeholders(count: chunk.count)
                    let rows = try Row.fetchAll(db, sql: """
                        SELECT t.id, t.title
                        FROM task t
                        WHERE t.id IN (\(placeholders))
                          AND NOT EXISTS (SELECT 1 FROM run r WHERE r.taskId = t.id AND r.mergedAt IS NOT NULL)
                        """, arguments: StatementArguments(chunk))
                    for row in rows {
                        let depID: Int64 = row["id"]
                        let title: String = row["title"]
                        unmergedTitles[depID] = title
                    }
                }
                for chat in waitingCandidates {
                    guard let chatID = chat.id, let deps = chat.dependsOnTaskIds else { continue }
                    let titles = deps.compactMap { unmergedTitles[$0] }
                    if !titles.isEmpty {
                        byProject[chat.projectId, default: SidebarSnapshot.ProjectData()].waitingOnByChat[chatID] = titles
                    }
                }
            }

            return SidebarSnapshot(byProject: byProject)
        }
    }

    private static func placeholders(count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }
}

private extension Array {
    func chunked(size: Int) -> [ArraySlice<Element>] {
        guard size > 0, !isEmpty else { return [] }
        var result: [ArraySlice<Element>] = []
        result.reserveCapacity((count + size - 1) / size)
        var start = startIndex
        while start < endIndex {
            let end = index(start, offsetBy: size, limitedBy: endIndex) ?? endIndex
            result.append(self[start..<end])
            start = end
        }
        return result
    }
}
