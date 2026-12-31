import Darwin
import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct ProjectSyncTests {
    @Test func aReplicaBehindTheAppSyncsUntilItsProjectsReload() {
        #expect(sync(.connecting) == .connecting)
        #expect(sync(.disconnected("closed")) == .connecting)
        #expect(sync(.syncing) == .copying(nil))
        #expect(sync(.syncing, progress: 0.5) == .copying(0.5))
        #expect(sync(.connected, isReplicaBehind: false) == .copying(nil))
    }

    @Test func nothingSyncsOnceAnOlderDaemonIsConnectedOrTheConnectionEnds() {
        #expect(sync(.connected) == nil)
        #expect(sync(.idle) == nil)
        #expect(sync(.refused("too old", .daemonTooOld)) == nil)
    }

    @Test func theStatusShowsWholePercentsOnceTheSizeIsKnown() {
        #expect(ProjectSync.connecting.status == "Connecting to Orbit…")
        #expect(ProjectSync.copying(nil).status == "Syncing your projects…")
        #expect(ProjectSync.copying(0.429).status == "Syncing your projects… 42%")
        #expect(ProjectSync.copying(1).status == "Syncing your projects… 100%")
    }

    @Test func theClientReportsHowMuchOfTheSnapshotArrivedAndForgetsItWhenTheChannelCloses() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "project-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var sockets: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        let daemon = LineChannel(socket: sockets[0])
        let clientSocket = sockets[1]
        let client = DaemonClient(transport: .custom { LineChannel(socket: clientSocket) }, replicasDirectory: directory)
        client.backoff = [.seconds(60)]
        client.start()
        defer { client.stop() }

        try daemon.send(.welcome(Welcome(
            daemon: DaemonIdentity(id: UUID(), name: "Test"), protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion
        )))
        try daemon.send(.snapshotBegin(SnapshotHeader(seq: 1, size: 200)))
        try await waitUntil { client.snapshotProgress == 0 }
        try daemon.send(.snapshotChunk(SnapshotChunk(data: Data(count: 50))))
        try await waitUntil { client.snapshotProgress == 0.25 }
        #expect(client.snapshotProgress == 0.25)
        #expect(client.state == .syncing)

        daemon.close()
        try await waitUntil { client.snapshotProgress == nil }
        #expect(client.snapshotProgress == nil)
    }

    private func sync(_ state: DaemonConnectionState, progress: Double? = nil, isReplicaBehind: Bool = true) -> ProjectSync? {
        ProjectSync(state: state, progress: progress, isReplicaBehind: isReplicaBehind)
    }
}
