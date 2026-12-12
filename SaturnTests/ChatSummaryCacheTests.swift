import Foundation
import Observation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
@Suite("Chat summary cache")
struct ChatSummaryCacheTests {
    @Test func sidebarRecomputesBetweenRevisionsQueryOnce() async throws {
        let (app, connection) = try Self.app()
        let workspace = app.local
        let project = try #require(workspace.openProjects.first)
        let projectID = try #require(project.id)
        let chat = Chat(id: 1, projectId: projectID, title: "Task", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)

        for _ in 0..<50 {
            _ = workspace.chatSummaries()
            _ = workspace.summary(of: chat)
            _ = workspace.mainChat(in: project)
            _ = workspace.archivedChats(in: project)
            _ = workspace.commanderBadge(in: project)
            _ = workspace.lastUsed(project)
            _ = app.chatSummaries()
        }

        #expect(workspace.derived.builds[DerivedKey.chatSummaries] == 1)
        #expect(workspace.derived.builds[DerivedKey.summaryIndex] == 1)
        #expect(workspace.derived.builds[DerivedKey.chats(projectID)] == 1)
        #expect(workspace.derived.builds[DerivedKey.mainChat(projectID)] == 1)
        #expect(workspace.derived.builds[DerivedKey.commanderBadge(projectID)] == 1)
        #expect(app.derived.builds[DerivedKey.chatSummaries] == 1)

        try await Self.bumpRevision(connection)
        for _ in 0..<50 { _ = workspace.chatSummaries() }
        #expect(workspace.derived.builds[DerivedKey.chatSummaries] == 2)

        app.chatRevision += 1
        for _ in 0..<50 { _ = workspace.chatSummaries() }
        #expect(workspace.derived.builds[DerivedKey.chatSummaries] == 3)
    }

    @Test func cachedReadsStillRegisterObservation() async throws {
        let (app, connection) = try Self.app()
        let workspace = app.local
        _ = workspace.chatSummaries()

        let fired = Fired()
        withObservationTracking { _ = workspace.chatSummaries() } onChange: { fired.mark() }
        try await Self.bumpRevision(connection)

        #expect(fired.value)
    }

    @Test func aChangedSourceRebuildsEvenWithTheSameStamp() {
        let cache = DerivedCache()
        let source = Source()
        let read = { cache.value("key", stamp: 0) { source.value } }

        #expect(read() == 0)
        source.value = 7
        #expect(read() == 7)
        #expect(read() == 7)
        #expect(cache.builds["key"] == 2)
    }

    static func app() throws -> (AppModel, DaemonConnection) {
        let root = FileManager.default.temporaryDirectory.appending(path: "summary-cache-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let replica = try ReplicaDatabase(url: root.appending(path: "replica.sqlite"), stateURL: root.appending(path: "state.json"), daemonID: UUID())
        try replica.apply([project()], seq: 1)
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        return (AppModel(connection: connection, clientPaths: paths, daemonPaths: paths), connection)
    }

    static func bumpRevision(_ connection: DaemonConnection) async throws {
        let start = connection.revision
        let seq = (connection.replica.seq ?? 1) + 1
        try connection.replica.apply([project(name: "Cache \(seq)", seq: seq)], seq: seq)
        let deadline = ContinuousClock.now + .seconds(5)
        while connection.revision == start {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func project(name: String = "Cache", seq: Int64 = 1) -> RowChange {
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        return RowChange(seq: seq, table: "project", op: .upsert, rowID: 1, row: [
            "id": .integer(1), "name": .text(name), "path": .text("/cache"), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp,
        ])
    }
}

@MainActor
@Observable
private final class Source {
    var value = 0
}

private final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    var value: Bool { lock.withLock { fired } }
    func mark() { lock.withLock { fired = true } }
}
