import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite struct DaemonConnectionPendingTests {
    @Test func aRepeatedKeyWhilePendingSendsOneCommand() async throws {
        let (connection, sender) = try Self.connection()
        connection.settleTimeout = .milliseconds(30)
        let key = "approve:7"

        connection.perform("Couldn’t approve", key: key, RunCommands.Pause(runID: 7))
        connection.perform("Couldn’t approve", key: key, RunCommands.Pause(runID: 7))
        try await sender.waitForCalls(1)

        #expect(connection.isPending(key))
        connection.perform("Couldn’t approve", key: key, RunCommands.Pause(runID: 7))
        sender.release()
        try await Self.waitUntil { !connection.isPending(key) }

        #expect(sender.calls == 1)
    }

    @Test func differentKeysAndUnkeyedCallsAllSend() async throws {
        let (connection, sender) = try Self.connection()

        connection.perform("", key: "pause:1", RunCommands.Pause(runID: 1))
        connection.perform("", key: "pause:2", RunCommands.Pause(runID: 2))
        connection.perform("", RunCommands.Pause(runID: 3))
        connection.perform("", RunCommands.Pause(runID: 3))
        try await sender.waitForCalls(4)

        #expect(connection.pendingActions == ["pause:1", "pause:2"])
        sender.release()
    }

    @Test func aFailureClearsTheKeyAndReportsTheError() async throws {
        let (connection, sender) = try Self.connection()
        sender.failure = CommandFailure(code: .failed, message: "Daemon said no")
        var errors: [String] = []
        connection.onError = { title, error in errors.append("\(title): \(error.localizedDescription)") }

        connection.perform("Couldn’t answer", key: "answer:3", ApprovalCommands.Dismiss(requestID: 3))
        try await sender.waitForCalls(1)
        #expect(connection.isPending("answer:3"))
        sender.release()
        try await Self.waitUntil { !connection.isPending("answer:3") }

        #expect(errors.count == 1)
        #expect(errors.first?.hasPrefix("Couldn’t answer") == true)
        connection.perform("Couldn’t answer", key: "answer:3", ApprovalCommands.Dismiss(requestID: 3))
        try await sender.waitForCalls(2)
        sender.release()
    }

    @Test func aSuccessHoldsTheKeyUntilItSettles() async throws {
        let (connection, sender) = try Self.connection()
        let settle = SlowSender()
        connection.settleWait = { _ in try? await settle.send() }

        connection.perform("", key: "start:9", ChatCommands.StartProposal(messageID: 9))
        try await sender.waitForCalls(1)
        sender.release()
        try await settle.waitForCalls(1)

        #expect(sender.finished == 1)
        #expect(connection.isPending("start:9"))
        settle.release()
        try await Self.waitUntil { !connection.isPending("start:9") }
    }

    @Test func asyncCallersShareTheKeys() throws {
        let (connection, _) = try Self.connection()

        #expect(connection.beginAction("reopen:1"))
        #expect(!connection.beginAction("reopen:1"))
        #expect(connection.beginAction(nil))
        connection.endAction("reopen:1", succeeded: false)
        #expect(!connection.isPending("reopen:1"))
    }

    @Test func aDoubleClickAgainstTheDaemonSendsOneMessage() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        let client = try await h.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        connection.settleTimeout = .milliseconds(60)
        let project = try await connection.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let create = ChatCommands.Create(projectID: projectID, text: "Add a hello line")
        let start = try Self.userMessageCount(connection, projectID: projectID)

        connection.perform("", create)
        connection.perform("", create)
        try await Self.waitUntil { (try? Self.userMessageCount(connection, projectID: projectID)) == start + 2 }

        let key = "create:\(projectID)"
        connection.perform("Couldn’t send", key: key, create)
        connection.perform("Couldn’t send", key: key, create)
        #expect(connection.isPending(key))
        try await Self.waitUntil { !connection.isPending(key) }
        try await Task.sleep(for: .milliseconds(60))

        #expect(try Self.userMessageCount(connection, projectID: projectID) == start + 3)
        connection.stop()
        await h.cleanUp()
    }

    static func userMessageCount(_ connection: DaemonConnection, projectID: Int64) throws -> Int {
        try connection.database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM chatMessage WHERE projectId = ? AND kind = 'user'", arguments: [projectID]) ?? 0
        }
    }

    static func connection() throws -> (DaemonConnection, SlowSender) {
        let root = DaemonTestPaths.shortDirectory("dc")
        let replica = try ReplicaDatabase(url: root.appending(path: "replica.sqlite"), stateURL: root.appending(path: "state.json"), daemonID: UUID())
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let connection = DaemonConnection(client: client, replica: replica)
        let sender = SlowSender()
        connection.commandSender = { _ in try await sender.send() }
        return (connection, sender)
    }

    static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
final class SlowSender {
    var calls = 0
    var finished = 0
    var failure: Error?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func send() async throws {
        calls += 1
        await withCheckedContinuation { waiting.append($0) }
        finished += 1
        if let failure { throw failure }
    }

    func release() {
        let continuations = waiting
        waiting = []
        continuations.forEach { $0.resume() }
    }

    func waitForCalls(_ count: Int) async throws {
        try await DaemonConnectionPendingTests.waitUntil { calls >= count }
    }
}
