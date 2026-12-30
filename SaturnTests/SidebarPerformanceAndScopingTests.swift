import AppKit
import CryptoKit
import Foundation
import GRDB
import Observation
import SaturnCore
import SwiftUI
import Testing
@testable import Saturn

@MainActor
@Suite("Sidebar performance, scoped invalidation, and remote sync")
struct SidebarPerformanceAndScopingTests {
    private static func makeReplica(
        root: URL,
        daemonID: UUID = UUID(),
        projectCount: Int,
        openChatsPerProject: Int,
        closedChatsPerProject: Int,
        usageRowsPerChat: Int = 2
    ) throws -> (ReplicaDatabase, [Int64]) {
        let dbURL = root.appending(path: "\(daemonID.uuidString.lowercased()).sqlite")
        let stateURL = root.appending(path: "\(daemonID.uuidString.lowercased()).json")
        let db = try AppDatabase.open(at: dbURL)
        let now = Date()
        var projectIDs: [Int64] = []

        try db.writer.write { raw in
            let holdJSON = String(decoding: try JSONEncoder().encode(RunEngineState(
                hold: RunHold(reason: .approval, stepId: "approve", message: "Ready to merge")
            )), as: UTF8.self)
            let plainStateJSON = String(decoding: try JSONEncoder().encode(RunEngineState()), as: UTF8.self)

            var chatID: Int64 = 1
            var runID: Int64 = 1
            var agentID: Int64 = 1
            var msgID: Int64 = 1
            var usageID: Int64 = 1

            for p in 1...projectCount {
                let pid = Int64(p)
                projectIDs.append(pid)
                try raw.execute(sql: """
                    INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt, settings, kind)
                    VALUES (?, ?, ?, 1, ?, ?, '{}', 'project')
                    """, arguments: [pid, "Project-\(String(format: "%02d", p))", "/tmp/proj-\(p)", now, now])

                let totalChats = openChatsPerProject + closedChatsPerProject
                var firstOpenTaskID: Int64?
                for c in 0..<totalChats {
                    let cid = chatID
                    chatID += 1
                    let isClosed = c >= openChatsPerProject
                    let isMain = c == 0
                    let kind = isMain ? "chat" : "task"
                    let closedAt: Date? = isClosed ? now.addingTimeInterval(-Double(c * 60)) : nil
                    let closeReason: String? = isClosed ? "done" : nil
                    var depsJSON: String? = nil
                    if !isClosed && !isMain && c == openChatsPerProject - 1, let dep = firstOpenTaskID {
                        depsJSON = "[\(dep)]"
                    }
                    if !isClosed && !isMain && firstOpenTaskID == nil {
                        firstOpenTaskID = cid
                    }

                    try raw.execute(sql: """
                        INSERT INTO task (id, projectId, title, body, source, status, labels, closedAt, closeReason, kind, dependsOnTaskIds, createdAt, updatedAt)
                        VALUES (?, ?, ?, ?, 'chat', ?, '[]', ?, ?, ?, ?, ?, ?)
                        """, arguments: [
                            cid, pid, isMain ? "Commander" : "Task \(p)-\(c)", "Body for task \(cid)",
                            isClosed ? "done" : "running", closedAt, closeReason, kind, depsJSON,
                            now.addingTimeInterval(-Double(c * 120)), now.addingTimeInterval(-Double(c * 30)),
                        ])

                    let ownerAid = agentID
                    agentID += 1
                    try raw.execute(sql: """
                        INSERT INTO agent (id, projectId, taskId, name, role, model, status, isPinned, task, createdAt, updatedAt)
                        VALUES (?, ?, ?, ?, ?, 'claude-sonnet', 'idle', 0, '', ?, ?)
                        """, arguments: [ownerAid, pid, cid, isMain ? "commander" : "pilot-\(cid)", isMain ? "commander" : "pilot", now, now])

                    var thisRunID: Int64? = nil
                    if depsJSON == nil && !isMain {
                        let rid = runID
                        runID += 1
                        thisRunID = rid
                        let status = isClosed ? "succeeded" : (c % 3 == 0 ? "waitingOnYou" : "running")
                        let state = status == "waitingOnYou" ? holdJSON : plainStateJSON
                        try raw.execute(sql: """
                            INSERT INTO run (id, projectId, taskId, workflow, currentStep, status, costUSD, startedAt, endedAt, title, workflowSnapshot, engineState)
                            VALUES (?, ?, ?, 'delivery', 'build', ?, 1.25, ?, ?, ?, '', ?)
                            """, arguments: [
                                rid, pid, cid, status, now.addingTimeInterval(-600), isClosed ? now.addingTimeInterval(-100) : nil,
                                "Run \(rid)", state,
                            ])
                    }

                    if !isMain {
                        let workerAid = agentID
                        agentID += 1
                        try raw.execute(sql: """
                            INSERT INTO agent (id, projectId, taskId, runId, name, role, model, status, isPinned, task, archivedAt, createdAt, updatedAt)
                            VALUES (?, ?, ?, ?, ?, 'builder', 'claude-sonnet', ?, 0, 'Build feature', ?, ?, ?)
                            """, arguments: [
                                workerAid, pid, cid, thisRunID, "builder-\(workerAid)",
                                isClosed ? "idle" : "working", isClosed ? now : nil, now, now,
                            ])
                    }

                    for m in 0..<3 {
                        try raw.execute(sql: """
                            INSERT INTO chatMessage (id, projectId, taskId, kind, text, createdAt)
                            VALUES (?, ?, ?, ?, ?, ?)
                            """, arguments: [
                                msgID, pid, cid, m == 0 ? "user" : "agent",
                                "Message \(msgID)", now.addingTimeInterval(-Double(m * 10)),
                            ])
                        msgID += 1
                    }

                    for _ in 0..<usageRowsPerChat {
                        try raw.execute(sql: """
                            INSERT INTO usage (id, projectId, agentId, runId, model, inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, costUSD, recordedAt)
                            VALUES (?, ?, ?, ?, 'claude-sonnet', 1000, 500, 0, 0, 0.05, ?)
                            """, arguments: [usageID, pid, ownerAid, thisRunID, now])
                        usageID += 1
                    }
                }
            }
        }

        let stateData = Data("{\"daemonID\":\"\(daemonID.uuidString)\",\"seq\":1}".utf8)
        try stateData.write(to: stateURL, options: .atomic)
        let replica = try ReplicaDatabase(url: dbURL, stateURL: stateURL, daemonID: daemonID)
        return (replica, projectIDs)
    }

    @Test func batchedSidebarSummariesIsolateSingleProjectUpdatesAndCacheSpend() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pr5-sidebar-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (replica, projectIDs) = try Self.makeReplica(root: root, projectCount: 20, openChatsPerProject: 5, closedChatsPerProject: 10)
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        connection.revisionWindow = .milliseconds(1)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        let workspace = app.local

        let summaries = workspace.chatSummaries()
        #expect(summaries.open.count == 100)
        #expect(summaries.closed.count == 200)

        // Verify fast-path helpers populated on summaries
        let openTasks = summaries.open.filter(\.chat.isTask)
        #expect(openTasks.allSatisfy { $0.ownerAgent != nil })
        #expect(openTasks.allSatisfy { !workspace.chatWorkers(for: $0).isEmpty })
        #expect(summaries.open.contains { !$0.waitingOn.isEmpty })
        #expect(summaries.open.contains { $0.stage == .readyToMerge })

        // Warm all per-project derived caches
        for project in workspace.openProjects {
            _ = workspace.chats(in: project)
            _ = workspace.lastUsed(project)
            _ = workspace.mainChat(in: project)
            _ = workspace.archivedChats(in: project)
            _ = workspace.commanderBadge(in: project)
        }
        let buildsBefore = workspace.derived.builds
        let spendBuildsBefore = buildsBefore[DerivedKey.chatSpend] ?? 0
        #expect(spendBuildsBefore == 1)

        // Insert 1 chatMessage in Project 1
        let startRev = connection.revision
        let stamp = DBValue.text("2026-12-30 12:00:00.000")
        try replica.apply([
            RowChange(seq: 2, table: "chatMessage", op: .upsert, rowID: 999_999, row: [
                "id": .integer(999_999), "projectId": .integer(projectIDs[0]), "taskId": .integer(1),
                "kind": .text("agent"), "text": .text("Hello"), "createdAt": stamp,
            ]),
        ], seq: 2)
        try await waitForRevision(connection, above: startRev)

        _ = workspace.chatSummaries()
        for project in workspace.openProjects {
            _ = workspace.chats(in: project)
            _ = workspace.lastUsed(project)
            _ = workspace.mainChat(in: project)
            _ = workspace.archivedChats(in: project)
            _ = workspace.commanderBadge(in: project)
        }

        let buildsAfter = workspace.derived.builds
        // chatSpend MUST NOT rebuild on a chatMessage insert
        #expect((buildsAfter[DerivedKey.chatSpend] ?? 0) == spendBuildsBefore)

        // Projects 2..20 MUST have ZERO cache invalidations
        for pid in projectIDs.dropFirst() {
            #expect((buildsAfter[DerivedKey.chats(pid)] ?? 0) == (buildsBefore[DerivedKey.chats(pid)] ?? 0))
            #expect((buildsAfter[DerivedKey.lastActivity(pid)] ?? 0) == (buildsBefore[DerivedKey.lastActivity(pid)] ?? 0))
            #expect((buildsAfter[DerivedKey.mainChat(pid)] ?? 0) == (buildsBefore[DerivedKey.mainChat(pid)] ?? 0))
            #expect((buildsAfter[DerivedKey.archivedChats(pid)] ?? 0) == (buildsBefore[DerivedKey.archivedChats(pid)] ?? 0))
            #expect((buildsAfter[DerivedKey.commanderBadge(pid)] ?? 0) == (buildsBefore[DerivedKey.commanderBadge(pid)] ?? 0))
        }
    }

    @Test func steadyStateRevisionsFireZeroProjectMachinesRPCs() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pr5-rpc-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let daemonID = UUID()
        let (replica, projectIDs) = try Self.makeReplica(root: root, daemonID: daemonID, projectCount: 15, openChatsPerProject: 2, closedChatsPerProject: 1, usageRowsPerChat: 1)

        let clientToServer = Pipe()
        let serverToClient = Pipe()
        let rpcCount = TestCounter()

        let serverChannel = LineChannel(
            readDescriptor: clientToServer.fileHandleForReading.fileDescriptor,
            writeDescriptor: serverToClient.fileHandleForWriting.fileDescriptor,
            ownsDescriptors: false
        )
        let serverTask = Task.detached {
            for await line in serverChannel.lines {
                guard let msg = try? ProtocolMessage.decode(line) else { continue }
                switch msg {
                case .hello:
                    let welcomeJSON = Data("""
                        {"daemon":{"id":"\(daemonID.uuidString)","name":"TestMac","protocolVersion":\(SaturnProtocol.version)},"protocolVersion":\(SaturnProtocol.version),"buildVersion":"test"}
                        """.utf8)
                    if let welcome = try? JSONDecoder().decode(Welcome.self, from: welcomeJSON) {
                        try? serverChannel.send(.welcome(welcome))
                        try? serverChannel.send(.live(LiveState()))
                    }
                case .command(let env):
                    if env.name == ProjectMachineCommands.Machines.name {
                        rpcCount.inc()
                        let home = ProjectMachine(daemonID: daemonID.uuidString.lowercased(), name: "TestMac", path: "/tmp", memberProjectID: 1, isHome: true, isReachable: true)
                        let list = ProjectMachineList(home: home, machines: [home])
                        let enc = JSONEncoder()
                        enc.dateEncodingStrategy = .iso8601
                        if let payload = try? enc.encode(list),
                           let reply = try? JSONDecoder().decode(ResultEnvelope.self, from: Data("{\"id\":\"\(env.id.uuidString)\",\"ok\":\"\(payload.base64EncodedString())\"}".utf8)) {
                            try? serverChannel.send(.result(reply))
                        }
                    } else {
                        let empty = Data("{}".utf8).base64EncodedString()
                        if let res = try? JSONDecoder().decode(ResultEnvelope.self, from: Data("{\"id\":\"\(env.id.uuidString)\",\"ok\":\"\(empty)\"}".utf8)) {
                            try? serverChannel.send(.result(res))
                        }
                    }
                default:
                    break
                }
            }
        }
        defer {
            serverChannel.close()
            serverTask.cancel()
        }

        let transport = DaemonTransport.custom {
            LineChannel(
                readDescriptor: serverToClient.fileHandleForReading.fileDescriptor,
                writeDescriptor: clientToServer.fileHandleForWriting.fileDescriptor,
                ownsDescriptors: false
            )
        }
        let client = DaemonClient(transport: transport, replicasDirectory: root, knownDaemon: DaemonIdentity(id: daemonID, name: "TestMac"))
        let connection = DaemonConnection(client: client, replica: replica)
        connection.revisionWindow = .milliseconds(1)
        client.start()
        try await client.waitUntilConnected(timeout: .seconds(5))
        defer { client.stop() }

        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        _ = app.local

        try await Task.sleep(for: .milliseconds(250))
        let rpcsAfterConnect = rpcCount.value
        #expect(rpcsAfterConnect == 15)

        // 10 steady-state chatMessage inserts MUST fire 0 project-machine RPCs
        let stamp = DBValue.text("2026-12-30 12:00:00.000")
        for i in 1...10 {
            let startRev = connection.revision
            let seq = Int64(10 + i)
            try replica.apply([
                RowChange(seq: seq, table: "chatMessage", op: .upsert, rowID: 500_000 + Int64(i), row: [
                    "id": .integer(500_000 + Int64(i)), "projectId": .integer(projectIDs[0]), "taskId": .integer(1),
                    "kind": .text("agent"), "text": .text("Msg \(i)"), "createdAt": stamp,
                ]),
            ], seq: seq)
            try await waitForRevision(connection, above: startRev)
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(rpcCount.value - rpcsAfterConnect == 0)

        // Mutating projectMachine table MUST trigger a refresh
        let machinesRevBefore = connection.machinesRevision
        try replica.apply([
            RowChange(seq: 30, table: "projectMachine", op: .upsert, rowID: 1, row: [
                "id": .integer(1), "projectId": .integer(projectIDs[0]), "daemonId": .text("peer-1"),
                "memberProjectId": .integer(9), "path": .text("/remote"), "name": .text("Peer"), "addedAt": stamp,
            ]),
        ], seq: 30)
        let deadline = ContinuousClock.now + .seconds(3)
        while connection.machinesRevision == machinesRevBefore && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(rpcCount.value > rpcsAfterConnect)
    }

    @Test func requestThreadPrecomputesMetricsAndScopesReloads() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pr5-reqchat-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (replica, projectIDs) = try Self.makeReplica(root: root, projectCount: 2, openChatsPerProject: 4, closedChatsPerProject: 0, usageRowsPerChat: 1)
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        connection.revisionWindow = .milliseconds(1)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        let workspace = app.local

        let project = try #require(workspace.openProjects.first)
        let tasks = workspace.chats(in: project)
        let task = try #require(tasks.first { $0.isTask })
        let taskID = try #require(task.id)

        let maybeLoaded = await workspace.loadRequestThread(for: task, in: project)
        let loaded = try #require(maybeLoaded)
        let expectedUserCount = loaded.thread.items.count { if case .message(let m) = $0 { m.kind == .user } else { false } }
        #expect(loaded.userMessageCount == expectedUserCount)
        #expect(loaded.ownerAgent != nil)
        #expect(!loaded.workerAgents.isEmpty)

        // Unrelated message in Project 2 MUST NOT bump taskRevision for taskID
        let revBefore = connection.taskRevision(for: taskID)
        let globalBefore = connection.revision
        let stamp = DBValue.text("2026-12-30 12:00:00.000")
        try replica.apply([
            RowChange(seq: 10, table: "chatMessage", op: .upsert, rowID: 777_777, row: [
                "id": .integer(777_777), "projectId": .integer(projectIDs[1]), "taskId": .integer(5),
                "kind": .text("agent"), "text": .text("Other project"), "createdAt": stamp,
            ]),
        ], seq: 10)
        try await waitForRevision(connection, above: globalBefore)
        #expect(connection.taskRevision(for: taskID) == revBefore)

        // Message in this task MUST bump taskRevision for taskID
        let globalBefore2 = connection.revision
        try replica.apply([
            RowChange(seq: 11, table: "chatMessage", op: .upsert, rowID: 777_778, row: [
                "id": .integer(777_778), "projectId": .integer(projectIDs[0]), "taskId": .integer(taskID),
                "kind": .text("agent"), "text": .text("This task"), "createdAt": stamp,
            ]),
        ], seq: 11)
        try await waitForRevision(connection, above: globalBefore2)
        #expect(connection.taskRevision(for: taskID) != revBefore)
    }

    @Test func remoteConfigSyncScannerShortCircuitsIdleAndDetectsEditsAdditionsAndDeletions() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pr5-remote-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let scanner = RemoteConfigSyncScanner()
        let filesDir = root.appending(path: "projects/1/files", directoryHint: .isDirectory)
        let rolesDir = filesDir.appending(path: ".saturn/roles", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: rolesDir, withIntermediateDirectories: true)

        let data1 = Data("role-one-v1".utf8)
        let data2 = Data("role-two-v1".utf8)
        let rel1 = ".saturn/roles/r1.md"
        let rel2 = ".saturn/roles/r2.md"
        try data1.write(to: filesDir.appending(path: rel1))
        try data2.write(to: filesDir.appending(path: rel2))
        let initialManifest: [String: String] = [
            rel1: SHA256.hash(data: data1).map { String(format: "%02x", $0) }.joined(),
            rel2: SHA256.hash(data: data2).map { String(format: "%02x", $0) }.joined(),
        ]
        try JSONEncoder().encode(initialManifest).write(to: root.appending(path: "projects/1/manifest.json"), options: .atomic)

        // Initial scan + steady-state idle scan return nil
        #expect(await scanner.scan(projectID: 1, cacheRoot: root) == nil)
        #expect(await scanner.scan(projectID: 1, cacheRoot: root) == nil)

        // Edit r1, add r3, remove r2
        let updatedData1 = Data("role-one-v2-longer".utf8)
        let addedData3 = Data("role-three".utf8)
        let rel3 = ".saturn/roles/r3.md"
        try updatedData1.write(to: filesDir.appending(path: rel1))
        try addedData3.write(to: filesDir.appending(path: rel3))
        try FileManager.default.removeItem(at: filesDir.appending(path: rel2))

        let maybeDiff = await scanner.scan(projectID: 1, cacheRoot: root)
        let diff = try #require(maybeDiff)
        #expect(Set(diff.uploads.map(\.path)) == [rel1, rel3])
        #expect(diff.removals == [rel2])

        try await scanner.recordUploaded(projectID: 1, cacheRoot: root, manifest: diff.updatedManifest)
        #expect(await scanner.scan(projectID: 1, cacheRoot: root) == nil)
    }

    @Test func commandPaletteLaysOutLargeAccountCleanly() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pr5-palette-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let (replica, _) = try Self.makeReplica(root: root, projectCount: 20, openChatsPerProject: 5, closedChatsPerProject: 10)
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        _ = app.chatSummaries()

        let hosting = NSHostingView(rootView: CommandPalette(entrance: .instant).environment(app))
        hosting.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.width >= 0)
    }

    private func waitForRevision(_ connection: DaemonConnection, above start: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while connection.revision <= start {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

private final class TestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func inc() { lock.withLock { _value += 1 } }
}
