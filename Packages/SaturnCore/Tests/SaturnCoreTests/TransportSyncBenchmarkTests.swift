import Darwin
import Foundation
import GRDB
import Synchronization
import Testing
@testable import SaturnCore

@Suite(.serialized) struct TransportSyncBenchmarkTests {
    private static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["SATURN_BENCH"] == "1"
    }

    private static func ms(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
    }

    private static func setSocketBuffer(_ fd: Int32, option: Int32, bytes: Int32) {
        var size = bytes
        _ = setsockopt(fd, SOL_SOCKET, option, &size, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func seedHugeAccount(at dbURL: URL) throws -> (projectID: Int64, chatID: Int64) {
        let db = try AppDatabase.open(at: dbURL)
        let now = Date()
        let bodyText = String(repeating: "The quick brown fox jumps over the lazy dog in a markdown chat reply. ", count: 6)
        let sampleRowJSON = """
        {"id":{"i":1},"projectId":{"i":1},"taskId":{"i":1},"kind":{"t":"agent"},"text":{"t":"\(bodyText)"},"createdAt":{"t":"2026-12-30T00:00:00Z"}}
        """
        var firstProjectID: Int64 = 1
        var firstChatID: Int64 = 1

        try db.writer.write { conn in
            var projectIDs: [Int64] = []
            for p in 1...30 {
                try conn.execute(
                    sql: "INSERT INTO project (name, path, isOpen, createdAt, lastOpenedAt) VALUES (?, ?, 1, ?, ?)",
                    arguments: ["Project \(p)", "/tmp/bench-proj-\(p)", now, now]
                )
                projectIDs.append(conn.lastInsertedRowID)
            }
            firstProjectID = projectIDs[0]

            var chatIDs: [(Int64, Int64)] = []
            for c in 0..<500 {
                let projectID = projectIDs[c % projectIDs.count]
                try conn.execute(
                    sql: "INSERT INTO task (projectId, title, body, source, status, createdAt, updatedAt) VALUES (?, ?, '', 'chat', 'done', ?, ?)",
                    arguments: [projectID, "Chat \(c)", now, now]
                )
                chatIDs.append((projectID, conn.lastInsertedRowID))
            }
            firstChatID = chatIDs[0].1

            for r in 0..<1000 {
                let (projectID, chatID) = chatIDs[r % chatIDs.count]
                try conn.execute(
                    sql: "INSERT INTO run (projectId, taskId, workflow, status, startedAt, endedAt, title) VALUES (?, ?, 'feature-delivery', 'succeeded', ?, ?, ?)",
                    arguments: [projectID, chatID, now, now, "Run \(r)"]
                )
            }

            let msgStmt = try conn.makeStatement(
                sql: "INSERT INTO chatMessage (projectId, taskId, kind, text, createdAt) VALUES (?, ?, ?, ?, ?)"
            )
            for m in 0..<50_000 {
                let (projectID, chatID) = chatIDs[m % chatIDs.count]
                let kind = (m % 2 == 0) ? "agent" : "user"
                try msgStmt.execute(arguments: [projectID, chatID, kind, "Msg #\(m): \(bodyText)", now])
            }

            let clStmt = try conn.makeStatement(
                sql: "INSERT INTO changeLog (tableName, op, rowID, row) VALUES ('chatMessage', 'upsert', ?, ?)"
            )
            for seq in 1...10_000 {
                try clStmt.execute(arguments: [seq, sampleRowJSON])
            }
        }
        try (db.writer as? DatabasePool)?.close()
        return (firstProjectID, firstChatID)
    }

    @Test func benchmarkLargeSingleJSONLines() async throws {
        guard Self.isEnabled else { return }
        let clock = ContinuousClock()

        for sizeMB in [6, 20] {
            let payloadBytes = sizeMB * 1024 * 1024
            var line = Data(repeating: UInt8(ascii: "x"), count: payloadBytes)
            line.append(0x0A)

            var pair: [Int32] = [0, 0]
            #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
            let channel = LineChannel(socket: pair[0])
            let writeFD = pair[1]

            let start = clock.now
            let writer = Task.detached {
                line.withUnsafeBytes { raw in
                    guard var ptr = raw.baseAddress else { return }
                    var remaining = raw.count
                    while remaining > 0 {
                        let chunk = min(remaining, 8192)
                        let n = Darwin.write(writeFD, ptr, chunk)
                        if n <= 0 { break }
                        remaining -= n
                        ptr = ptr.advanced(by: n)
                    }
                }
                Darwin.close(writeFD)
            }

            var receivedSize = 0
            for await received in channel.lines {
                receivedSize = received.count
                break
            }
            await writer.value
            let elapsed = Self.ms(clock.now - start)
            channel.close()
            #expect(receivedSize == payloadBytes)
            print("BENCH large_line_\(sizeMB)MB_ms=\(String(format: "%.2f", elapsed))")
        }

        // OutputCollector (ClaudeProcess) 6 MB line in 8 KB chunks + 10,000 small lines
        let bigLineData = Data(repeating: UInt8(ascii: "a"), count: 6 * 1024 * 1024) + Data([0x0A])
        let receivedBig = Mutex<Int>(0)
        let collector1 = OutputCollector { line in receivedBig.withLock { $0 = line.utf8.count } }
        let pipe1 = Pipe()
        collector1.attach(to: pipe1.fileHandleForReading)
        let startOC1 = clock.now
        let ocWriter1 = Task.detached {
            var offset = 0
            while offset < bigLineData.count {
                let end = min(offset + 8192, bigLineData.count)
                try? pipe1.fileHandleForWriting.write(contentsOf: bigLineData[offset..<end])
                offset = end
            }
            try? pipe1.fileHandleForWriting.close()
        }
        await ocWriter1.value
        while !collector1.isFinished { try await Task.sleep(for: .milliseconds(5)) }
        let ocBigMS = Self.ms(clock.now - startOC1)
        collector1.detach(from: pipe1.fileHandleForReading)
        #expect(receivedBig.withLock { $0 } == 6 * 1024 * 1024)
        print("BENCH output_collector_6MB_line_ms=\(String(format: "%.2f", ocBigMS))")

        let smallCount = Mutex<Int>(0)
        let collector2 = OutputCollector { _ in smallCount.withLock { $0 += 1 } }
        let pipe2 = Pipe()
        collector2.attach(to: pipe2.fileHandleForReading)
        let smallChunk = Data(repeating: UInt8(ascii: "b"), count: 60) + Data([0x0A])
        var allSmall = Data()
        allSmall.reserveCapacity(smallChunk.count * 10_000)
        for _ in 0..<10_000 { allSmall.append(smallChunk) }
        let startOC2 = clock.now
        let ocWriter2 = Task.detached {
            var offset = 0
            while offset < allSmall.count {
                let end = min(offset + 64 * 1024, allSmall.count)
                try? pipe2.fileHandleForWriting.write(contentsOf: allSmall[offset..<end])
                offset = end
            }
            try? pipe2.fileHandleForWriting.close()
        }
        await ocWriter2.value
        while !collector2.isFinished { try await Task.sleep(for: .milliseconds(5)) }
        let ocSmallMS = Self.ms(clock.now - startOC2)
        collector2.detach(from: pipe2.fileHandleForReading)
        #expect(smallCount.withLock { $0 } == 10_000)
        print("BENCH output_collector_10k_lines_ms=\(String(format: "%.2f", ocSmallMS))")
    }

    @MainActor
    @Test func benchmarkHugeAccountColdConnectAndProbe() async throws {
        guard Self.isEnabled else { return }
        let clock = ContinuousClock()
        let root = DaemonTestPaths.shortDirectory("hb")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        _ = try Self.seedHugeAccount(at: paths.database)

        let dbSize = (try FileManager.default.attributesOfItem(atPath: paths.database.path)[.size] as? Int64) ?? 0
        print("BENCH huge_db_size_MB=\(String(format: "%.2f", Double(dbSize) / (1024 * 1024)))")

        let host = try await SaturnHost.start(
            paths: paths,
            secrets: InMemorySecretStore(),
            options: HostOptions(runsBackgroundLoops: false, skipsInitialEnvironmentCheck: true)
        )

        // 1. Measure raw snapshot size, build time, and wire bytes over real Unix socket
        let rawFD = try UnixSocket.connect(path: paths.daemonSocket.path)
        let rawChannel = LineChannel(socket: rawFD)
        let snapStart = clock.now
        try rawChannel.send(.hello(Hello(clientID: UUID())))
        var firstSnapBeginAt: ContinuousClock.Instant?
        var snapEndAt: ContinuousClock.Instant?
        var snapFileBytes: Int64 = 0
        var wireBytes: Int64 = 0
        for await line in rawChannel.lines {
            wireBytes += Int64(line.count + 1)
            let msg = try ProtocolMessage.decode(line)
            switch msg {
            case .snapshotBegin(let header):
                firstSnapBeginAt = clock.now
                snapFileBytes = header.size
            case .snapshotEnd:
                snapEndAt = clock.now
            case .live:
                break
            default:
                continue
            }
            if snapEndAt != nil { break }
        }
        rawChannel.close()
        let buildMS = firstSnapBeginAt.map { Self.ms($0 - snapStart) } ?? -1
        let streamTotalMS = snapEndAt.map { Self.ms($0 - snapStart) } ?? -1
        print("BENCH huge_snapshot_size_MB=\(String(format: "%.2f", Double(snapFileBytes) / (1024 * 1024)))")
        print("BENCH huge_snapshot_build_ms=\(String(format: "%.2f", buildMS))")
        print("BENCH huge_snapshot_wire_MB=\(String(format: "%.2f", Double(wireBytes) / (1024 * 1024)))")
        print("BENCH huge_snapshot_stream_ms=\(String(format: "%.2f", streamTotalMS))")

        // 2. Measure full DaemonClient cold connect time
        let clientDir = root.appending(path: "cold-client")
        let client = DaemonClient(transport: .socket(paths.daemonSocket), replicasDirectory: clientDir)
        let coldStart = clock.now
        client.start()
        try await client.waitUntilConnected(timeout: .seconds(60))
        let coldConnectMS = Self.ms(clock.now - coldStart)
        client.stop()
        print("BENCH huge_cold_connect_ms=\(String(format: "%.2f", coldConnectMS))")

        // 3. Measure probeClientID behavior (only count NEW snapshot temp files created during probe)
        let tmpDir = FileManager.default.temporaryDirectory
        let existingSnapshots = Set(((try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []).filter { $0.hasPrefix("saturnd-snapshot-") })
        let probeStart = clock.now
        let answered = await OrbitProcess.answersHello(socketPath: paths.daemonSocket.path, timeout: .seconds(5))
        let probeMS = Self.ms(clock.now - probeStart)
        #expect(answered)
        var newTempSnapshots: Set<String> = []
        for _ in 0..<25 {
            let current = Set(((try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []).filter { $0.hasPrefix("saturnd-snapshot-") })
            newTempSnapshots.formUnion(current.subtracting(existingSnapshots))
            try await Task.sleep(for: .milliseconds(10))
        }
        print("BENCH probe_answers_ms=\(String(format: "%.2f", probeMS)) new_temp_snapshots=\(newTempSnapshots.count)")

        await host.stop()
    }

    @MainActor
    @Test func benchmarkSlowStalledClientBroadcast() async throws {
        guard Self.isEnabled else { return }
        let clock = ContinuousClock()
        let h = try await DaemonHarness.make()
        let server = try #require(h.host.server)

        // Create slow client via socketpair with SO_SNDBUF = 16KB
        var slowPair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &slowPair) == 0)
        let slowServerChannel = LineChannel(socket: slowPair[0])
        Self.setSocketBuffer(slowPair[0], option: SO_SNDBUF, bytes: 16 * 1024)
        Self.setSocketBuffer(slowPair[1], option: SO_RCVBUF, bytes: 16 * 1024)
        server.accept(slowServerChannel, origin: .local)

        let slowClientChannel = LineChannel(socket: slowPair[1])
        try slowClientChannel.send(.hello(Hello(clientID: UUID())))
        for await line in slowClientChannel.lines {
            if case .live = try? ProtocolMessage.decode(line) { break }
        }

        // Create healthy client
        var healthyPair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &healthyPair) == 0)
        let healthyServerChannel = LineChannel(socket: healthyPair[0])
        server.accept(healthyServerChannel, origin: .local)
        let healthyClientChannel = LineChannel(socket: healthyPair[1])
        try healthyClientChannel.send(.hello(Hello(clientID: UUID())))
        for await line in healthyClientChannel.lines {
            if case .live = try? ProtocolMessage.decode(line) { break }
        }

        // Actually stall reading on slowPair[1] by NOT reading from slowPair[1] directly!
        // Note: slowClientChannel has a readLoop thread that keeps draining slowPair[1]!
        // To genuinely stall the kernel socket buffer, connect a raw fd without a readLoop!
        slowClientChannel.close()
        try await waitUntil { server.clientCount == 1 }

        var stalledPair: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &stalledPair) == 0)
        let stalledServerChannel = LineChannel(socket: stalledPair[0])
        Self.setSocketBuffer(stalledPair[0], option: SO_SNDBUF, bytes: 16 * 1024)
        Self.setSocketBuffer(stalledPair[1], option: SO_RCVBUF, bytes: 16 * 1024)
        server.accept(stalledServerChannel, origin: .local)

        // Manually perform hello + drain initial snapshot/live on stalledPair[1] OFF @MainActor, then STOP reading for 350ms
        let stalledReadFD = stalledPair[1]
        var helloData = try ProtocolMessage.encode(.hello(Hello(clientID: UUID())))
        helloData.append(0x0A)
        let handshakeDone = Task.detached { [helloData] in
            _ = helloData.withUnsafeBytes { Darwin.write(stalledReadFD, $0.baseAddress, $0.count) }
            var handshakeBuf = Data()
            var tmp = [UInt8](repeating: 0, count: 64 * 1024)
            var gotLive = false
            while !gotLive {
                let n = tmp.withUnsafeMutableBytes { Darwin.read(stalledReadFD, $0.baseAddress, $0.count) }
                guard n > 0 else { break }
                handshakeBuf.append(contentsOf: tmp[0..<n])
                while let nl = handshakeBuf.firstIndex(of: 0x0A) {
                    let line = Data(handshakeBuf[handshakeBuf.startIndex..<nl])
                    handshakeBuf.removeSubrange(handshakeBuf.startIndex...nl)
                    if case .live = try? ProtocolMessage.decode(line) { gotLive = true }
                }
            }
        }
        await handshakeDone.value
        try await waitUntil { server.clientCount == 2 }

        // Schedule unblocking the stalled reader after 350ms so even BEFORE (blocking) completes cleanly!
        let unblocker = Task.detached {
            try? await Task.sleep(for: .milliseconds(350))
            var drainBuf = [UInt8](repeating: 0, count: 64 * 1024)
            var pfd = pollfd(fd: stalledReadFD, events: Int16(POLLIN), revents: 0)
            let deadline = ContinuousClock.now + .milliseconds(400)
            while ContinuousClock.now < deadline {
                let ready = poll(&pfd, 1, 50)
                if ready <= 0 { break }
                let n = drainBuf.withUnsafeMutableBytes { Darwin.read(stalledReadFD, $0.baseAddress, $0.count) }
                if n <= 0 { break }
            }
        }

        // Start a healthy reader task waiting for the sentinel event
        let sentinelPath = "/tmp/sentinel-healthy-delivery"
        let healthyDelivered = Task.detached { () -> ContinuousClock.Instant? in
            for await line in healthyClientChannel.lines {
                if case .event(.worktreeRemoving(let path)) = try? ProtocolMessage.decode(line), path == sentinelPath {
                    return ContinuousClock.now
                }
            }
            return nil
        }

        // Build a ~4 KB LiveState payload so 40 broadcasts = ~160 KB (far exceeds 16KB SO_SNDBUF + 16KB SO_RCVBUF)
        var bigLive = LiveState()
        for i in 1...40 {
            var agent = LiveAgent()
            agent.isRunning = true
            agent.queuedMessages = [String(repeating: "queued-message-padding-", count: 3)]
            bigLive.agents[Int64(i)] = agent
        }

        let bcastStart = clock.now
        for _ in 0..<40 {
            server.broadcast(.live(bigLive))
        }
        server.broadcast(.event(.worktreeRemoving(path: sentinelPath)))
        let mainActorBroadcastMS = Self.ms(clock.now - bcastStart)

        let deliveredAt = await healthyDelivered.value
        let healthyDeliveryMS = deliveredAt.map { Self.ms($0 - bcastStart) } ?? -1

        await unblocker.value
        Darwin.close(stalledReadFD)
        healthyClientChannel.close()
        await h.cleanUp()

        print("BENCH slow_client_mainactor_broadcast_ms=\(String(format: "%.2f", mainActorBroadcastMS))")
        print("BENCH healthy_client_delivery_ms=\(String(format: "%.2f", healthyDeliveryMS))")
    }

    @Test func benchmarkChangeLogAndReplicaApply() throws {
        guard Self.isEnabled else { return }
        let clock = ContinuousClock()
        let root = DaemonTestPaths.shortDirectory("cr")
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appending(path: "source.sqlite")
        let db = try AppDatabase.open(at: dbURL)
        let changeLog = ChangeLog(database: db, retention: 10_000)
        let now = Date()
        let project = try db.openProject(at: root.appending(path: "repo"))
        let chat = try db.insert(Chat(
            projectId: project.id!, title: "Bench", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let text = String(repeating: "Benchmark message payload for changelog and replica apply. ", count: 6)
        try db.writer.write { conn in
            for i in 0..<500 {
                var msg = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "M\(i): \(text)", createdAt: now)
                try msg.insert(conn)
            }
        }
        changeLog.waitUntilFlushed()

        // Measure ChangeLog 500-row read + encode to wire JSON (20 iterations averaged)
        let iterations = 20
        let clStart = clock.now
        for _ in 0..<iterations {
            if let framed = try changeLog.encodedChangesFrame(after: 0, limit: 500) {
                _ = framed.frame.count
            }
        }
        let clAvgMS = Self.ms(clock.now - clStart) / Double(iterations)
        print("BENCH changelog_500_encode_ms=\(String(format: "%.2f", clAvgMS))")

        let sampleChanges = try changeLog.changes(after: 0, limit: 500)

        // Prepare replica DB
        let replica = try ReplicaDatabase(
            url: root.appending(path: "replica.sqlite"),
            stateURL: root.appending(path: "replica.json"),
            daemonID: UUID()
        )
        // Snapshot empty schema first
        let snapFile = root.appending(path: "snap.sqlite")
        let snapQueue = try DatabaseQueue(path: snapFile.path)
        try db.writer.backup(to: snapQueue)
        try snapQueue.write { conn in try conn.execute(sql: "DELETE FROM chatMessage") }
        try snapQueue.close()
        try replica.applySnapshot(file: snapFile, seq: 0)

        // Measure ReplicaDatabase.apply for 500-row single batch
        let apply500Start = clock.now
        try replica.apply(sampleChanges, seq: sampleChanges.last?.seq ?? 500)
        let apply500MS = Self.ms(clock.now - apply500Start)
        print("BENCH replica_apply_500_batch_ms=\(String(format: "%.2f", apply500MS))")

        // Measure ReplicaDatabase.apply for 100 small batches (1 row each)
        let smallRows = Array(sampleChanges.prefix(100))
        let apply100Start = clock.now
        for (idx, row) in smallRows.enumerated() {
            try replica.apply([row], seq: Int64(1000 + idx))
        }
        let apply100MS = Self.ms(clock.now - apply100Start)
        try replica.close()
        print("BENCH replica_apply_100_small_batches_ms=\(String(format: "%.2f", apply100MS))")
    }
}
