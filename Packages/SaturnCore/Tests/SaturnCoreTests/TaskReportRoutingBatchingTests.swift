import Foundation
import GRDB
import Synchronization
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct TaskReportRoutingBatchingTests {
    // MARK: - Helpers

    final class SQLCounter: Sendable {
        private let count = Mutex(0)
        private let enabled = Mutex(false)

        func start() {
            count.withLock { $0 = 0 }
            enabled.withLock { $0 = true }
        }

        func stop() -> Int {
            enabled.withLock { $0 = false }
            return count.withLock { $0 }
        }

        func record() {
            if enabled.withLock({ $0 }) {
                count.withLock { $0 += 1 }
            }
        }
    }

    static func makeDatabase(at url: URL, counter: SQLCounter) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            db.trace { _ in counter.record() }
        }
        return try AppDatabase(DatabasePool(path: url.path, configuration: config))
    }

    static func transcriptText(lines: Int) -> String {
        var result: [String] = [
            #"{"type":"system","subtype":"init","session_id":"sess-bench","model":"claude-sonnet-4-6"}"#,
        ]
        result.reserveCapacity(lines)
        for index in 1..<lines {
            if index % 3 == 0 {
                result.append(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t\#(index)","name":"Read","input":{"file_path":"/repo/Sources/File\#(index).swift","offset":1,"limit":120}}],"usage":{"input_tokens":1200,"output_tokens":180}}}"#)
            } else if index % 3 == 1 {
                result.append(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t\#(index - 1)","content":"struct Example\#(index) { var value: Int = \#(index); func compute() -> Int { return value * 2 } } // padding to simulate realistic code context in transcripts"}]}}"#)
            } else {
                result.append(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Step \#(index): analyzed File\#(index).swift and confirmed all invariants hold across the pipeline and storage layers. Ready to proceed with the next verification pass."}],"usage":{"input_tokens":1500,"output_tokens":210}}}"#)
            }
        }
        return result.joined(separator: "\n") + "\n"
    }

    static func transcriptText(targetBytes: Int) -> String {
        let base = transcriptText(lines: 150)
        var text = base
        while text.utf8.count < targetBytes {
            text += base
        }
        return text
    }

    static func writeTranscript(_ text: String, agentId: Int64, paths: AppPaths) throws {
        let url = paths.transcript(agentId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    static func ms(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds) * 1000.0 + Double(c.attoseconds) / 1e15
    }

    // MARK: - 1. Batched taskFactsBatch & taskSummaries Parity + Edge Cases

    @Test func taskFactsBatchMatchesSingleTaskFactsAcrossAllStatesWithoutLoadingUnloadedSessions() async throws {
        let root = DaemonTestPaths.shortDirectory("tfb")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let database = try AppDatabase.inMemory()
        let runtime = AgentRuntime(database: database, paths: paths, secrets: InMemorySecretStore(), providerMode: .claudeSignIn)
        let driver = AgentRunDriver(runtime: runtime)
        let engine = RunEngine(database: database, driver: driver)
        driver.engine = engine

        let now = Date()
        let project1 = try database.openProject(at: root.appending(path: "p1"))
        let project2 = try database.openProject(at: root.appending(path: "p2"))
        let p1 = try #require(project1.id)
        let p2 = try #require(project2.id)

        // Task 1: Merged dependency
        let depMerged = try database.insert(Chat(projectId: p1, title: "Dep Merged", body: "", source: .chat, status: .done, kind: .task, createdAt: now, updatedAt: now))
        _ = try await database.writer.write { db in
            var run = Run(projectId: p1, taskId: depMerged.id!, workflow: "delivery", status: .succeeded, startedAt: now.addingTimeInterval(-300), endedAt: now.addingTimeInterval(-200), mergedAt: now.addingTimeInterval(-100))
            try run.insert(db)
        }

        // Task 2: Unmerged dependency
        let depUnmerged = try database.insert(Chat(projectId: p1, title: "Dep Unmerged", body: "", source: .chat, status: .running, kind: .task, createdAt: now, updatedAt: now))

        // Task 3: Waiting on depMerged + depUnmerged (should only wait on depUnmerged)
        let waitingTask = try database.insert(Chat(projectId: p1, title: "Waiting", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now))
        try database.setDependencies(taskId: waitingTask.id!, on: [depMerged.id!, depUnmerged.id!])

        // Task 4: Has dependency on depUnmerged BUT already has a run (should NOT be waiting)
        let startedDepTask = try database.insert(Chat(projectId: p1, title: "Already Started", body: "", source: .chat, status: .running, kind: .task, createdAt: now, updatedAt: now))
        try database.setDependencies(taskId: startedDepTask.id!, on: [depUnmerged.id!])
        _ = try await database.writer.write { db in
            var run = Run(projectId: p1, taskId: startedDepTask.id!, workflow: "delivery", currentStep: "build", status: .running, startedAt: now)
            try run.insert(db)
        }

        // Task 5: Approval hold persisted in DB engineState + open approval request
        let approvalTask = try database.insert(Chat(projectId: p1, title: "Approval", body: "", source: .chat, status: .waitingOnYou, kind: .task, createdAt: now, updatedAt: now))
        let approvalRunId = try await database.writer.write { db -> Int64 in
            var old = Run(projectId: p1, taskId: approvalTask.id!, workflow: "delivery", status: .failed, startedAt: now.addingTimeInterval(-500), endedAt: now.addingTimeInterval(-400))
            try old.insert(db)
            var latest = Run(projectId: p1, taskId: approvalTask.id!, workflow: "delivery", currentStep: "approve", status: .waitingOnYou, startedAt: now.addingTimeInterval(-100))
            try latest.insert(db)
            return latest.id!
        }
        try database.save(RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", runStepId: 77, message: "Ready?")), runId: approvalRunId)
        _ = try database.createChatRequest(ChatRequest(projectId: p1, taskId: approvalTask.id!, runId: approvalRunId, kind: .approval, title: "Merge?", createdAt: now))
        let answeredReq = try database.createChatRequest(ChatRequest(projectId: p1, taskId: approvalTask.id!, kind: .question, title: "Old Q", createdAt: now.addingTimeInterval(-50)))
        _ = try database.resolveChatRequest(id: answeredReq.id!, response: "yes")

        // Task 6: Pending permissions + open proposal (open task)
        let needsPermTask = try database.insert(Chat(projectId: p2, title: "Needs Perm", body: "", source: .chat, status: .running, kind: .task, createdAt: now, updatedAt: now))
        _ = try database.insert(ChatMessage(projectId: p2, taskId: needsPermTask.id!, kind: .permission, text: "curl", title: "Builder", createdAt: now, permissionRequestId: 1, permissionStatus: .pending, capability: .network))
        _ = try database.insert(ChatMessage(projectId: p2, taskId: needsPermTask.id!, kind: .permission, text: "git push", title: "Builder", createdAt: now, permissionRequestId: 2, permissionStatus: .pending, capability: .network))
        _ = try database.insert(ChatMessage(projectId: p2, taskId: needsPermTask.id!, kind: .permission, text: "done", title: "Builder", createdAt: now, permissionRequestId: 3, permissionStatus: .allowed, capability: .network))
        _ = try database.insert(ChatMessage(projectId: p2, taskId: needsPermTask.id!, kind: .proposal, text: "Plan", title: "Run", status: .open, createdAt: now))

        // Task 7: Closed task with pending permission row (pendingPermissions MUST be 0 because closedAt IS NOT NULL)
        let closedTask = try database.insert(Chat(projectId: p2, title: "Closed", body: "", source: .chat, status: .done, closedAt: now, closeReason: .done, kind: .task, createdAt: now, updatedAt: now))
        _ = try database.insert(ChatMessage(projectId: p2, taskId: closedTask.id!, kind: .permission, text: "stale", title: "Builder", createdAt: now, permissionRequestId: 4, permissionStatus: .pending, capability: .network))

        // Task 8: Unloaded owner with transcript on disk (must stay unloaded!)
        let unloadedOwnerTask = try database.insert(Chat(projectId: p2, title: "Unloaded Pilot", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now))
        let ownerAgent = try database.insert(Agent(projectId: p2, role: AgentKind.pilot.rawValue, name: "Pilot", status: .idle, model: "sonnet", readOnly: true, taskId: unloadedOwnerTask.id!, createdAt: now, updatedAt: now))
        try Self.writeTranscript(Self.transcriptText(lines: 20), agentId: ownerAgent.id!, paths: paths)

        // Reload waitingTask & startedDepTask from DB so dependsOnTaskIds are populated
        let rawTasks: [Chat] = [depMerged, depUnmerged, waitingTask, startedDepTask, approvalTask, needsPermTask, closedTask, unloadedOwnerTask]
        let allTasks: [Chat] = try rawTasks.compactMap { try database.task(id: $0.id!) }

        let batchFacts = driver.taskFactsBatch(for: allTasks)
        let batchSummaries = driver.taskSummaries(for: allTasks)

        #expect(runtime.loadedSessions.isEmpty)
        #expect(batchFacts.count == allTasks.count)
        #expect(batchSummaries.count == allTasks.count)

        for task in allTasks {
            let id = try #require(task.id)
            let singleFacts = driver.taskFacts(task)
            let singleSummary = driver.taskSummary(task)
            #expect(batchFacts[id] == singleFacts)
            #expect(batchSummaries[id]?.status == singleSummary.status)
            #expect(batchSummaries[id]?.stage == singleSummary.stage)
            #expect(batchSummaries[id]?.step == singleSummary.step)
        }
        // Single-task calls must also never instantiate unloaded sessions!
        #expect(runtime.loadedSessions.isEmpty)

        // Verify key domain assertions
        #expect(batchFacts[waitingTask.id!]?.waitingOn == ["Dep Unmerged"])
        #expect(ChatStage.of(batchFacts[waitingTask.id!]!) == .waiting)
        #expect(batchFacts[startedDepTask.id!]?.waitingOn == [])
        #expect(ChatStage.of(batchFacts[startedDepTask.id!]!) == .building)
        #expect(ChatStage.of(batchFacts[approvalTask.id!]!) == .readyToMerge)
        #expect(batchFacts[approvalTask.id!]?.hold?.runStepId == 77)
        #expect(batchFacts[approvalTask.id!]?.openRequests == [.approval])
        #expect(batchFacts[needsPermTask.id!]?.pendingPermissions == 2)
        #expect(batchFacts[needsPermTask.id!]?.hasOpenProposal == true)
        #expect(ChatStage.of(batchFacts[needsPermTask.id!]!) == .needsYou)
        #expect(batchFacts[closedTask.id!]?.pendingPermissions == 0)
        #expect(ChatStage.of(batchFacts[closedTask.id!]!) == .done)
        #expect(batchFacts[unloadedOwnerTask.id!]?.commanderIsWorking == false)
    }

    @Test func taskFactsBatchChunksOverFourHundredTasksCleanly() async throws {
        let root = DaemonTestPaths.shortDirectory("chunk")
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try AppDatabase.inMemory()
        let runtime = AgentRuntime(database: database, paths: AppPaths(root: root), secrets: InMemorySecretStore(), providerMode: .claudeSignIn)
        let driver = AgentRunDriver(runtime: runtime)
        let now = Date()
        let project = try database.openProject(at: root)
        let pid = try #require(project.id)

        let tasks: [Chat] = try await database.writer.write { db in
            var created: [Chat] = []
            for i in 0..<450 {
                var task = Chat(projectId: pid, title: "T\(i)", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now)
                try task.insert(db)
                if i % 10 == 0 {
                    var run = Run(projectId: pid, taskId: task.id!, workflow: "delivery", status: .failed, startedAt: now, endedAt: now)
                    try run.insert(db)
                }
                created.append(task)
            }
            return created
        }

        let facts = driver.taskFactsBatch(for: tasks)
        #expect(facts.count == 450)
        for (idx, task) in tasks.enumerated() {
            let stage = ChatStage.of(try #require(facts[task.id!]))
            #expect(stage == (idx % 10 == 0 ? .stuck : .idle))
        }
    }

    // MARK: - 2. TaskReport Edge Cases (Cleared Notes, Major Tasks, Spec Drafts, Zero Loaded Sessions)

    @Test func taskReportIgnoresClearedReportNotesAndFinishesMergedMajorTasks() async throws {
        let root = DaemonTestPaths.shortDirectory("tr-edge")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let database = try AppDatabase.inMemory()
        let runtime = AgentRuntime(database: database, paths: paths, secrets: InMemorySecretStore(), providerMode: .claudeSignIn)
        let driver = AgentRunDriver(runtime: runtime)
        let engine = RunEngine(database: database, driver: driver)
        let chat = ChatSession(runtime: runtime, engine: engine, driver: driver)
        chat.taskReport.debounce = Duration.seconds(3600)

        let now = Date()
        let project = try database.openProject(at: root)
        let pid = try #require(project.id)
        let main = try database.insert(Chat(projectId: pid, title: "Commander", body: "", source: .chat, status: .incoming, kind: .chat, createdAt: now, updatedAt: now))
        let mainId = try #require(main.id)

        // Task whose previous report note was cleared with /clear
        let task = try database.insert(Chat(projectId: pid, title: "Cleared Note Task", body: "", source: .chat, status: .running, kind: .task, parentChatId: mainId, createdAt: now.addingTimeInterval(10), updatedAt: now))
        _ = try database.setFinished(taskId: task.id!, at: now)
        // Insert a cleared task-report note for this task
        try await database.writer.write { db in
            var cleared = ChatMessage(projectId: pid, taskId: mainId, kind: .note, text: "Old cleared", title: "task-report:\(task.id!):finished", createdAt: now.addingTimeInterval(-10))
            cleared.clearedAt = now.addingTimeInterval(-5)
            try cleared.insert(db)
        }

        // Major task with 1 merged member + 1 dropped member (should auto-finish!)
        let majorReady = try database.insert(Chat(projectId: pid, title: "Major Ready", body: "", source: .chat, status: .running, kind: .task, parentChatId: mainId, isMajorTask: true, createdAt: now.addingTimeInterval(10), updatedAt: now))
        let memberMerged = try database.insert(Chat(projectId: pid, title: "M1", body: "", source: .chat, status: .done, kind: .task, parentChatId: mainId, majorTaskId: majorReady.id!, createdAt: now, updatedAt: now))
        _ = try database.insert(Chat(projectId: pid, title: "M2", body: "", source: .chat, status: .done, closedAt: now, closeReason: .dropped, kind: .task, parentChatId: mainId, majorTaskId: majorReady.id!, createdAt: now, updatedAt: now))
        _ = try await database.writer.write { db in
            var run = Run(projectId: pid, taskId: memberMerged.id!, workflow: "delivery", status: .succeeded, startedAt: now, endedAt: now, mergedAt: now)
            try run.insert(db)
        }

        // Major task where all members are dropped (must NOT auto-finish!)
        let majorAllDropped = try database.insert(Chat(projectId: pid, title: "Major Dropped", body: "", source: .chat, status: .running, kind: .task, parentChatId: mainId, isMajorTask: true, createdAt: now.addingTimeInterval(10), updatedAt: now))
        _ = try database.insert(Chat(projectId: pid, title: "D1", body: "", source: .chat, status: .done, closedAt: now, closeReason: .dropped, kind: .task, parentChatId: mainId, majorTaskId: majorAllDropped.id!, createdAt: now, updatedAt: now))

        // Major task spec draft card to verify refreshSpecDrafts updates stage
        var draftTask = SpecDraftTask(key: "m1", title: "M1", brief: "")
        draftTask.taskId = memberMerged.id!
        draftTask.status = .incoming
        draftTask.stage = "idle"
        var draftInfo = SpecDraftInfo(
            version: 1, criteria: 1, review: SpecReviewStatus(reason: "test"), draftId: "d1",
            tasks: [draftTask]
        )
        draftInfo.majorTaskId = majorReady.id!
        let draftMsg = try database.insert(ChatMessage(projectId: pid, taskId: mainId, kind: .specDraft, text: draftInfo.json, title: "Major Ready", status: .started, createdAt: now))

        let report = TaskReport(chat: chat, now: now)
        report.check(now: now)

        // Cleared note was ignored -> fresh finished report was posted!
        let posted = try database.chatMessages(taskId: mainId).filter { $0.title == "task-report:\(task.id!):finished" }
        #expect(posted.count == 1)

        // majorReady auto-finished; majorAllDropped stayed unfinished!
        #expect(try database.task(id: majorReady.id!)?.isFinished == true)
        #expect(try database.task(id: majorAllDropped.id!)?.isFinished == false)

        // Spec draft card updated to finished stage!
        let refreshedDraft = try #require(try database.chatMessage(id: draftMsg.id!)?.specDraft)
        #expect(refreshedDraft.tasks?.first?.stage == ChatStage.finished.rawValue)
        #expect(runtime.loadedSessions.isEmpty)
    }

    // MARK: - 3. Fleet TaskSummaries & Machine Host (Zero Unloaded Sessions)

    @Test func fleetTaskSummariesPreservesOrderSkipsNonTasksAndLoadsZeroSessions() async throws {
        let root = DaemonTestPaths.shortDirectory("flt-sum")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let options = HostOptions(
            runsBackgroundLoops: false,
            providerMode: .claudeSignIn,
            skipsInitialEnvironmentCheck: true,
            remoteAccessShutdownGrace: .milliseconds(50)
        )
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options)
        let now = Date()

        let project = try host.database.openProject(at: root.appending(path: "repo"))
        let pid = try #require(project.id)
        let main = try host.database.insert(Chat(projectId: pid, title: "Commander", body: "", source: .chat, status: .incoming, kind: .chat, createdAt: now, updatedAt: now))
        let t1 = try host.database.insert(Chat(projectId: pid, title: "Alpha", body: "", source: .chat, status: .running, kind: .task, parentChatId: main.id!, createdAt: now, updatedAt: now))
        let t2 = try host.database.insert(Chat(projectId: pid, title: "Beta", body: "", source: .chat, status: .running, kind: .task, parentChatId: main.id!, createdAt: now, updatedAt: now))
        _ = try host.database.setFinished(taskId: t2.id!, at: now)
        _ = try host.database.createChatRequest(ChatRequest(projectId: pid, taskId: t1.id!, kind: .question, title: "Q", createdAt: now))
        let pilot = try host.database.insert(Agent(projectId: pid, role: AgentKind.pilot.rawValue, name: "Pilot", status: .idle, model: "sonnet", readOnly: true, taskId: t1.id!, createdAt: now, updatedAt: now))
        try Self.writeTranscript(Self.transcriptText(lines: 30), agentId: pilot.id!, paths: paths)

        // Request in reverse order + include main chat ID (must skip) + missing ID (must skip)
        let summaries = try await host.perform(ChatCommands.TaskSummaries(taskIds: [t2.id!, main.id!, 999_999, t1.id!]))
        #expect(summaries.map(\.taskId) == [t2.id!, t1.id!])
        #expect(summaries[0].stage == ChatStage.finished.rawValue)
        #expect(summaries[0].report == TaskReportState.finished.rawValue)
        #expect(summaries[1].stage == ChatStage.needsYou.rawValue)
        #expect(summaries[1].report == TaskReportState.needsYou.rawValue)
        #expect(host.runtime.loadedSessions.isEmpty)
        await host.stop()
    }

    // MARK: - 4. pauseAll / workingSessions / stopTask with 150 Archived Agents + 1 Active Loaded Agent

    @Test func pauseAllAndWorkingSessionsIgnoreUnloadedArchivedAgentsAndHandleActiveLoadedOnes() async throws {
        let h = try await DaemonHarness.make(mode: "slow")
        let project = try h.host.database.openProject(at: h.repo.root)
        let pid = try #require(project.id)
        let now = Date()

        // Create a task and 150 historical archived agents with transcripts on disk
        let task = try h.host.database.insert(Chat(projectId: pid, title: "Busy Task", body: "", source: .chat, status: .running, kind: .task, createdAt: now, updatedAt: now))
        let run = try await h.host.database.writer.write { db -> Run in
            var r = Run(projectId: pid, taskId: task.id!, workflow: "delivery", status: .running, startedAt: now, title: "Run")
            try r.insert(db)
            return r
        }
        let archivedIds: [Int64] = try await h.host.database.writer.write { db in
            var ids: [Int64] = []
            for i in 0..<150 {
                var worker = Agent(
                    projectId: pid, runId: run.id!, role: AgentKind.builder.rawValue, name: "Old Builder \(i)",
                    status: .stopped, model: "sonnet", archivedAt: now.addingTimeInterval(-Double(i * 60)), createdAt: now, updatedAt: now
                )
                try worker.insert(db)
                ids.append(worker.id!)
            }
            return ids
        }
        let transcript = Self.transcriptText(lines: 20)
        for id in archivedIds {
            try Self.writeTranscript(transcript, agentId: id, paths: h.paths)
        }

        // Before any active session is started, pauseAll & workingSessions load ZERO sessions
        #expect(try h.host.runtime.pauseAll(inProject: pid) == 0)
        #expect(h.host.chatSession.workingSessions(for: task).isEmpty)
        #expect(h.host.runtime.loadedSessions.isEmpty)

        // Start 1 real active worker session attached to the run
        let activeWorkerAgent = try h.host.database.insert(Agent(
            projectId: pid, runId: run.id!, role: AgentKind.builder.rawValue, name: "Live Builder",
            worktreePath: h.repo.root.path, status: .idle, model: "sonnet", readOnly: true, createdAt: now, updatedAt: now
        ))
        let activeSession = try #require(h.host.runtime.session(for: activeWorkerAgent))
        activeSession.send("SLOW-CHAT keep working")
        try await waitUntil(timeout: .seconds(10)) { activeSession.isRunning }

        // Only the 1 active session is loaded; all 150 historical agents remain unloaded!
        #expect(h.host.runtime.loadedSessions.count == 1)
        let working = h.host.chatSession.workingSessions(for: task)
        #expect(working.map(\.id) == [activeSession.id])
        #expect(h.host.runtime.loadedSessions.count == 1)

        // machineProject & runningAgents see the active worker without loading the 150 archived ones
        let machineProj = try #require(h.host.machineProject(project, diskBytes: 0))
        #expect(machineProj.workers.count == 1)
        #expect(h.host.runningAgents().map(\.id) == [activeSession.id])
        #expect(h.host.runtime.loadedSessions.count == 1)

        // pauseAll pauses the 1 active session and still does not load the 150 archived ones
        #expect(try h.host.runtime.pauseAll(inProject: pid) == 1)
        #expect(h.host.runtime.loadedSessions.count == 1)
        try await waitUntil(timeout: .seconds(10)) { !activeSession.isRunning && !activeSession.isQueued }
        #expect(h.host.chatSession.workingSessions(for: task).isEmpty)

        await h.cleanUp()
    }

    // MARK: - 5. ChatNotificationFeed Advancing Watermark Edge Cases

    @Test func notificationFeedHandlesOutOfOrderRunFinishesAndNullEndedAt() async throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/nf-ooo-\(UUID().uuidString)"))
        let pid = try #require(project.id)
        let chat = try database.insert(Chat(projectId: pid, title: "C", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        let tid = try #require(chat.id)

        let feed = ChatNotificationFeed(database: database)
        final class Inbox { var items: [ChatNotification] = [] }
        let inbox = Inbox()
        feed.onNew = { inbox.items += $0 }
        feed.start()
        defer { feed.stop() }

        // Start 3 runs AFTER feed started
        func insertRun(_ title: String) async throws -> Run {
            try await database.writer.write { db in
                var run = Run(projectId: pid, taskId: tid, workflow: "delivery", status: .running, startedAt: .now, title: title)
                try run.insert(db)
                return run
            }
        }
        let r1 = try await insertRun("Run 1")
        let r2 = try await insertRun("Run 2")
        let r3 = try await insertRun("Run 3")

        // Insert an unrelated message so watermark advances past r1/r2/r3 while all 3 are still running!
        _ = try database.insert(ChatMessage(projectId: pid, taskId: tid, kind: .user, text: "ping", createdAt: .now))
        try await Task.sleep(for: .milliseconds(50))
        #expect(inbox.items.isEmpty)

        // Mark r2 succeeded WITHOUT endedAt first -> must NOT notify yet!
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE run SET status = ? WHERE id = ?", arguments: [RunStatus.succeeded.rawValue, r2.id!])
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(inbox.items.isEmpty)

        // Finish r3 first (out of order!)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE run SET status = ?, endedAt = ? WHERE id = ?", arguments: [RunStatus.failed.rawValue, Date(), r3.id!])
        }
        try await waitUntil { inbox.items.count == 1 }
        #expect(inbox.items.last?.title == "Run 3")
        #expect(inbox.items.last?.body == "Run failed")

        // Now populate endedAt on r2 -> MUST notify!
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE run SET endedAt = ? WHERE id = ?", arguments: [Date(), r2.id!])
        }
        try await waitUntil { inbox.items.count == 2 }
        #expect(inbox.items.last?.title == "Run 2")
        #expect(inbox.items.last?.body == "Run succeeded")

        // Finally finish r1 (lowest ID, finished last!)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE run SET status = ?, endedAt = ? WHERE id = ?", arguments: [RunStatus.cancelled.rawValue, Date(), r1.id!])
        }
        try await waitUntil { inbox.items.count == 3 }
        #expect(inbox.items.last?.title == "Run 1")
        #expect(inbox.items.last?.body == "Run cancelled")

        // Trigger additional DB writes -> zero duplicates!
        _ = try database.insert(ChatMessage(projectId: pid, taskId: tid, kind: .user, text: "after", createdAt: .now))
        try await Task.sleep(for: .milliseconds(50))
        #expect(inbox.items.count == 3)
        #expect(Set(inbox.items.map(\.dedupeKey)).count == 3)
    }

    @Test func notificationFeedPreservesUnannouncedReplyAcrossPauseAndRebaselineWithoutDoubles() async throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/nf-re-\(UUID().uuidString)"))
        let pid = try #require(project.id)
        let c1 = try database.insert(Chat(projectId: pid, title: "C1", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        let c2 = try database.insert(Chat(projectId: pid, title: "C2", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))

        let feed = ChatNotificationFeed(database: database)
        final class Inbox { var items: [ChatNotification] = [] }
        let inbox = Inbox()
        feed.onNew = { inbox.items += $0 }
        feed.start()
        defer { feed.stop() }

        // Chat 1 receives a reply AND chatTurnEnded while live (announced immediately)
        _ = try database.insert(ChatMessage(projectId: pid, taskId: c1.id!, kind: .user, text: "Q1", createdAt: .now))
        _ = try database.insert(ChatMessage(projectId: pid, taskId: c1.id!, kind: .agent, text: "A1", createdAt: .now))
        feed.chatTurnEnded(taskId: c1.id!)
        #expect(inbox.items.map(\.body) == ["A1"])

        // Chat 2 receives a reply while live, observation advances watermark, BUT chatTurnEnded NEVER arrives before pause!
        _ = try database.insert(ChatMessage(projectId: pid, taskId: c2.id!, kind: .user, text: "Q2", createdAt: .now))
        _ = try database.insert(ChatMessage(projectId: pid, taskId: c2.id!, kind: .agent, text: "A2 before disconnect", createdAt: .now))
        try await Task.sleep(for: .milliseconds(50))
        #expect(inbox.items.map(\.body) == ["A1"])

        // Connection drops & reconnects -> rebaseline MUST announce A2 and MUST NOT re-announce A1!
        feed.pause()
        feed.rebaseline(announcing: true)
        #expect(inbox.items.map(\.body) == ["A1", "A2 before disconnect"])

        // New permission card after reconnect still notifies!
        _ = try database.insert(ChatMessage(projectId: pid, taskId: c1.id!, kind: .permission, text: "git push", title: "Builder", createdAt: .now))
        try await waitUntil { inbox.items.count == 3 }
        #expect(inbox.items.last?.event == .permissionCard)
    }

    @Test func notificationFeedRapidBurstOfFiftyWritesHasExactParity() async throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/nf-burst-\(UUID().uuidString)"))
        let pid = try #require(project.id)
        let chat = try database.insert(Chat(projectId: pid, title: "Burst", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        let tid = try #require(chat.id)

        let feed = ChatNotificationFeed(database: database)
        final class Inbox { var items: [ChatNotification] = [] }
        let inbox = Inbox()
        feed.onNew = { inbox.items += $0 }
        feed.start()
        defer { feed.stop() }

        var expectedPermAndProp = 0
        var expectedRuns = 0
        var runIds: [Int64] = []

        for i in 0..<50 {
            switch i % 5 {
            case 0:
                _ = try database.insert(ChatMessage(projectId: pid, taskId: tid, kind: .permission, text: "perm \(i)", title: "Builder", createdAt: .now))
                expectedPermAndProp += 1
            case 1:
                _ = try database.insert(ChatMessage(projectId: pid, taskId: tid, kind: .proposal, text: "prop \(i)", title: "Plan \(i)", status: .open, createdAt: .now))
                expectedPermAndProp += 1
            case 2:
                let id = try await database.writer.write { db -> Int64 in
                    var r = Run(projectId: pid, taskId: tid, workflow: "delivery", status: .running, startedAt: .now, title: "R\(i)")
                    try r.insert(db)
                    return r.id!
                }
                runIds.append(id)
            case 3:
                if let finishId = runIds.first {
                    runIds.removeFirst()
                    try await database.writer.write { db in
                        try db.execute(sql: "UPDATE run SET status = ?, endedAt = ? WHERE id = ?", arguments: [RunStatus.succeeded.rawValue, Date(), finishId])
                    }
                    expectedRuns += 1
                }
            default:
                _ = try database.insert(ChatMessage(projectId: pid, taskId: tid, kind: .user, text: "chat \(i)", createdAt: .now))
            }
        }
        // Finish any remaining active runs in reverse order
        for finishId in runIds.reversed() {
            try await database.writer.write { db in
                try db.execute(sql: "UPDATE run SET status = ?, endedAt = ? WHERE id = ?", arguments: [RunStatus.failed.rawValue, Date(), finishId])
            }
            expectedRuns += 1
        }

        let expectedTotal = expectedPermAndProp + expectedRuns
        try await waitUntil(timeout: .seconds(10)) { inbox.items.count == expectedTotal }
        try await Task.sleep(for: .milliseconds(100))
        #expect(inbox.items.count == expectedTotal)
        #expect(Set(inbox.items.map(\.dedupeKey)).count == expectedTotal)
    }

    // MARK: - 6. Reproducible Release (-O) Benchmarks (opt-in via SATURN_RUN_BENCHMARKS=1)

    @Test func benchmarkAllScenarios() async throws {
        guard ProcessInfo.processInfo.environment["SATURN_RUN_BENCHMARKS"] == "1" else { return }

        // 1. Huge account TaskReport.check()
        do {
            let root = DaemonTestPaths.shortDirectory("b1")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = AppPaths(root: root)
            let counter = SQLCounter()
            let database = try Self.makeDatabase(at: paths.database, counter: counter)
            let runtime = AgentRuntime(database: database, paths: paths, secrets: InMemorySecretStore(), providerMode: .claudeSignIn)
            let driver = AgentRunDriver(runtime: runtime)
            let engine = RunEngine(database: database, driver: driver)
            let chat = ChatSession(runtime: runtime, engine: engine, driver: driver)
            chat.taskReport.debounce = Duration.seconds(3600)

            let transcript150 = Self.transcriptText(lines: 150)
            let now = Date()
            let ownerAgentIds: [Int64] = try await database.writer.write { db in
                var ids: [Int64] = []
                for p in 0..<3 {
                    var project = Project(name: "Proj\(p)", path: root.appending(path: "proj-\(p)").path, isOpen: true, createdAt: now, lastOpenedAt: now)
                    try project.insert(db)
                    let projectId = project.id!
                    var mainChat = Chat(projectId: projectId, title: "Commander", body: "", source: .chat, status: .incoming, kind: .chat, createdAt: now, updatedAt: now)
                    try mainChat.insert(db)
                    let mainId = mainChat.id!
                    for m in 0..<500 {
                        let kind: ChatMessageKind = m % 10 == 0 ? .note : (m % 2 == 0 ? .user : .agent)
                        var msg = ChatMessage(
                            projectId: projectId, taskId: mainId, kind: kind,
                            text: "History message \(m) in project \(p) with realistic text payload",
                            title: kind == .note ? "Note \(m)" : nil,
                            createdAt: now.addingTimeInterval(Double(-500 + m))
                        )
                        try msg.insert(db)
                    }
                    for t in 0..<35 {
                        var task = Chat(
                            projectId: projectId, title: "Task \(p)-\(t)", body: "Do work", source: .chat, status: .running,
                            kind: .task, parentChatId: mainId, createdAt: now.addingTimeInterval(-3600), updatedAt: now
                        )
                        try task.insert(db)
                        var run = Run(
                            projectId: projectId, taskId: task.id!, workflow: "delivery", currentStep: "build",
                            status: t % 5 == 0 ? .succeeded : .running, startedAt: now.addingTimeInterval(-1200),
                            endedAt: t % 5 == 0 ? now.addingTimeInterval(-600) : nil, title: task.title
                        )
                        try run.insert(db)
                        var owner = Agent(
                            projectId: projectId, role: AgentKind.pilot.rawValue, name: "Pilot \(t)", status: .idle,
                            model: "sonnet", readOnly: true, taskId: task.id!, createdAt: now, updatedAt: now
                        )
                        try owner.insert(db)
                        ids.append(owner.id!)
                    }
                }
                return ids
            }
            for id in ownerAgentIds { try Self.writeTranscript(transcript150, agentId: id, paths: paths) }

            let report = TaskReport(chat: chat, now: now)
            let clock = ContinuousClock()
            counter.start()
            let coldDuration = clock.measure { report.check(now: now) }
            let coldSQL = counter.stop()
            let coldLoaded = runtime.loadedSessions.count

            let warmIterations = 20
            counter.start()
            let warmDuration = clock.measure {
                for _ in 0..<warmIterations { report.check(now: now) }
            }
            let warmSQL = counter.stop() / warmIterations
            print(String(format: "BENCH_1_TASK_REPORT cold_ms=%.3f warm_ms=%.3f cold_sql=%d warm_sql=%d loaded_sessions=%d",
                         Self.ms(coldDuration), Self.ms(warmDuration) / Double(warmIterations), coldSQL, warmSQL, coldLoaded))
        }

        // 2. FleetCommandHandlers / SaturnHost+Machine (50 open tasks, 90 KB transcript/pilot)
        do {
            let root = DaemonTestPaths.shortDirectory("b2")
            defer { try? FileManager.default.removeItem(at: root) }
            let paths = AppPaths(root: root)
            let transcript90K = Self.transcriptText(targetBytes: 90_000)
            let now = Date()
            let options = HostOptions(runsBackgroundLoops: false, providerMode: .claudeSignIn, skipsInitialEnvironmentCheck: true, remoteAccessShutdownGrace: .milliseconds(50))
            let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options)

            let (projectId, taskIds, ownerIds): (Int64, [Int64], [Int64]) = try await host.database.writer.write { db in
                var project = Project(name: "BigProj", path: root.appending(path: "bigproj").path, isOpen: true, createdAt: now, lastOpenedAt: now)
                try project.insert(db)
                let pid = project.id!
                var mainChat = Chat(projectId: pid, title: "Commander", body: "", source: .chat, status: .incoming, kind: .chat, createdAt: now, updatedAt: now)
                try mainChat.insert(db)
                var tIds: [Int64] = []
                var oIds: [Int64] = []
                for t in 0..<50 {
                    var task = Chat(projectId: pid, title: "Open Task \(t)", body: "Work", source: .chat, status: .running, kind: .task, parentChatId: mainChat.id!, createdAt: now.addingTimeInterval(-1000), updatedAt: now)
                    try task.insert(db)
                    tIds.append(task.id!)
                    var run = Run(projectId: pid, taskId: task.id!, workflow: "delivery", currentStep: "build", status: .running, startedAt: now.addingTimeInterval(-500), title: task.title)
                    try run.insert(db)
                    var owner = Agent(projectId: pid, role: AgentKind.pilot.rawValue, name: "Pilot \(t)", status: .idle, model: "sonnet", readOnly: true, taskId: task.id!, createdAt: now, updatedAt: now)
                    try owner.insert(db)
                    oIds.append(owner.id!)
                }
                return (pid, tIds, oIds)
            }
            for id in ownerIds { try Self.writeTranscript(transcript90K, agentId: id, paths: paths) }

            let clock = ContinuousClock()
            let fleetCold = try await clock.measure {
                let summaries = try await host.perform(ChatCommands.TaskSummaries(taskIds: taskIds))
                #expect(summaries.count == 50)
            }
            let fleetLoaded = host.runtime.loadedSessions.count
            let warmIters = 10
            let fleetWarm = try await clock.measure {
                for _ in 0..<warmIters { _ = try await host.perform(ChatCommands.TaskSummaries(taskIds: taskIds)) }
            }
            let project = try #require(try host.database.project(id: projectId))
            let machineCold = clock.measure {
                _ = host.machineProject(project, diskBytes: 1000)
                _ = host.runningAgents()
            }
            let machineLoaded = host.runtime.loadedSessions.count
            let machineWarm = clock.measure {
                for _ in 0..<warmIters {
                    _ = host.machineProject(project, diskBytes: 1000)
                    _ = host.runningAgents()
                }
            }
            await host.stop()
            print(String(format: "BENCH_2_FLEET cold_ms=%.3f warm_ms=%.3f loaded_sessions=%d",
                         Self.ms(fleetCold), Self.ms(fleetWarm) / Double(warmIters), fleetLoaded))
            print(String(format: "BENCH_2_MACHINE cold_ms=%.3f warm_ms=%.3f loaded_sessions=%d",
                         Self.ms(machineCold), Self.ms(machineWarm) / Double(warmIters), machineLoaded))
        }
    }
}
