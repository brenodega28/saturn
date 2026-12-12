import Foundation
import GRDB
import Observation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct RevisionCoalescingTests {
    @Test func aBurstOfReplicaWritesBumpsAtMostTwiceAndShowsTheLastWrite() async throws {
        let (connection, _) = try DaemonConnectionPendingTests.connection()
        try await Self.waitForQuiet(connection)
        let recorder = RevisionRecorder(connection: connection) { try $0.database.writer.read { db in try Int.fetchOne(db, sql: "SELECT CAST(name AS INTEGER) FROM project WHERE id = 1") } }

        for n in 1...100 {
            try connection.replica.apply([Self.projectNamed(n)], seq: Int64(n))
        }
        try await Self.waitForQuiet(connection)

        #expect((1...2).contains(recorder.seen.count))
        #expect(recorder.seen.last == 100)
    }

    @Test func directReplicaChangesShareOneTrailingBump() async throws {
        let (connection, _) = try DaemonConnectionPendingTests.connection()
        try await Self.waitForQuiet(connection)
        let start = connection.revision

        for _ in 1...100 { connection.replicaChanged() }
        #expect(connection.revision == start + 1)
        try await Self.waitForQuiet(connection)

        #expect(connection.revision == start + 2)
    }

    @Test func aChangeAfterTheWindowBumpsImmediately() async throws {
        let (connection, _) = try DaemonConnectionPendingTests.connection()
        connection.revisionWindow = .milliseconds(20)
        try await Self.waitForQuiet(connection)
        let start = connection.revision

        connection.replicaChanged()
        try await Task.sleep(for: .milliseconds(40))
        connection.replicaChanged()

        #expect(connection.revision == start + 2)
    }

    @Test func settlingAnActionBumpsWithoutWaiting() async throws {
        let (connection, _) = try DaemonConnectionPendingTests.connection()
        try await Self.waitForQuiet(connection)
        connection.replicaChanged()
        let start = connection.revision
        #expect(connection.beginAction("finish:1"))
        connection.endAction("finish:1", succeeded: true)

        connection.replicaChanged()

        #expect(connection.revision == start + 1)
        #expect(!connection.isPending("finish:1"))
    }

    static func projectNamed(_ n: Int) -> RowChange {
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        return RowChange(seq: Int64(n), table: "project", op: .upsert, rowID: 1, row: [
            "id": .integer(1), "name": .text("\(n)"), "path": .text("/burst"), "isOpen": .integer(1), "createdAt": stamp, "lastOpenedAt": stamp,
        ])
    }

    static func waitForQuiet(_ connection: DaemonConnection) async throws {
        var last = connection.revision
        var quietSince = ContinuousClock.now
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now - quietSince < .milliseconds(300) {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
            if connection.revision != last {
                last = connection.revision
                quietSince = .now
            }
        }
    }
}

@MainActor
final class RevisionRecorder {
    private(set) var seen: [Int?] = []
    private let connection: DaemonConnection
    private let read: (DaemonConnection) throws -> Int?

    init(connection: DaemonConnection, read: @escaping (DaemonConnection) throws -> Int?) {
        self.connection = connection
        self.read = read
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = connection.revision
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                seen.append(try? read(connection))
                observe()
            }
        }
    }
}
