import Darwin
import Foundation
import GRDB
import Synchronization
import Testing
@testable import SaturnCore

@Suite(.serialized) struct TransportSyncTests {
    private static func setSocketBuffer(_ fd: Int32, option: Int32, bytes: Int32) {
        var size = bytes
        _ = setsockopt(fd, SOL_SOCKET, option, &size, socklen_t(MemoryLayout<Int32>.size))
    }

    @Test func lineBufferHandlesSplitUTF8EmptyLinesAndLargeLines() {
        var splitter = LineBuffer()
        let payload = "alpha\n\n🚀日本語\n" + String(repeating: "z", count: 300_000) + "\ntail"
        let bytes = Array(payload.utf8)
        var emitted: [String] = []

        var offset = 0
        let chunkSizes = [1, 2, 3, 7, 13, 1024, 65_536]
        var step = 0
        while offset < bytes.count {
            let len = min(chunkSizes[step % chunkSizes.count], bytes.count - offset)
            bytes[offset..<(offset + len)].withUnsafeBytes { raw in
                splitter.append(raw, skipEmpty: false) { slice in
                    emitted.append(String(decoding: slice, as: UTF8.self))
                }
            }
            offset += len
            step += 1
        }
        let remainder = splitter.takeRemainder().map { String(decoding: $0, as: UTF8.self) }
        #expect(emitted.count == 4)
        #expect(emitted[0] == "alpha")
        #expect(emitted[1] == "")
        #expect(emitted[2] == "🚀日本語")
        #expect(emitted[3].count == 300_000)
        #expect(remainder == "tail")
        #expect(splitter.takeRemainder() == nil)
    }

    @Test func lineChannelReceivesLargeLineAndBatchOfSmallLines() async throws {
        var pair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let channel = LineChannel(socket: pair[0])
        let writeFD = pair[1]

        let big = Data(repeating: UInt8(ascii: "A"), count: 2 * 1024 * 1024)
        let writer = Task.detached {
            var batch = Data()
            batch.append(big)
            batch.append(0x0A)
            batch.append(0x0A) // empty line should be skipped
            for i in 0..<500 {
                batch.append(contentsOf: "line-\(i)\n".utf8)
            }
            batch.withUnsafeBytes { raw in
                guard var ptr = raw.baseAddress else { return }
                var remaining = raw.count
                while remaining > 0 {
                    let n = Darwin.write(writeFD, ptr, min(remaining, 16 * 1024))
                    if n <= 0 { break }
                    remaining -= n
                    ptr = ptr.advanced(by: n)
                }
            }
            Darwin.close(writeFD)
        }

        var received: [Data] = []
        for await line in channel.lines {
            received.append(line)
        }
        await writer.value
        channel.close()

        #expect(received.count == 501)
        #expect(received[0].count == big.count)
        #expect(String(decoding: received[1], as: UTF8.self) == "line-0")
        #expect(String(decoding: received[500], as: UTF8.self) == "line-499")
    }

    @Test func changeLogRawPassthroughMatchesCodableRoundTrip() throws {
        let root = DaemonTestPaths.shortDirectory("cl")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try AppDatabase.open(at: root.appending(path: "db.sqlite"))
        let changeLog = ChangeLog(database: db, retention: 1000)
        let now = Date()
        let project = try db.openProject(at: root.appending(path: "repo"))
        let chat = try db.insert(Chat(
            projectId: project.id!, title: "Quote \"and\" \\ backslash\nnewline 🚀", body: "body",
            source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let msg = try db.insert(ChatMessage(
            projectId: project.id!, taskId: chat.id!, kind: .agent,
            text: "Hello \"world\" \\ line1\nline2\t日本語", createdAt: now
        ))
        try db.writer.write { conn in
            try conn.execute(sql: "DELETE FROM chatMessage WHERE id = ?", arguments: [msg.id!])
        }
        changeLog.waitUntilFlushed()

        let expectedChanges = try changeLog.changes(after: 0, limit: 500)
        let expectedLast = try #require(expectedChanges.last)
        let passthrough = try #require(try changeLog.encodedChangesFrame(after: 0, limit: 500))

        #expect(passthrough.lastSeq == expectedLast.seq)
        #expect(passthrough.frame.last == 0x0A)
        let decoded = try ProtocolMessage.decode(passthrough.frame.dropLast())
        guard case .changes(let batch) = decoded else {
            Issue.record("Expected .changes message, got \(decoded)")
            return
        }
        #expect(batch.seq == expectedLast.seq)
        #expect(batch.changes == expectedChanges)
        #expect(batch.changes.contains { $0.op == .delete && $0.table == "chatMessage" && $0.row == nil })
        #expect(batch.changes.contains { $0.op == .upsert && $0.table == "task" })
    }

    @Test func replicaDatabaseCachesColumnsPersistsStateTransactionallyAndReadsLegacyStateURL() throws {
        let root = DaemonTestPaths.shortDirectory("rd")
        defer { try? FileManager.default.removeItem(at: root) }
        let daemonID = UUID()
        let replicaURL = root.appending(path: "replica.sqlite")
        let stateURL = root.appending(path: "state.json")

        // 1. Legacy stateURL compatibility before _saturnReplicaState exists
        let legacyState = ReplicaState(daemonID: daemonID, seq: 42)
        try JSONEncoder().encode(legacyState).write(to: stateURL, options: .atomic)
        let seedDB = try AppDatabase.open(at: replicaURL)
        try (seedDB.writer as? DatabasePool)?.close()

        let legacyReplica = try ReplicaDatabase(url: replicaURL, stateURL: stateURL, daemonID: daemonID)
        #expect(legacyReplica.seq == 42)

        // 2. Apply multiple batches without touching stateURL on disk
        let now = Date()
        let projectRow: [String: DBValue] = [
            "id": .integer(1),
            "name": .text("Alpha"),
            "path": .text("/tmp/alpha"),
            "isOpen": .integer(1),
            "createdAt": .text(ISO8601DateFormatter().string(from: now)),
            "lastOpenedAt": .text(ISO8601DateFormatter().string(from: now)),
            "unknownFutureColumn": .text("ignored"),
        ]
        try legacyReplica.apply([RowChange(seq: 43, table: "project", op: .upsert, rowID: 1, row: projectRow)], seq: 43)
        try legacyReplica.apply([RowChange(seq: 44, table: "nonExistentFutureTable", op: .upsert, rowID: 9, row: ["x": .integer(1)])], seq: 44)
        #expect(legacyReplica.seq == 44)

        // stateURL still holds 42 (no per-batch atomic file write), while SQLite holds 44!
        let diskState = try JSONDecoder().decode(ReplicaState.self, from: Data(contentsOf: stateURL))
        #expect(diskState.seq == 42)

        // Reopening a second ReplicaDatabase sees seq == 44 immediately from SQLite even before close()
        let reopened = try ReplicaDatabase(url: replicaURL, stateURL: stateURL, daemonID: daemonID)
        #expect(reopened.seq == 44)
        #expect(try reopened.database.openProjects().map(\.name) == ["Alpha"])

        // Closing updates stateURL for downgrade compatibility
        try legacyReplica.close()
        let diskStateAfterClose = try JSONDecoder().decode(ReplicaState.self, from: Data(contentsOf: stateURL))
        #expect(diskStateAfterClose.seq == 44)
        try reopened.close()
    }

    @MainActor
    @Test func probeClientSkipsSnapshotAndSnapshotIsVacuumedWithView() async throws {
        let h = try await DaemonHarness.make()
        let project = try h.host.database.openProject(at: h.repo.root)
        let now = Date()
        let chat = try h.host.database.insert(Chat(
            projectId: project.id!, title: "Snap", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let payload = String(repeating: "x", count: 400)
        try await h.host.database.writer.write { conn in
            for i in 0..<200 {
                var msg = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "\(i)-\(payload)", createdAt: now)
                try msg.insert(conn)
            }
        }
        h.host.changeLog.waitUntilFlushed()

        // 1. Probe client receives ONLY .welcome and triggers NO snapshot or streaming session
        let probeFD = try UnixSocket.connect(path: h.paths.daemonSocket.path)
        let probeChannel = LineChannel(socket: probeFD)
        try probeChannel.send(.hello(Hello(clientID: OrbitProcess.probeClientID)))
        var receivedMessages: [ProtocolMessage] = []
        let probeTask = Task {
            for await line in probeChannel.lines {
                if let msg = try? ProtocolMessage.decode(line) {
                    receivedMessages.append(msg)
                }
            }
        }
        try await waitUntil { receivedMessages.count >= 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(receivedMessages.count == 1)
        guard case .welcome = receivedMessages.first else {
            Issue.record("Expected only .welcome for probeClientID")
            probeChannel.close()
            await h.cleanUp()
            return
        }
        #expect(h.host.server?.clientCount == 0)
        try? probeChannel.send(.bye)
        probeChannel.close()
        await probeTask.value

        // 2. Real client snapshot has 0 freelist pages, empty changeLog, and leadMessage as a VIEW
        let snapFD = try UnixSocket.connect(path: h.paths.daemonSocket.path)
        let snapChannel = LineChannel(socket: snapFD)
        try snapChannel.send(.hello(Hello(clientID: UUID())))
        var snapData = Data()
        for await line in snapChannel.lines {
            let msg = try ProtocolMessage.decode(line)
            switch msg {
            case .snapshotChunk(let chunk): snapData.append(chunk.data)
            case .snapshotEnd: break
            default: continue
            }
            if case .snapshotEnd = msg { break }
        }
        snapChannel.close()

        let snapFile = h.data.appending(path: "verify-snap.sqlite")
        try snapData.write(to: snapFile)
        let verifyQueue = try DatabaseQueue(path: snapFile.path)
        try await verifyQueue.read { db in
            let freelist = try Int.fetchOne(db, sql: "PRAGMA freelist_count") ?? -1
            let changeLogCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM changeLog") ?? -1
            let leadType = try String.fetchOne(db, sql: "SELECT type FROM sqlite_master WHERE name = 'leadMessage'")
            let leadCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM leadMessage") ?? -1
            let firstLead = try Row.fetchOne(db, sql: "SELECT rowid, kind FROM leadMessage ORDER BY rowid LIMIT 1")
            #expect(freelist == 0)
            #expect(changeLogCount == 0)
            #expect(leadType == "view")
            #expect(leadCount == 200)
            #expect((firstLead?["kind"] as String?) == "lead")
        }
        try verifyQueue.close()
        await h.cleanUp()
    }

    @MainActor
    @Test func stalledClientDoesNotBlockMainActorOrHealthyClientAndCoalescesAndEvicts() async throws {
        let h = try await DaemonHarness.make()
        let server = try #require(h.host.server)
        server.maxSessionQueuedBytes = 64 * 1024

        // Healthy client
        var healthyPair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &healthyPair) == 0)
        server.accept(LineChannel(socket: healthyPair[0]), origin: .local)
        let healthyClient = LineChannel(socket: healthyPair[1])
        try healthyClient.send(.hello(Hello(clientID: UUID())))
        for await line in healthyClient.lines {
            if case .live = try? ProtocolMessage.decode(line) { break }
        }

        // Slow client with 16KB socket buffers that pauses reading
        var slowPair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &slowPair) == 0)
        let slowServer = LineChannel(socket: slowPair[0])
        Self.setSocketBuffer(slowPair[0], option: SO_SNDBUF, bytes: 16 * 1024)
        Self.setSocketBuffer(slowPair[1], option: SO_RCVBUF, bytes: 16 * 1024)
        server.accept(slowServer, origin: .local)

        let slowReadFD = slowPair[1]
        var helloData = try ProtocolMessage.encode(.hello(Hello(clientID: UUID())))
        helloData.append(0x0A)
        await Task.detached { [helloData] in
            _ = helloData.withUnsafeBytes { Darwin.write(slowReadFD, $0.baseAddress, $0.count) }
            var buf = Data()
            var tmp = [UInt8](repeating: 0, count: 64 * 1024)
            var gotLive = false
            while !gotLive {
                let n = tmp.withUnsafeMutableBytes { Darwin.read(slowReadFD, $0.baseAddress, $0.count) }
                guard n > 0 else { break }
                buf.append(contentsOf: tmp[0..<n])
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = Data(buf[buf.startIndex..<nl])
                    buf.removeSubrange(buf.startIndex...nl)
                    if case .live = try? ProtocolMessage.decode(line) { gotLive = true }
                }
            }
        }.value
        try await waitUntil { server.clientCount == 2 }

        // 1. Burst 50 coalescable .live frames + 20 .taskActivity frames while slow client isn't reading
        let sentinel = "/tmp/healthy-fast-path"
        let healthyWait = Task.detached { () -> Bool in
            for await line in healthyClient.lines {
                if case .event(.worktreeRemoving(let path)) = try? ProtocolMessage.decode(line), path == sentinel {
                    return true
                }
            }
            return false
        }

        let clock = ContinuousClock()
        let start = clock.now
        for rev in 1...50 {
            var live = LiveState()
            live.usageRevision = rev
            for id in 1...30 {
                var agent = LiveAgent()
                agent.isRunning = true
                agent.queuedMessages = [String(repeating: "pad-", count: 10)]
                live.agents[Int64(id)] = agent
            }
            server.broadcast(.live(live))
        }
        server.broadcast(.event(.worktreeRemoving(path: sentinel)))
        let broadcastElapsed = clock.now - start

        // @MainActor broadcast must NOT stall!
        #expect(broadcastElapsed < .milliseconds(100))
        // Healthy client receives sentinel immediately while slow client is still stalled
        #expect(await healthyWait.value)
        // Slow client is still connected because .live frames coalesced instead of blowing maxSessionQueuedBytes
        #expect(server.clientCount == 2)

        // 2. Now overflow slow client with non-coalescable frames > 64KB -> slow client gets evicted!
        let bigPath = String(repeating: "/segment", count: 400)
        for i in 0..<40 {
            server.broadcast(.event(.worktreeRemoving(path: "\(bigPath)-\(i)")))
        }
        try await waitUntil { server.clientCount == 1 }
        #expect(slowServer.isClosed)

        // Healthy client is STILL alive and receives new broadcasts
        let postEvictSentinel = "/tmp/after-evict"
        let healthyStillAlive = Task.detached { () -> Bool in
            for await line in healthyClient.lines {
                if case .event(.worktreeRemoving(let path)) = try? ProtocolMessage.decode(line), path == postEvictSentinel {
                    return true
                }
            }
            return false
        }
        server.broadcast(.event(.worktreeRemoving(path: postEvictSentinel)))
        #expect(await healthyStillAlive.value)

        Darwin.close(slowReadFD)
        healthyClient.close()
        await h.cleanUp()
    }

    @MainActor
    @Test func protocolMismatchRefusalIsDeliveredBeforeClose() async throws {
        let h = try await DaemonHarness.make()
        let fd = try UnixSocket.connect(path: h.paths.daemonSocket.path)
        let channel = LineChannel(socket: fd)
        try channel.send(.hello(Hello(clientID: UUID(), protocolVersion: SaturnProtocol.version + 99)))
        var gotRefusal: Refusal?
        for await line in channel.lines {
            if case .refused(let refusal) = try? ProtocolMessage.decode(line) {
                gotRefusal = refusal
            }
        }
        #expect(gotRefusal?.code == .daemonTooOld)
        channel.close()
        await h.cleanUp()
    }

    @MainActor
    @Test func droppedConnectionReconnectsAndResumesDeltaViaLastSeq() async throws {
        let h = try await DaemonHarness.make()
        let project = try h.host.database.openProject(at: h.repo.root)
        let now = Date()
        let chat = try h.host.database.insert(Chat(
            projectId: project.id!, title: "DropTest", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let client = try await h.connectedClient()
        defer { client.stop() }
        #expect(client.snapshotsReceived == 1)

        _ = try h.host.database.insert(ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "before-drop", createdAt: .now))
        try await waitUntil { ((try? client.database?.chatMessages(taskId: chat.id!)) ?? []).map(\.text) == ["before-drop"] }
        let seqBeforeDrop = try #require(client.replica?.seq)

        // Force-drop the live connection mid-session and write new rows while disconnected
        client.disconnect()
        _ = try h.host.database.insert(ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "during-drop-1", createdAt: .now))
        _ = try h.host.database.insert(ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "during-drop-2", createdAt: .now))
        h.host.changeLog.waitUntilFlushed()

        // Client automatically reconnects and catches up via delta without resending a snapshot
        try await waitUntil(timeout: .seconds(5)) {
            ((try? client.database?.chatMessages(taskId: chat.id!)) ?? []).map(\.text) == ["before-drop", "during-drop-1", "during-drop-2"]
        }
        #expect(client.snapshotsReceived == 1)
        #expect(client.resyncsReceived == 0)
        #expect(try #require(client.replica?.seq) > seqBeforeDrop)
        await h.cleanUp()
    }

    @MainActor
    @Test func slowClientCoalescesLiveAndTaskActivityPerTaskID() async throws {
        let h = try await DaemonHarness.make()
        let server = try #require(h.host.server)

        var pair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let serverChannel = LineChannel(socket: pair[0])
        Self.setSocketBuffer(pair[0], option: SO_SNDBUF, bytes: 16 * 1024)
        Self.setSocketBuffer(pair[1], option: SO_RCVBUF, bytes: 16 * 1024)
        server.accept(serverChannel, origin: .local)

        let readFD = pair[1]
        var helloData = try ProtocolMessage.encode(.hello(Hello(clientID: UUID())))
        helloData.append(0x0A)
        await Task.detached { [helloData] in
            _ = helloData.withUnsafeBytes { Darwin.write(readFD, $0.baseAddress, $0.count) }
            var buf = Data()
            var tmp = [UInt8](repeating: 0, count: 64 * 1024)
            var gotLive = false
            while !gotLive {
                let n = tmp.withUnsafeMutableBytes { Darwin.read(readFD, $0.baseAddress, $0.count) }
                guard n > 0 else { break }
                buf.append(contentsOf: tmp[0..<n])
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = Data(buf[buf.startIndex..<nl])
                    buf.removeSubrange(buf.startIndex...nl)
                    if case .live = try? ProtocolMessage.decode(line) { gotLive = true }
                }
            }
        }.value
        try await waitUntil { server.clientCount == 1 }

        // While reader is stalled, burst 40 .live frames + 40 taskActivity(1) + 40 taskActivity(2) + end sentinel
        let now = Date()
        let bigPad = String(repeating: "x", count: 4000)
        for i in 1...40 {
            var live = LiveState()
            live.usageRevision = i
            var agent = LiveAgent()
            agent.queuedMessages = [bigPad]
            live.agents[1] = agent
            server.broadcast(.live(live))
            server.broadcast(.event(.taskActivity(taskId: 1, lines: [
                TaskActivityLine(id: "t1-\(i)", agentId: 1, agentName: "A", role: "builder", startedAt: now, updatedAt: now, isRunning: true, failureCount: 0, actions: [], tools: []),
            ])))
            server.broadcast(.event(.taskActivity(taskId: 2, lines: [
                TaskActivityLine(id: "t2-\(i)", agentId: 2, agentName: "B", role: "builder", startedAt: now, updatedAt: now, isRunning: true, failureCount: 0, actions: [], tools: []),
            ])))
        }
        let endMarker = "/tmp/coalesce-done"
        server.broadcast(.event(.worktreeRemoving(path: endMarker)))

        // Resume reading and inspect what arrived
        let result = await Task.detached { () -> (liveCount: Int, lastLiveRev: Int, lastT1: String?, lastT2: String?, t1Count: Int, t2Count: Int) in
            let clientChannel = LineChannel(socket: readFD)
            var liveCount = 0
            var lastLiveRev = 0
            var lastT1: String?
            var lastT2: String?
            var t1Count = 0
            var t2Count = 0
            for await line in clientChannel.lines {
                guard let msg = try? ProtocolMessage.decode(line) else { continue }
                switch msg {
                case .live(let state):
                    liveCount += 1
                    lastLiveRev = state.usageRevision
                case .event(.taskActivity(let taskId, let lines)):
                    if taskId == 1 { t1Count += 1; lastT1 = lines.first?.id }
                    if taskId == 2 { t2Count += 1; lastT2 = lines.first?.id }
                case .event(.worktreeRemoving(let path)) where path == endMarker:
                    clientChannel.close()
                    return (liveCount, lastLiveRev, lastT1, lastT2, t1Count, t2Count)
                default:
                    continue
                }
            }
            clientChannel.close()
            return (liveCount, lastLiveRev, lastT1, lastT2, t1Count, t2Count)
        }.value

        #expect(result.lastLiveRev == 40)
        #expect(result.lastT1 == "t1-40")
        #expect(result.lastT2 == "t2-40")
        #expect(result.liveCount < 40)
        #expect(result.t1Count < 40)
        #expect(result.t2Count < 40)
        await h.cleanUp()
    }
}
