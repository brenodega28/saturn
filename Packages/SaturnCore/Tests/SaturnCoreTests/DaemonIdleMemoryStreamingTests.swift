import Darwin
import Foundation
import GRDB
import Synchronization
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct DaemonIdleMemoryStreamingTests {
    private nonisolated static func openFDCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
    }

    private nonisolated static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000.0 + Double(duration.components.attoseconds) / 1e15
    }

    @Test func hugeAccountIdlePublishDoesZeroSQLAndLoadsZeroTranscripts() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-idle-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let db = try AppDatabase.open(at: paths.database)

        let now = Date()
        let old = now.addingTimeInterval(-3600)
        let projectIDs: [Int64] = try (0..<15).map { p in
            let repoDir = root.appending(path: "repo-\(p)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
            return try db.openProject(at: repoDir).id!
        }

        let resumableStatuses: [AgentStatus] = [.paused, .interrupted, .stopped, .failed]
        let (archivedIDs, resumableIDs, failedWithSetupID, idleIDs) = try await db.writer.write { db -> ([Int64], [Int64], Int64, [Int64]) in
            var archived: [Int64] = []
            var resumable: [Int64] = []
            var idle: [Int64] = []
            var setupFailedID: Int64 = -1
            for i in 0..<150 {
                let projectId = projectIDs[i % projectIDs.count]
                let isArchived = i < 120
                let isResumable = i >= 120 && i < 130
                let status: AgentStatus = isArchived ? .stopped : (isResumable ? resumableStatuses[(i - 120) % resumableStatuses.count] : .idle)
                var agent = Agent(
                    projectId: projectId, role: AgentKind.builder.rawValue, name: "Builder \(i)",
                    status: status, archivedAt: isArchived ? old : nil, createdAt: old, updatedAt: old
                )
                try agent.insert(db)
                if isArchived {
                    archived.append(agent.id!)
                } else if isResumable {
                    resumable.append(agent.id!)
                    if status == .failed && setupFailedID == -1 { setupFailedID = agent.id! }
                } else {
                    idle.append(agent.id!)
                }
            }
            return (archived, resumable, setupFailedID, idle)
        }

        // Write transcripts for archived agents and a failed SetupRecord for the unloaded failed agent
        let sampleTranscript = Data((#"{"type":"system","subtype":"init","session_id":"s-1","model":"sonnet","cwd":"/repo"}"# + "\n").utf8)
        for id in archivedIDs.prefix(20) {
            let url = paths.transcript(id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sampleTranscript.write(to: url)
        }
        let setupRecord = SetupRecord(status: .failed, startedAt: old, endedAt: old, exitCode: 1, tail: "npm ERR!")
        let setupDir = paths.agentDirectory(failedWithSetupID)
        try FileManager.default.createDirectory(at: setupDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(setupRecord).write(to: setupDir.appending(path: SetupRecord.recordFileName))
        try (db.writer as? DatabasePool)?.close()

        let host = try await SaturnHost.start(
            paths: paths,
            secrets: InMemorySecretStore(),
            options: HostOptions(listens: false, runsBackgroundLoops: false, skipsInitialEnvironmentCheck: true)
        )
        defer { Task { await host.stop() } }

        // 1. Launch + initial publishLive() must NOT instantiate any AgentSessions
        #expect(host.runtime.loadedSessions.isEmpty)
        for id in resumableIDs {
            #expect(host.live.agent(id).canResume == true)
        }
        #expect(host.live.agent(failedWithSetupID).setupFailed == true)
        for id in archivedIDs {
            #expect(host.live.agents[id] == nil)
            #expect(host.live.agent(id).canResume == false)
        }
        for id in idleIDs {
            #expect(host.live.agents[id] == nil)
        }

        // 2. Attach SQL tracer to all reader & writer connections and run 100 idle ticks -> 0 SQL queries!
        let sqlCount = Mutex(0)
        if let pool = host.database.writer as? DatabasePool {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<5 {
                    group.addTask {
                        try? await pool.read { db in
                            db.trace { _ in sqlCount.withLock { $0 += 1 } }
                            Thread.sleep(forTimeInterval: 0.03)
                        }
                    }
                }
            }
            try? await pool.write { db in
                db.trace { _ in sqlCount.withLock { $0 += 1 } }
            }
        }
        sqlCount.withLock { $0 = 0 }
        for _ in 0..<100 {
            host.tickLive()
        }
        #expect(sqlCount.withLock { $0 } == 0)
        #expect(host.runtime.loadedSessions.isEmpty)

        // 3. reportStalledWorkers() and runningAgents() must NOT load unloaded sessions
        host.reportStalledWorkers(now: now)
        #expect(host.runningAgents().isEmpty)
        #expect(host.runtime.loadedSessions.isEmpty)

        // 4. DB mutation invalidates the cache immediately on next publishLive()
        let newlyPaused = idleIDs[0]
        try await host.database.writer.write { db in
            try db.execute(sql: "UPDATE agent SET status = ? WHERE id = ?", arguments: [AgentStatus.paused.rawValue, newlyPaused])
        }
        host.publishLive()
        #expect(host.live.agent(newlyPaused).canResume == true)

        // Archiving removes from live.agents
        try await host.database.writer.write { db in
            try db.execute(sql: "UPDATE agent SET status = ?, archivedAt = ? WHERE id = ?", arguments: [AgentStatus.stopped.rawValue, now, newlyPaused])
        }
        host.publishLive()
        #expect(host.live.agent(newlyPaused).canResume == false)
        #expect(host.live.agents[newlyPaused] == nil)

        // Closing a project removes its resumable agents from live.agents
        let closedProject = projectIDs[0]
        try host.database.closeProject(id: closedProject)
        host.publishLive()
        let closedProjectResumable = try host.database.agents(inProject: closedProject).filter { resumableIDs.contains($0.id ?? -1) }
        for agent in closedProjectResumable {
            #expect(host.live.agent(agent.id).canResume == false)
        }

        // 5. IdleCleanupScheduler.dueSessions only loads due agents, never archived ones, and never parses transcripts
        var dueCount = 0
        for pid in projectIDs {
            dueCount += host.idleCleanup.dueSessions(in: pid, minutes: 30, now: now).count
        }
        #expect(dueCount == idleIDs.count - 1) // newlyPaused was archived above
        #expect(host.runtime.loadedSessions.count == dueCount)
        #expect(host.runtime.loadedSessions.allSatisfy { !$0.isTranscriptLoaded })

        await host.stop()
    }

    @Test func lazyTranscriptLoadsOnDemandAndArchiveEvictsSession() async throws {
        let h = try await AgentHarness.make()
        defer { h.cleanUp() }
        let now = Date()
        let agent = try h.database.insert(Agent(
            projectId: h.project.id!, role: AgentKind.builder.rawValue, name: "Lazy Dev",
            status: .paused, createdAt: now, updatedAt: now
        ))
        let transcriptURL = h.runtime.paths.transcript(agent.id!)
        try FileManager.default.createDirectory(at: transcriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = [
            #"{"type":"system","subtype":"init","session_id":"s-lazy","model":"sonnet","cwd":"/repo"}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hello lazy"}],"usage":{"input_tokens":12000,"cache_read_input_tokens":5000}}}"#,
        ]
        try (lines.joined(separator: "\n") + "\n").write(to: transcriptURL, atomically: true, encoding: .utf8)

        let session = try #require(h.runtime.session(for: agent))
        #expect(!session.isTranscriptLoaded)
        #expect(session.canResume == true)
        #expect(!session.isTranscriptLoaded)

        // Accessing transcript lazily loads from disk and populates lastContextTokens
        #expect(session.transcript.session?.sessionID == "s-lazy")
        #expect(session.isTranscriptLoaded)
        #expect(session.lastContextTokens == 17_000)

        // Archiving makes canResume == false, releases transcript, and evicts from runtime.loadedSessions
        session.archive(detail: "Done", at: now)
        #expect(session.agent.archivedAt != nil)
        #expect(session.canResume == false)
        #expect(!session.isTranscriptLoaded)
        #expect(h.runtime.loadedSessions.isEmpty)
        // Re-reading transcript transparently reloads from disk including the archive notice
        let hasArchiveNotice = session.transcript.entries.contains { entry in
            if case .notice(.stopped, let detail) = entry.content { return detail == "Done" }
            return false
        }
        #expect(hasArchiveNotice)
    }

    @Test func liveStateQuantizesOutputDateAndDeduplicatesAgyModels() throws {
        let base = Date(timeIntervalSinceReferenceDate: 1_000_000.0)
        // 25 ticks at 200ms over 5 seconds -> at most 3 distinct 2-second buckets (0s, 2s, 4s)
        let buckets = Set((0..<25).compactMap { tick in
            SaturnHost.quantizedOutputDate(base.addingTimeInterval(Double(tick) * 0.2))
        })
        #expect(buckets.count == 3)
        #expect(SaturnHost.quantizedOutputDate(nil) == nil)

        // DaemonEnvironment deduplicates agyModels on wire while round-tripping both fields
        let models = (0..<8).map {
            ModelOption(id: "agy-model-\($0)", title: "Model \($0)", detail: "Description \($0)", providerID: "antigravity")
        }
        let report = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.1"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "2.1.309"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true),
            agy: .found(path: URL(fileURLWithPath: "/usr/local/bin/agy"), version: "1.0.0"),
            agyModels: models,
            agyStatus: .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 8, problem: nil)
        )
        var env = DaemonEnvironment(agyModels: models, providerReady: true)
        env.report = report

        let encoded = try ProtocolMessage.encoder.encode(env)
        let jsonString = String(decoding: encoded, as: UTF8.self)
        // "agy-model-0" should appear only ONCE (in environment.agyModels, not duplicated inside environment.report)
        let occurrences = jsonString.components(separatedBy: "agy-model-0").count - 1
        #expect(occurrences == 1)

        let decoded = try ProtocolMessage.decoder.decode(DaemonEnvironment.self, from: encoded)
        #expect(decoded.agyModels == models)
        #expect(decoded.report?.agyModels == models)
        #expect(decoded == env)
    }

    @Test func transcriptExtendStreams50kDeltasInLinearTime() {
        var transcript = Transcript()
        transcript.apply(.messageStarted)
        transcript.apply(.thinkingStarted(index: 0))
        for _ in 0..<1_000 {
            transcript.apply(.thinkingDelta(index: 0, text: "th"))
        }
        transcript.apply(.thinkingTokens(42))
        if case .thinking(let liveBlock) = transcript.liveEntry?.content {
            #expect(liveBlock.text.count == 2_000)
            #expect(liveBlock.estimatedTokens == 42)
            #expect(!liveBlock.isFinished)
        } else {
            Issue.record("Expected live thinking block")
        }
        transcript.apply(.blockStopped(index: 0))

        let start = ContinuousClock.now
        for _ in 0..<50_000 {
            transcript.apply(.assistantTextDelta(index: 1, text: "abcd"))
        }
        let elapsed = ContinuousClock.now - start
        if case .assistant(let liveText) = transcript.liveEntry?.content {
            #expect(liveText.count == 200_000)
        } else {
            Issue.record("Expected live assistant text")
        }
        // entries mid-stream also reflects buffered text
        if case .assistant(let entryText) = transcript.entries[1].content {
            #expect(entryText.count == 200_000)
        } else {
            Issue.record("Expected assistant entry mid-stream")
        }
        transcript.apply(.blockStopped(index: 1))
        #expect(transcript.liveEntry == nil)
        if case .assistant(let settledText) = transcript.entries[1].content {
            #expect(settledText.count == 200_000)
        } else {
            Issue.record("Expected settled assistant entry")
        }
        #expect(Self.ms(elapsed) < 500)
    }

    @Test func transcriptLogPersistentHandleAppendsFastWithoutLeakingFDs() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "saturn-log-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "transcript.jsonl")

        do {
            let log = TranscriptLog(url: url)
            for i in 0..<5_000 {
                log.append(#"{"i":\#(i)}"#)
            }
            #expect(log.isOpen)
            #expect(log.readLines().count == 5_000)
            log.close()
            #expect(!log.isOpen)

            // File deleted externally after close -> next append recreates cleanly
            try FileManager.default.removeItem(at: url)
            log.append(#"{"recreated":true}"#)
            #expect(log.isOpen)
            #expect(log.readLines() == [#"{"recreated":true}"#])
        }

        // Opening and deallocating 100 logs must not leak file descriptors
        let fdsBefore = Self.openFDCount()
        for idx in 0..<100 {
            let log = TranscriptLog(url: dir.appending(path: "leak-\(idx).jsonl"))
            log.append(#"{"idx":\#(idx)}"#)
            #expect(log.isOpen)
        }
        #expect(Self.openFDCount() <= fdsBefore + 4)
    }

    @Test func toolLogAndActivityFeedCapMemoryAndEvictFinishedWorkers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-feed-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let db = try AppDatabase.open(at: paths.database)
        let repoDir = root.appending(path: "repo", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
        let project = try db.openProject(at: repoDir)
        let start = ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z")!

        // 1. Unit check: ToolLog drops 20 KB tool results and 10 KB Write content while preserving summary/classification
        let bigBody = String(repeating: "X", count: 20_000)
        let bigCode = String(repeating: "Y", count: 10_000)
        var toolLog = ToolLog()
        toolLog.append(#"{"type":"assistant","timestamp":"2026-12-10T10:00:01.250Z","message":{"content":[{"type":"tool_use","id":"w1","name":"Write","input":{"file_path":"/repo/Sources/Big.swift","content":"\#(bigCode)"}}]}}"#)
        toolLog.append(#"{"type":"user","timestamp":"2026-12-10T10:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"w1","content":"\#(bigBody)","is_error":false}]}}"#)
        toolLog.append(#"{"event":"step_update","timestamp":"2026-12-10T10:00:03Z","step_update":{"step_type":"tool","step_index":2,"state":"DONE","tool_info":{"name":"run_command","parameters":{"CommandLine":"swift test"}}}}"#)
        #expect(toolLog.tools.count == 2)
        #expect(toolLog.tools[0].isFinished)
        #expect(toolLog.tools[0].result == "")
        #expect(toolLog.tools[0].filePath == "/repo/Sources/Big.swift")
        #expect(toolLog.tools[0].input["content"] == nil)
        #expect(ActivityClassifier.action(for: toolLog.tools[0]) == .edited(files: ["/repo/Sources/Big.swift"]))
        #expect(toolLog.tools[1].isFinished)
        #expect(toolLog.tools[1].target(relativeTo: "/repo") == "swift test")

        // 2. Active workers -> finished workers evicts cursors/published/fingerprints
        let (task, workerIDs) = try await db.writer.write { db -> (Chat, [Int64]) in
            var task = Chat(projectId: project.id!, title: "Feature", body: "", source: .chat, status: .running, kind: .task, createdAt: start, updatedAt: start)
            try task.insert(db)
            var owner = Agent(projectId: project.id!, role: "pilot", name: "Pilot", status: .idle, taskId: task.id, createdAt: start, updatedAt: start)
            try owner.insert(db)
            var ids: [Int64] = []
            for w in 0..<5 {
                var worker = Agent(projectId: project.id!, role: "developer", name: "Dev \(w)", status: .working, spawnedById: owner.id, createdAt: start, updatedAt: start)
                try worker.insert(db)
                ids.append(worker.id!)
            }
            return (task, ids)
        }
        let linePair =
            #"{"type":"assistant","timestamp":"2026-12-10T10:00:05Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"/repo/a.swift","content":"\#(bigCode)"}}]}}"# + "\n" +
            #"{"type":"user","timestamp":"2026-12-10T10:00:06Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"\#(bigBody)","is_error":false}]}}"# + "\n"
        for id in workerIDs {
            let url = paths.transcript(id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(linePair.utf8).write(to: url)
        }

        let feed = TaskActivityFeed(database: db, paths: paths)
        let active = feed.changes(working: Set(workerIDs))
        #expect(active.count == 1)
        #expect(active[0].taskId == task.id)
        #expect(active[0].lines.count == 5)
        #expect(feed.cursorCount > 0)
        #expect(feed.cachedTaskCount == 1)

        // When workers finish, final settled update is emitted and cursors/caches are evicted
        let settled = feed.changes(working: [])
        #expect(settled.count == 1)
        #expect(settled[0].lines.allSatisfy { !$0.isRunning })
        #expect(feed.cursorCount == 0)
        #expect(feed.cachedTaskCount == 0)

        // 3. Browsing many idle tasks stays bounded by TaskActivityFeed.maxIdleTasks
        var idleTasks: [Int64] = []
        for idx in 0..<(TaskActivityFeed.maxIdleTasks + 8) {
            let chat = try db.insert(Chat(
                projectId: project.id!, title: "Idle \(idx)", body: "", source: .chat, status: .done, kind: .task, createdAt: start, updatedAt: start
            ))
            let agent = try db.insert(Agent(
                projectId: project.id!, role: "pilot", name: "Pilot \(idx)", status: .idle, taskId: chat.id, createdAt: start, updatedAt: start
            ))
            let url = paths.transcript(agent.id!)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(linePair.utf8).write(to: url)
            idleTasks.append(chat.id!)
        }
        for tid in idleTasks {
            _ = try feed.lines(taskId: tid, working: [])
        }
        #expect(feed.cachedTaskCount <= TaskActivityFeed.maxIdleTasks)
        #expect(feed.cursorCount <= TaskActivityFeed.maxIdleTasks)
    }
}
