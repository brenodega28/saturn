import Foundation
import Testing
@testable import SaturnCore

@Suite struct ChatSettingOverridesTests {
    let stored = ChatSettings(mode: .spec, grill: .standard, model: "sonnet", effort: .medium)

    @Test func aPickShowsAtOnceAndIsPending() {
        var overrides = ChatSettingOverrides()

        _ = overrides.apply(.grill(.high), chatID: 1)

        #expect(overrides.settings(stored, chatID: 1, revision: 0).grill == .high)
        #expect(overrides.isPending(.grill, chatID: 1))
        #expect(!overrides.isPending(.mode, chatID: 1))
        #expect(overrides.settings(stored, chatID: 2, revision: 0) == stored)
    }

    @Test func aConfirmedPickStopsSpinningAndYieldsToTheNextRevision() {
        var overrides = ChatSettingOverrides()
        let ticket = overrides.apply(.mode(.vibe), chatID: 1)

        overrides.finish(ticket, succeeded: true, revision: 5)

        #expect(!overrides.isPending(.mode, chatID: 1))
        #expect(overrides.settings(stored, chatID: 1, revision: 5).mode == .vibe)
        #expect(overrides.settings(stored, chatID: 1, revision: 6).mode == .spec)
        overrides.prune(revision: 6)
        #expect(overrides.isEmpty)
    }

    @Test func aRapidReselectEndsOnTheLastPickWithoutFlickeringBack() {
        var overrides = ChatSettingOverrides()
        let first = overrides.apply(.grill(.high), chatID: 1)
        let second = overrides.apply(.grill(.low), chatID: 1)
        let staleReplica = ChatSettings(mode: .spec, grill: .high, model: "sonnet", effort: .medium)

        overrides.finish(first, succeeded: true, revision: 3)

        #expect(overrides.isPending(.grill, chatID: 1))
        #expect(overrides.settings(staleReplica, chatID: 1, revision: 9).grill == .low)
        overrides.finish(second, succeeded: true, revision: 10)
        #expect(!overrides.isPending(.grill, chatID: 1))
        #expect(overrides.settings(staleReplica, chatID: 1, revision: 10).grill == .low)
    }

    @Test func aFailureRevertsToTheStoredValue() {
        var overrides = ChatSettingOverrides()
        let ticket = overrides.apply(.model("opus", .high), chatID: 1)
        #expect(overrides.settings(stored, chatID: 1, revision: 0).model == "opus")

        overrides.finish(ticket, succeeded: false, revision: 0)

        #expect(overrides.settings(stored, chatID: 1, revision: 0) == stored)
        #expect(!overrides.isPending(.model, chatID: 1))
    }

    @Test func anOlderFailureDoesNotRevertANewerPick() {
        var overrides = ChatSettingOverrides()
        let first = overrides.apply(.grill(.high), chatID: 1)
        _ = overrides.apply(.grill(.low), chatID: 1)

        overrides.finish(first, succeeded: false, revision: 0)

        #expect(overrides.settings(stored, chatID: 1, revision: 0).grill == .low)
        #expect(overrides.isPending(.grill, chatID: 1))
    }

    @Test func settingsAreTrackedSeparately() {
        var overrides = ChatSettingOverrides()
        let mode = overrides.apply(.mode(.vibe), chatID: 1)
        _ = overrides.apply(.grill(.low), chatID: 1)

        overrides.finish(mode, succeeded: false, revision: 0)

        let shown = overrides.settings(stored, chatID: 1, revision: 0)
        #expect(shown.mode == .spec && shown.grill == .low)
    }
}

@MainActor
@Suite struct SendRefreshingTests {
    @Test func aReplyFlushesTheCoalescedRevisionBump() async throws {
        let (connection, sender) = try DaemonConnectionPendingTests.connection()
        connection.revisionWindow = .seconds(5)
        try await RevisionCoalescingTests.waitForQuiet(connection)
        connection.replicaChanged()
        let start = connection.revision
        connection.replicaChanged()
        #expect(connection.revision == start)

        let send = Task { try await connection.sendRefreshing(ChatCommands.SetPlanOptions(chatID: 1, planMode: nil, grillLevel: .high)) }
        try await sender.waitForCalls(1)
        sender.release()
        try await send.value

        #expect(connection.revision == start + 1)
    }

    @Test func aReplyBeforeTheReplicaChangeBumpsWhenTheChangeLands() async throws {
        let (connection, sender) = try DaemonConnectionPendingTests.connection()
        connection.revisionWindow = .seconds(5)
        try await RevisionCoalescingTests.waitForQuiet(connection)
        connection.replicaChanged()
        let start = connection.revision

        let send = Task { try await connection.sendRefreshing(ChatCommands.SetChatModel(chatID: 1, model: "opus", effort: .high)) }
        try await sender.waitForCalls(1)
        sender.release()
        try await send.value
        connection.replicaChanged()

        #expect(connection.revision == start + 1)
    }
}
