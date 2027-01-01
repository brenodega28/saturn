import Foundation
import Testing
@testable import Saturn
@testable import SaturnCore

@MainActor
@Suite("Commands and replies on the wire")
struct DaemonWireTests {
    @Test func explorerCommandsSendTheirNameAndProjectID() async throws {
        let daemon = try await StubDaemon.connected(replies: ["explorer.generate": #"{"started":true}"#, "explorer.cancel": "{}"])

        await daemon.workspace.generateExplorer(projectID: 5)
        await daemon.workspace.cancelExplorer(projectID: 6)

        #expect(try daemon.arguments(of: "explorer.generate") == [["projectID": 5]])
        #expect(try daemon.arguments(of: "explorer.cancel") == [["projectID": 6]])
        #expect(daemon.app.alert == nil)
    }

    @Test func updateSpecWorkerSendsEveryField() async throws {
        let daemon = try await StubDaemon.connected(replies: ["chat.updateSpecWorker": #"{"version":1,"criteria":2}"#])

        daemon.workspace.updateSpecWorker(for: Self.task(id: 7), draftId: "d1", taskKey: "t1", index: 2, role: "checker", model: "haiku")
        try await daemon.waitForReply(to: "chat.updateSpecWorker")

        #expect(try daemon.arguments(of: "chat.updateSpecWorker") == [
            ["chatID": 7, "draftID": "d1", "taskKey": "t1", "index": 2, "role": "checker", "model": "haiku"],
        ])
        #expect(daemon.app.alert == nil)
    }

    @Test func updateSpecWorkerLeavesOutUnsetFields() async throws {
        let daemon = try await StubDaemon.connected(replies: ["chat.updateSpecWorker": #"{"version":1,"criteria":2}"#])

        daemon.workspace.updateSpecWorker(for: Self.task(id: 7), index: 0)
        try await daemon.waitForReply(to: "chat.updateSpecWorker")

        #expect(try daemon.arguments(of: "chat.updateSpecWorker") == [["chatID": 7, "index": 0]])
    }

    @Test func stopTaskSendsTheChatID() async throws {
        let daemon = try await StubDaemon.connected(replies: ["chat.stopTask": #"{"stoppedAt":"2023-11-14T22:13:20Z"}"#])

        daemon.workspace.stopTask(Self.task(id: 9))
        try await daemon.waitForReply(to: "chat.stopTask")

        #expect(try daemon.arguments(of: "chat.stopTask") == [["chatID": 9]])
        #expect(daemon.app.alert == nil)
    }

    @Test func explorerSnapshotKeepsEveryField() async throws {
        let daemon = try await StubDaemon.connected(replies: ["explorer.get": Self.snapshot])

        let snapshot = try await daemon.workspace.explorer(for: 5)

        #expect(try daemon.arguments(of: "explorer.get") == [["projectID": 5]])
        #expect(snapshot.commit == "abc")
        #expect(snapshot.generatedAt == Date(timeIntervalSince1970: 500))
        #expect(snapshot.model == "sonnet")
        #expect(snapshot.baseHead == "def")
        #expect(snapshot.outOfDate)
        #expect(snapshot.items.map(\.id) == ["api", "api/Refund"])

        let full = try #require(snapshot.items.last)
        #expect(full.parentId == "api")
        #expect(full.part == "api")
        #expect(full.level.rawValue == "item")
        #expect(full.kind == "model")
        #expect(full.kindLabel == "Model")
        #expect(full.tone.rawValue == "build")
        #expect(full.name == "Refund")
        #expect(full.sub == "money back")
        #expect(full.path == "refunds/models.py")
        #expect(full.line == 12)
        #expect(full.files == ["refunds/models.py"])
        #expect(full.fileHashes == ["refunds/models.py": "h1"])
        #expect(full.notes == "## Notes")
        #expect(full.links.map(\.to) == ["api", "db"])
        #expect(full.links.map(\.label) == ["part of", nil])
        #expect(full.updatedAt == Date(timeIntervalSince1970: 501))

        #expect(full.page.about == "Stores refunds")
        #expect(full.page.stats.map(\.k) == ["Fields"])
        #expect(full.page.stats.map(\.v) == ["8"])
        #expect(full.page.sections.map(\.id) == ["fields", "rules", "why", "usage"])
        #expect(full.page.sections.map(\.title) == ["Fields", "Rules", "Why", "Usage"])
        #expect(full.page.sections.map(\.kind.rawValue) == ["table", "list", "text", "code"])
        #expect(full.page.sections[0].columns == ["Field", "Type"])
        #expect(full.page.sections[0].rows == [["amount", "int"]])
        #expect(full.page.sections[1].items == ["Never above the total"])
        #expect(full.page.sections.map(\.text) == [nil, nil, "Because", "refund()"])
        #expect(full.page.usedBy.map(\.itemId) == ["api"])
        #expect(full.page.usedBy.map(\.how) == ["creates refunds"])
        #expect(full.page.storedIn?.name == "Postgres")
        #expect(full.page.storedIn?.detail == "table refunds")

        #expect(full.work.map(\.taskId) == [142, 143])
        #expect(full.work.map(\.title) == ["Refunds v2", "Refunds"])
        #expect(full.work.map(\.status) == [.running, .done])
        #expect(full.work.map(\.stage) == ["Building", "Done"])
        #expect(full.work.map(\.change.rawValue) == ["new", "changed"])
        #expect(full.work.map(\.at) == [Date(timeIntervalSince1970: 502), Date(timeIntervalSince1970: 503)])

        let bare = try #require(snapshot.items.first)
        #expect(bare.parentId == nil && bare.sub == nil && bare.path == nil && bare.line == nil)
        #expect(bare.files.isEmpty && bare.fileHashes.isEmpty && bare.links.isEmpty && bare.work.isEmpty)
        #expect(bare.page.stats.isEmpty && bare.page.sections.isEmpty && bare.page.usedBy.isEmpty && bare.page.storedIn == nil)
    }

    @Test func aSnapshotOfAnUnmappedProjectHasNoItems() async throws {
        let daemon = try await StubDaemon.connected(replies: ["explorer.get": #"{"baseHead":"def","outOfDate":false,"items":[]}"#])

        let snapshot = try await daemon.workspace.explorer(for: 5)

        #expect(snapshot.commit == nil && snapshot.generatedAt == nil && snapshot.model == nil)
        #expect(snapshot.items.isEmpty)
    }

    @Test(arguments: [#""level":"module""#, #""tone":"loud""#])
    func anUnknownLevelOrToneFailsTheSnapshot(field: String) async throws {
        let name = field.contains("level") ? #""level":"root""# : #""tone":"neutral""#
        let daemon = try await StubDaemon.connected(replies: ["explorer.get": Self.snapshot.replacingOccurrences(of: name, with: field)])

        await #expect(throws: DecodingError.self) { _ = try await daemon.workspace.explorer(for: 5) }
    }

    @Test(arguments: ["mapping", "writing", "saving"])
    func theLiveRunReachesTheWorkspace(phase: String) async throws {
        let run = #"{"phase":"\#(phase)","done":3,"total":9,"startedAt":"1970-01-01T00:08:20Z","error":"boom","recent":[{"at":"1970-01-01T00:08:21Z","tool":"Bash","detail":"git ls-files"}]}"#
        let daemon = try await StubDaemon.connected(live: #"{"explorers":{"5":\#(run)}}"#)

        let live = try #require(daemon.workspace.explorerRun(for: 5))

        #expect(live.phase.rawValue == phase)
        #expect(live.done == 3 && live.total == 9)
        #expect(live.startedAt == Date(timeIntervalSince1970: 500))
        #expect(live.error == "boom")
        #expect(live.recent.map(\.at) == [Date(timeIntervalSince1970: 501)])
        #expect(live.recent.map(\.tool) == ["Bash"])
        #expect(live.recent.map(\.detail) == ["git ls-files"])
        #expect(daemon.workspace.explorerRun(for: 6) == nil)
    }

    @Test func anUnknownLivePhaseShowsNoRun() async throws {
        let daemon = try await StubDaemon.connected(live: #"{"explorers":{"5":{"phase":"linking","done":0,"total":1,"startedAt":"1970-01-01T00:08:20Z"}}}"#)

        #expect(daemon.workspace.explorerRun(for: 5) == nil)
    }

    static func task(id: Int64) -> Chat {
        Chat(id: id, projectId: 1, title: "Task", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
    }

    static let snapshot = """
    {"commit":"abc","generatedAt":"1970-01-01T00:08:20Z","model":"sonnet","baseHead":"def","outOfDate":true,"items":[
      {"projectId":5,"id":"api","part":"api","level":"root","kind":"root","kindLabel":"Part","tone":"neutral","name":"api",
       "files":[],"fileHashes":{},"notes":"","page":{"about":"","stats":[],"sections":[],"usedBy":[]},"links":[],
       "updatedAt":"1970-01-01T00:08:21Z","work":[]},
      {"projectId":5,"id":"api/Refund","parentId":"api","part":"api","level":"item","kind":"model","kindLabel":"Model","tone":"build",
       "name":"Refund","sub":"money back","path":"refunds/models.py","line":12,"files":["refunds/models.py"],
       "fileHashes":{"refunds/models.py":"h1"},"notes":"## Notes",
       "page":{"about":"Stores refunds","stats":[{"k":"Fields","v":"8"}],
         "sections":[
           {"id":"fields","title":"Fields","kind":"table","columns":["Field","Type"],"rows":[["amount","int"]]},
           {"id":"rules","title":"Rules","kind":"list","items":["Never above the total"]},
           {"id":"why","title":"Why","kind":"text","text":"Because"},
           {"id":"usage","title":"Usage","kind":"code","text":"refund()"}],
         "usedBy":[{"itemId":"api","how":"creates refunds"}],"storedIn":{"name":"Postgres","detail":"table refunds"}},
       "links":[{"to":"api","label":"part of"},{"to":"db"}],"updatedAt":"1970-01-01T00:08:21Z",
       "work":[
         {"taskId":142,"title":"Refunds v2","status":"running","stage":"Building","change":"new","at":"1970-01-01T00:08:22Z"},
         {"taskId":143,"title":"Refunds","status":"done","stage":"Done","change":"changed","at":"1970-01-01T00:08:23Z"}]}
    ]}
    """
}

@MainActor
private final class StubDaemon {
    let app: AppModel
    var workspace: DaemonWorkspace { app.local }
    private let connection: DaemonConnection
    private let listener: SocketListener
    private let log: CommandLog
    private let root: URL

    private init(root: URL, app: AppModel, connection: DaemonConnection, listener: SocketListener, log: CommandLog) {
        self.root = root
        self.app = app
        self.connection = connection
        self.listener = listener
        self.log = log
    }

    deinit {
        listener.stop()
        try? FileManager.default.removeItem(at: root)
    }

    static func connected(replies: [String: String] = [:], live: String = "{}") async throws -> StubDaemon {
        let root = URL(fileURLWithPath: "/tmp/sw-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let identity = DaemonIdentity(id: UUID(), name: "Stub")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(LiveState.self, from: Data(live.utf8))
        let log = CommandLog()
        let socket = root.appending(path: "d.sock")
        let listener = try SocketListener(path: socket.path) { descriptor in
            let channel = LineChannel(socket: descriptor)
            Task {
                for await line in channel.lines {
                    switch try? ProtocolMessage.decode(line) {
                    case .hello:
                        try? channel.send(.welcome(Welcome(daemon: identity, protocolVersion: SaturnProtocol.version, buildVersion: "stub")))
                        try? channel.send(.live(state))
                    case .command(let envelope):
                        log.append(envelope)
                        let reply = replies[envelope.name].map { Data($0.utf8) }
                        let failure = CommandFailure(code: .unknownCommand, message: "No stub reply for \(envelope.name)")
                        try? channel.send(.result(ResultEnvelope(id: envelope.id, ok: reply, error: reply == nil ? failure : nil)))
                    default:
                        break
                    }
                }
            }
        }
        let client = DaemonClient(transport: .socket(socket), replicasDirectory: root, knownDaemon: identity)
        let replica = try #require(client.replica)
        try replica.apply([], seq: 1)
        let connection = DaemonConnection(client: client, replica: replica)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        connection.start()
        try await client.waitUntilConnected()
        return StubDaemon(root: root, app: app, connection: connection, listener: listener, log: log)
    }

    func arguments(of name: String) throws -> [NSDictionary] {
        try log.envelopes.filter { $0.name == name }.map { envelope in
            try #require(try JSONSerialization.jsonObject(with: envelope.args) as? NSDictionary)
        }
    }

    func waitForReply(to name: String) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !log.envelopes.contains(where: { $0.name == name }) || !connection.pendingActions.isEmpty {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class CommandLog: @unchecked Sendable {
    private let lock = NSLock()
    private var received: [CommandEnvelope] = []

    var envelopes: [CommandEnvelope] { lock.withLock { received } }
    func append(_ envelope: CommandEnvelope) { lock.withLock { received.append(envelope) } }
}
