import Foundation
import GRDB
import Synchronization

public enum ClientOrigin: Sendable, Hashable {
    case local
    case remote(deviceID: UUID)

    public var isRemote: Bool {
        if case .remote = self { return true }
        return false
    }
}

@MainActor
public final class DaemonServer {
    public let socketPath: URL
    public private(set) var remoteAccess: RemoteAccessServer!
    var maxSessionQueuedBytes: Int = SessionWriter.defaultMaxQueuedBytes
    private weak var host: SaturnHost?
    private var listener: SocketListener?
    private var sessions: [UUID: ClientSession] = [:]
    private var changeListener: UUID?

    init(host: SaturnHost, socket: URL) throws {
        self.host = host
        self.socketPath = socket
        try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        let changeLog = host.changeLog
        changeListener = changeLog.addListener { [weak self] _ in
            Task { @MainActor in self?.pumpAll() }
        }
        listener = try SocketListener(path: socket.path) { [weak self] descriptor in
            Task { @MainActor in self?.accept(LineChannel(socket: descriptor)) }
        }
        remoteAccess = RemoteAccessServer(
            devicesFile: host.paths.remoteDevices,
            shutdownGracePeriod: host.options.remoteAccessShutdownGrace
        ) { [weak self] channel, deviceID in
            self?.accept(channel, origin: .remote(deviceID: deviceID))
        }
        if let settings = host.settings.remoteAccess, settings.enabled {
            Task { [weak self] in
                do {
                    try await self?.remoteAccess.start(port: settings.port)
                } catch {
                    FileHandle.standardError.write(Data("saturnd: Remote access didn’t start: \(error.localizedDescription)\n".utf8))
                }
            }
        }
    }

    public var clientCount: Int { sessions.values.filter(\.isStreaming).count }

    public func accept(_ channel: LineChannel, origin: ClientOrigin = .local) {
        guard let host else {
            channel.close()
            return
        }
        let session = ClientSession(host: host, channel: channel, origin: origin, maxQueuedBytes: maxSessionQueuedBytes)
        sessions[session.id] = session
        channel.whenClosed { [weak self] in
            Task { @MainActor in self?.sessions[session.id] = nil }
        }
        session.start()
    }

    func broadcast(_ message: ProtocolMessage) {
        let streaming = sessions.values.filter(\.isStreaming)
        guard !streaming.isEmpty else { return }
        guard let frame = try? LineChannel.frame(message) else { return }
        let key = Self.coalescingKey(for: message)
        for session in streaming {
            session.enqueue(frame, coalescingKey: key)
        }
    }

    private static func coalescingKey(for message: ProtocolMessage) -> CoalescingKey? {
        switch message {
        case .live:
            return .live
        case .event(.taskActivity(let taskId, _)):
            return .taskActivity(taskId)
        default:
            return nil
        }
    }

    func peerSession(daemon: DaemonID) -> ClientSession? {
        sessions.values.first { $0.peer?.id == daemon && $0.isHandshaken }
    }

    var peers: [DaemonIdentity] {
        sessions.values.filter(\.isHandshaken).compactMap(\.peer)
    }

    private func pumpAll() {
        for session in sessions.values where session.isStreaming {
            session.pump()
        }
    }

    func closeSessions(of deviceID: UUID) {
        for session in sessions.values where session.origin == .remote(deviceID: deviceID) {
            session.close()
        }
    }

    func stop() {
        remoteAccess.shutdown()
        listener?.stop()
        listener = nil
        if let changeListener { host?.changeLog.removeListener(changeListener) }
        let active = Array(sessions.values)
        sessions = [:]
        let deadline = Date().addingTimeInterval(0.025)
        for session in active {
            session.close(drainUntil: deadline)
        }
    }
}

enum CoalescingKey: Hashable, Sendable {
    case live
    case taskActivity(Int64)
}

final class SessionWriter: @unchecked Sendable {
    static let defaultMaxQueuedBytes = 8 * 1024 * 1024
    static let defaultBackpressureBytes = 2 * 1024 * 1024

    private struct Entry {
        var data: Data
        let key: CoalescingKey?
    }

    private let channel: LineChannel
    private let maxQueuedBytes: Int
    private let backpressureBytes: Int
    private let queue = DispatchQueue(label: "saturn.session-writer", qos: .userInitiated)
    private let condition = NSCondition()
    private var entries: [Entry] = []
    private var head = 0
    private var baseOffset = 0
    private var coalescableSlots: [CoalescingKey: Int] = [:]
    private var nonCoalescableBytes = 0
    private var draining = false
    private var drainingToClose = false
    private var closed = false

    init(
        channel: LineChannel,
        maxQueuedBytes: Int = SessionWriter.defaultMaxQueuedBytes,
        backpressureBytes: Int = SessionWriter.defaultBackpressureBytes
    ) {
        self.channel = channel
        self.maxQueuedBytes = maxQueuedBytes
        self.backpressureBytes = min(backpressureBytes, maxQueuedBytes)
        channel.whenClosed { [weak self] in
            self?.cancel()
        }
    }

    @discardableResult
    func enqueue(_ frame: Data, coalescingKey: CoalescingKey? = nil) -> Bool {
        var shouldCloseChannel = false
        var shouldStartDrain = false

        condition.lock()
        if closed || drainingToClose {
            condition.unlock()
            return false
        }
        if let key = coalescingKey, let slot = coalescableSlots[key] {
            entries[slot - baseOffset].data = frame
            condition.unlock()
            return true
        }
        if coalescingKey == nil, nonCoalescableBytes + frame.count > maxQueuedBytes {
            closed = true
            clearQueueLocked()
            condition.broadcast()
            shouldCloseChannel = true
            condition.unlock()
            if shouldCloseChannel { channel.close() }
            return false
        }
        let slot = baseOffset + entries.count
        entries.append(Entry(data: frame, key: coalescingKey))
        if let key = coalescingKey {
            coalescableSlots[key] = slot
        } else {
            nonCoalescableBytes += frame.count
        }
        if !draining {
            draining = true
            shouldStartDrain = true
        }
        condition.unlock()

        if shouldStartDrain {
            queue.async { [self] in drainLoop() }
        }
        return true
    }

    @discardableResult
    func enqueue(_ message: ProtocolMessage, coalescingKey: CoalescingKey? = nil) -> Bool {
        guard let frame = try? LineChannel.frame(message) else { return false }
        return enqueue(frame, coalescingKey: coalescingKey)
    }

    func enqueueBlocking(_ frame: Data) throws {
        var shouldStartDrain = false

        condition.lock()
        while !closed, !drainingToClose, nonCoalescableBytes >= backpressureBytes {
            condition.wait()
        }
        guard !closed, !drainingToClose else {
            condition.unlock()
            throw ChannelError.closed
        }
        entries.append(Entry(data: frame, key: nil))
        nonCoalescableBytes += frame.count
        if !draining {
            draining = true
            shouldStartDrain = true
        }
        condition.unlock()

        if shouldStartDrain {
            queue.async { [self] in drainLoop() }
        }
    }

    func enqueueBlocking(_ message: ProtocolMessage) throws {
        try enqueueBlocking(try LineChannel.frame(message))
    }

    func closeAfterDrain() {
        var closeNow = false
        condition.lock()
        if !closed {
            drainingToClose = true
            if !draining, head == entries.count {
                closed = true
                closeNow = true
            }
            condition.broadcast()
        }
        condition.unlock()
        if closeNow { channel.close() }
    }

    func close(drainUntil deadline: Date? = nil) {
        condition.lock()
        if !closed {
            if let deadline {
                drainingToClose = true
                while !closed, draining || head < entries.count {
                    if !condition.wait(until: deadline) { break }
                }
            }
            closed = true
            clearQueueLocked()
            condition.broadcast()
        }
        condition.unlock()
        channel.close()
    }

    func cancel() {
        condition.lock()
        if !closed {
            closed = true
            clearQueueLocked()
            condition.broadcast()
        }
        condition.unlock()
    }

    private func clearQueueLocked() {
        entries.removeAll(keepingCapacity: false)
        head = 0
        baseOffset = 0
        coalescableSlots.removeAll(keepingCapacity: false)
        nonCoalescableBytes = 0
    }

    private func drainLoop() {
        while true {
            condition.lock()
            if closed {
                draining = false
                condition.broadcast()
                condition.unlock()
                return
            }
            if head >= entries.count {
                draining = false
                let shouldClose = drainingToClose
                if shouldClose { closed = true }
                condition.broadcast()
                condition.unlock()
                if shouldClose { channel.close() }
                return
            }
            let entry = entries[head]
            head += 1
            if let key = entry.key {
                coalescableSlots.removeValue(forKey: key)
            } else {
                nonCoalescableBytes -= entry.data.count
                condition.broadcast()
            }
            if head == entries.count {
                entries.removeAll(keepingCapacity: entries.capacity <= 256)
                baseOffset += head
                head = 0
            } else if head > 64, head * 2 >= entries.count {
                entries.removeFirst(head)
                baseOffset += head
                head = 0
            }
            condition.unlock()

            do {
                try channel.sendRaw(entry.data)
            } catch {
                cancel()
                channel.close()
                return
            }
        }
    }
}

@MainActor
final class ClientSession {
    let id = UUID()
    let channel: LineChannel
    let origin: ClientOrigin
    private weak var host: SaturnHost?
    private let identity: DaemonIdentity
    private let database: AppDatabase
    private let writer: SessionWriter
    private let pumpState: PumpState
    private var files: [UUID: Task<Void, Never>] = [:]
    private(set) var isStreaming = false
    private(set) var isHandshaken = false
    private(set) var clientID: UUID?
    private(set) var peer: DaemonIdentity?
    private var pending: [UUID: CheckedContinuation<ResultEnvelope, Error>] = [:]

    init(
        host: SaturnHost,
        channel: LineChannel,
        origin: ClientOrigin = .local,
        maxQueuedBytes: Int = SessionWriter.defaultMaxQueuedBytes
    ) {
        self.host = host
        self.origin = origin
        self.identity = host.identity
        self.database = host.database
        self.channel = channel
        self.writer = SessionWriter(channel: channel, maxQueuedBytes: maxQueuedBytes)
        self.pumpState = PumpState(changeLog: host.changeLog, writer: writer, channel: channel)
    }

    func start() {
        Task { @MainActor [weak self, channel] in
            for await line in channel.lines {
                guard let self else { return }
                let message: ProtocolMessage
                do {
                    message = try ProtocolMessage.decode(line)
                } catch {
                    self.send(.refused(Refusal(code: .badRequest, message: "Orbit couldn’t read a message: \(error.localizedDescription)", daemonProtocolVersion: SaturnProtocol.version)))
                    continue
                }
                self.receive(message)
            }
            self?.closeFiles()
            self?.failPending()
        }
    }

    func send(envelope: CommandEnvelope) async throws -> ResultEnvelope {
        try await withCheckedThrowingContinuation { continuation in
            pending[envelope.id] = continuation
            do {
                let frame = try LineChannel.frame(.command(envelope))
                guard writer.enqueue(frame) else { throw ChannelError.closed }
            } catch {
                pending[envelope.id] = nil
                continuation.resume(throwing: error)
            }
        }
    }

    private func failPending() {
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: ChannelError.closed) }
    }

    func send(_ message: ProtocolMessage) {
        guard writer.enqueue(message) else {
            channel.close()
            return
        }
    }

    func enqueue(_ frame: Data, coalescingKey: CoalescingKey? = nil) {
        writer.enqueue(frame, coalescingKey: coalescingKey)
    }

    func close(drainUntil deadline: Date? = nil) {
        closeFiles()
        failPending()
        writer.close(drainUntil: deadline)
    }

    private func closeFiles() {
        files.values.forEach { $0.cancel() }
        files = [:]
    }

    func pump() {
        pumpState.pump()
    }

    private func receive(_ message: ProtocolMessage) {
        switch message {
        case .hello(let hello):
            handshake(hello)
        case .command(let envelope):
            guard isHandshaken else { return }
            Task { @MainActor [weak self] in
                guard let self, let host = self.host else { return }
                let result = await CommandCaller.$clientID.withValue(self.clientID) { await host.handle(envelope, origin: self.origin) }
                await self.pumpState.flushThenSend(.result(result))
            }
        case .file(let request):
            guard isHandshaken else { return }
            if origin.isRemote, !RemoteAccessPolicy.allows(file: request.kind) {
                send(.fileChunk(FileChunk(requestID: request.requestID, offset: request.offset, data: Data(), end: true, error: "A remote device can’t read this file.")))
                return
            }
            files[request.requestID]?.cancel()
            files[request.requestID] = stream(request)
        case .result(let result):
            pending.removeValue(forKey: result.id)?.resume(returning: result)
        case .fileCancel(let request):
            files.removeValue(forKey: request.requestID)?.cancel()
        case .bye:
            close()
        default:
            break
        }
    }

    private func handshake(_ hello: Hello) {
        guard !isHandshaken else { return }
        if hello.protocolVersion < SaturnProtocol.version {
            send(.refused(Refusal(
                code: .clientTooOld,
                message: "\(identity.name) runs a newer Orbit (protocol \(SaturnProtocol.version)) than this Mac’s app (protocol \(hello.protocolVersion)). Update Saturn on this Mac to connect.",
                daemonProtocolVersion: SaturnProtocol.version
            )))
            writer.closeAfterDrain()
            return
        }
        if hello.protocolVersion > SaturnProtocol.version {
            send(.refused(Refusal(
                code: .daemonTooOld,
                message: "Orbit on \(identity.name) is older (protocol \(SaturnProtocol.version)) than this app (protocol \(hello.protocolVersion)). Upgrade Orbit to connect.",
                daemonProtocolVersion: SaturnProtocol.version
            )))
            writer.closeAfterDrain()
            return
        }
        clientID = hello.clientID
        if origin == .local, let peer = hello.peer, peer.id == hello.clientID, peer.id != identity.id { self.peer = peer }
        send(.welcome(Welcome(
            daemon: identity, protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion,
            daemonVersion: SaturnProtocol.displayVersion(build: .own)
        )))
        isHandshaken = true
        if hello.clientID == OrbitProcess.probeClientID { return }
        let replicaMatchesSchema = hello.replicaSchema.map { $0 == AppDatabase.latestMigration } ?? true
        let resume = hello.daemonID == identity.id && replicaMatchesSchema ? hello.lastSeq : nil
        pumpState.begin(resumeFrom: resume, hadSeq: hello.lastSeq != nil, database: database) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.send(.live(self.host?.live ?? LiveState()))
                self.isStreaming = true
                self.pump()
            }
        }
    }

    private func stream(_ request: FileRequest) -> Task<Void, Never> {
        let url = host?.fileURL(for: request)
        let writer = writer
        return Task.detached {
            func chunk(offset: Int64, data: Data = Data(), end: Bool, error: String? = nil, caughtUp: Bool = false) -> Bool {
                let message = FileChunk(requestID: request.requestID, offset: offset, data: data, end: end, error: error, caughtUp: caughtUp)
                return (try? writer.enqueueBlocking(.fileChunk(message))) != nil
            }
            guard let url else {
                _ = chunk(offset: request.offset, end: true, error: "Unknown file")
                return
            }
            var offset = request.offset
            var announcedCatchUp = false
            while !Task.isCancelled {
                if let handle = try? FileHandle(forReadingFrom: url) {
                    defer { try? handle.close() }
                    let size = (try? handle.seekToEnd()).map { Int64($0) } ?? 0
                    if size < offset { offset = 0 }
                    try? handle.seek(toOffset: UInt64(offset))
                    while !Task.isCancelled, let data = try? handle.read(upToCount: 256 * 1024), !data.isEmpty {
                        guard chunk(offset: offset, data: data, end: false) else { return }
                        offset += Int64(data.count)
                    }
                } else if !request.follow {
                    _ = chunk(offset: offset, end: true, error: "The file doesn’t exist.")
                    return
                }
                guard request.follow else {
                    _ = chunk(offset: offset, end: true)
                    return
                }
                if !announcedCatchUp {
                    announcedCatchUp = true
                    guard chunk(offset: offset, end: false, caughtUp: true) else { return }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}

final class PumpState: Sendable {
    private let changeLog: ChangeLog
    private let writer: SessionWriter
    private let channel: LineChannel
    private let queue = DispatchQueue(label: "saturn.client-pump")
    private let sentSeq = Mutex<Int64?>(nil)

    init(changeLog: ChangeLog, writer: SessionWriter, channel: LineChannel) {
        self.changeLog = changeLog
        self.writer = writer
        self.channel = channel
    }

    func begin(resumeFrom seq: Int64?, hadSeq: Bool, database: AppDatabase, ready: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            do {
                if let seq, try changeLog.canResume(from: seq) {
                    sentSeq.withLock { $0 = seq }
                } else {
                    if hadSeq {
                        try writer.enqueueBlocking(.resync(ResyncNotice(oldestSeq: (try changeLog.oldestSeq()) ?? 0)))
                    }
                    try sendSnapshot(database: database)
                }
                drain()
                ready()
            } catch {
                channel.close()
            }
        }
    }

    private func sendSnapshot(database: AppDatabase) throws {
        changeLog.waitUntilFlushed()
        let seq = try changeLog.latestSeq()
        let file = FileManager.default.temporaryDirectory.appending(path: "saturnd-snapshot-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        }
        let destination = try DatabaseQueue(path: file.path)
        try database.writer.backup(to: destination)
        try destination.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "DELETE FROM changeLog")
            try LegacyReplicaTables.add(db)
            try db.execute(sql: "VACUUM")
        }
        try destination.close()
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Int64(try handle.seekToEnd())
        try handle.seek(toOffset: 0)
        try writer.enqueueBlocking(.snapshotBegin(SnapshotHeader(seq: seq, size: size)))
        while let data = try handle.read(upToCount: 512 * 1024), !data.isEmpty {
            try writer.enqueueBlocking(.snapshotChunk(SnapshotChunk(data: data)))
        }
        try writer.enqueueBlocking(.snapshotEnd(SnapshotHeader(seq: seq, size: size)))
        sentSeq.withLock { $0 = seq }
    }

    func pump() {
        queue.async { [self] in drain() }
    }

    func flushThenSend(_ message: ProtocolMessage) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                changeLog.waitUntilFlushed()
                drain()
                _ = writer.enqueue(message)
                continuation.resume()
            }
        }
    }

    private func drain() {
        guard var seq = sentSeq.withLock({ $0 }) else { return }
        do {
            while let batch = try changeLog.encodedChangesFrame(after: seq, limit: 500) {
                try writer.enqueueBlocking(batch.frame)
                seq = batch.lastSeq
                sentSeq.withLock { $0 = seq }
            }
        } catch {
            channel.close()
        }
    }
}

extension SaturnHost {
    func fileURL(for request: FileRequest) -> URL? {
        switch request.kind {
        case .transcript:
            return Int64(request.id).map(paths.transcript)
        case .agentFile:
            let parts = request.id.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, let agentID = Int64(parts[0]), !parts[1].contains("..") else { return nil }
            return paths.agentDirectory(agentID).appending(path: parts[1])
        case .attachment:
            guard !request.id.contains("/"), !request.id.contains("..") else { return nil }
            return paths.attachmentsDirectory.appending(path: request.id)
        case .specDraft:
            let parts = request.id.split(separator: "/").map(String.init)
            guard parts.count == 2, let projectId = Int64(parts[0]), let key = SpecKey(stem: parts[1]) else { return nil }
            return SpecStore(paths: paths).draftURL(projectId: projectId, taskId: key.taskId, draftId: key.draftId)
        case .evidence:
            guard let id = Int64(request.id), let evidence = try? database.writer.read({ db in try Evidence.fetchOne(db, id: id) }) else { return nil }
            if evidence.file.hasPrefix("/") { return URL(fileURLWithPath: evidence.file) }
            return paths.evidenceDirectory(runId: evidence.runId).appending(path: evidence.file)
        }
    }
}
