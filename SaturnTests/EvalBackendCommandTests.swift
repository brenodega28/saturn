#if DEBUG
import Darwin
import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct EvalBackendCommandTests {
    @Test func metricsAsksForTheChosenProjectAndRange() async throws {
        let daemon = try await FakeEvalDaemon.connected()
        defer { daemon.close() }
        let report = EvalSample.report(EvalSample.machine("a"), projects: [EvalSample.project(7)])
        try daemon.reply(to: EvalCommands.Metrics.self, with: report)
        let since = EvalSample.origin
        let until = since.addingTimeInterval(3_600)
        let project = EvalProjectKey(daemonID: daemon.app.local.id.uuidString, projectID: 7)

        let chosen = try await daemon.backend.metrics(EvalMetricsQuery(project: project, since: since, until: until))
        let all = try await daemon.backend.metrics(EvalMetricsQuery(project: nil, since: since, until: until))

        #expect(chosen == [report])
        #expect(all == [report])
        try daemon.expectReceived([
            EvalCommands.Metrics(projectID: 7, since: since, until: until),
            EvalCommands.Metrics(projectID: nil, since: since, until: until),
        ])
    }

    @Test func casesEstimateAndRunCarryTheSaturnProjectPath() async throws {
        let daemon = try await FakeEvalDaemon.connected(saturnPath: "/code/saturn")
        defer { daemon.close() }
        let estimate = EvalEstimate(estimatedUSD: 12.5, estimatedMinutes: 30)
        try daemon.reply(to: EvalCommands.SuiteList.self, with: EvalCaseList(cases: EvalSample.cases()))
        try daemon.reply(to: EvalCommands.SuiteEstimate.self, with: estimate)
        try daemon.reply(to: EvalCommands.SuiteRun.self, with: EvalRunStarted(runID: "run-new"))

        #expect(try await daemon.backend.suiteCases() == EvalSample.cases())
        #expect(try await daemon.backend.estimate(caseIDs: ["r1", "b1"], repeats: 3) == estimate)
        #expect(try await daemon.backend.startRun(caseIDs: ["b1", "r2"], repeats: 2) == "run-new")

        try daemon.expectReceived([
            EvalCommands.SuiteList(repoPath: "/code/saturn"),
            EvalCommands.SuiteEstimate(caseIDs: ["r1", "b1"], repeats: 3, repoPath: "/code/saturn"),
            EvalCommands.SuiteRun(caseIDs: ["b1", "r2"], repeats: 2, repoPath: "/code/saturn"),
        ])
    }

    @Test func withoutASaturnProjectNoRepoPathIsSent() async throws {
        let daemon = try await FakeEvalDaemon.connected()
        defer { daemon.close() }
        try daemon.reply(to: EvalCommands.SuiteList.self, with: EvalCaseList(cases: []))

        #expect(try await daemon.backend.suiteCases().isEmpty)

        try daemon.expectReceived([EvalCommands.SuiteList(repoPath: nil)])
    }

    @Test func runHistoryResultsCancelAndExportNameTheRun() async throws {
        let daemon = try await FakeEvalDaemon.connected(saturnPath: "/code/saturn")
        defer { daemon.close() }
        let run = EvalSample.run("done")
        let paths = EvalExportResult(indexPath: "/i.html", resultsPath: "/r.json", versionsIndexPath: "/v.html")
        try daemon.reply(to: EvalCommands.SuiteRuns.self, with: [run])
        try daemon.reply(to: EvalCommands.SuiteResults.self, with: run)
        try daemon.reply(to: EvalCommands.SuiteCancel.self, with: Done())
        try daemon.reply(to: EvalCommands.SuiteExport.self, with: paths)

        #expect(try await daemon.backend.runs() == [run])
        #expect(try await daemon.backend.results("done") == run)
        try await daemon.backend.cancelRun("busy")
        #expect(try await daemon.backend.export(runID: "done", repoPath: "/elsewhere", version: "1.2.3") == paths)

        try daemon.expectReceived([
            EvalCommands.SuiteRuns(),
            EvalCommands.SuiteResults(runID: "done"),
            EvalCommands.SuiteCancel(runID: "busy"),
            EvalCommands.SuiteExport(runID: "done", repoPath: "/elsewhere", version: "1.2.3"),
        ])
    }

    @Test func aDaemonFailureReachesTheCaller() async throws {
        let daemon = try await FakeEvalDaemon.connected()
        defer { daemon.close() }

        await #expect(throws: FakeEvalDaemon.noReply) { try await daemon.backend.runs() }
        await #expect(throws: FakeEvalDaemon.noReply) {
            try await daemon.backend.metrics(EvalMetricsQuery(project: nil, since: EvalSample.origin, until: EvalSample.origin))
        }
    }
}

@MainActor
private final class FakeEvalDaemon {
    static let noReply = CommandFailure(code: .failed, message: "No reply set")

    let app: AppModel
    private(set) lazy var backend: any EvalBackend = app.evalBackend
    private let connection: DaemonConnection
    private let channel: LineChannel
    private var replies: [String: Data] = [:]
    private var received: [CommandEnvelope] = []

    private init(app: AppModel, connection: DaemonConnection, channel: LineChannel) {
        self.app = app
        self.connection = connection
        self.channel = channel
    }

    static func connected(saturnPath: String? = nil) async throws -> FakeEvalDaemon {
        let root = FileManager.default.temporaryDirectory.appending(path: "eval-daemon-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let identity = DaemonIdentity(id: UUID(), name: "Test Mac")
        let replicas = root.appending(path: "replicas", directoryHint: .isDirectory)
        let name = identity.id.uuidString.lowercased()
        let replica = try ReplicaDatabase(
            url: replicas.appending(path: "\(name).sqlite"), stateURL: replicas.appending(path: "\(name).json"), daemonID: identity.id
        )
        try replica.apply(saturnPath.map { [saturnProject(path: $0)] } ?? [], seq: 1)

        var sockets: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        let clientChannel = LineChannel(readDescriptor: sockets[0], writeDescriptor: sockets[0])
        let daemonChannel = LineChannel(readDescriptor: sockets[1], writeDescriptor: sockets[1])
        let client = DaemonClient(transport: .custom { clientChannel }, replicasDirectory: replicas, knownDaemon: identity)
        let connection = DaemonConnection(client: client, replica: replica)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let app = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)

        let daemon = FakeEvalDaemon(app: app, connection: connection, channel: daemonChannel)
        daemon.serve()
        connection.start()
        try await client.waitUntilConnected()
        return daemon
    }

    func reply<C: DaemonCommand>(to command: C.Type, with response: C.Response) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        replies[C.name] = try encoder.encode(response)
    }

    func expectReceived(_ expected: [any DaemonCommand], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let sent = try expected.map { try CommandCoding.envelope($0) }
        #expect(received.map(\.name) == sent.map(\.name), sourceLocation: sourceLocation)
        #expect(try received.map { try Self.arguments($0) } == sent.map { try Self.arguments($0) }, sourceLocation: sourceLocation)
    }

    func close() {
        connection.stop()
        channel.close()
    }

    private func serve() {
        Task { [weak self, channel] in
            for await line in channel.lines {
                switch try ProtocolMessage.decode(line) {
                case .hello: try channel.send(.live(LiveState()))
                case .command(let envelope): try self?.answer(envelope)
                default: break
                }
            }
        }
    }

    private func answer(_ envelope: CommandEnvelope) throws {
        if envelope.name.hasPrefix("eval.") { received.append(envelope) }
        let reply = Reply(id: envelope.id, ok: replies[envelope.name], error: replies[envelope.name] == nil ? Self.noReply : nil)
        try channel.send(.result(JSONDecoder().decode(ResultEnvelope.self, from: JSONEncoder().encode(reply))))
    }

    private struct Reply: Encodable {
        let id: UUID
        let ok: Data?
        let error: CommandFailure?
    }

    private static func arguments(_ envelope: CommandEnvelope) throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: envelope.args) as? NSDictionary)
    }

    private static func saturnProject(path: String) -> RowChange {
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        return RowChange(seq: 1, table: "project", op: .upsert, rowID: 1, row: [
            "id": .integer(1), "name": .text("Saturn"), "path": .text(path), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp,
        ])
    }
}
#endif
