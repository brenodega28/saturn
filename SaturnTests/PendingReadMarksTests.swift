import Testing
@testable import Saturn

@MainActor
struct PendingReadMarksTests {
    private struct Failure: Error {}

    @MainActor private final class Harness {
        var connected = false
        var sent: [Int64] = []
        var fail = false
        lazy var marks = PendingReadMarks(isConnected: { [unowned self] in connected }) { [unowned self] id in
            sent.append(id)
            if fail { throw Failure() }
        }
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func viewingWhileDisconnectedSendsNothing() async {
        let harness = Harness()
        harness.marks.markViewed(1)
        await settle()
        #expect(harness.sent.isEmpty)
        #expect(harness.marks.ids == [1])
    }

    @Test func connectingFlushesOneSendPerChat() async {
        let harness = Harness()
        harness.marks.markViewed(1)
        harness.marks.markViewed(1)
        harness.marks.markViewed(2)
        harness.connected = true
        harness.marks.flush()
        harness.marks.flush()
        await settle()
        #expect(harness.sent.sorted() == [1, 2])
        #expect(harness.marks.ids.isEmpty)
    }

    @Test func connectedViewSendsImmediately() async {
        let harness = Harness()
        harness.connected = true
        harness.marks.markViewed(3)
        await settle()
        #expect(harness.sent == [3])
    }

    @Test func failedSendWhileConnectedIsSwallowed() async {
        let harness = Harness()
        harness.connected = true
        harness.fail = true
        harness.marks.markViewed(4)
        await settle()
        #expect(harness.sent == [4])
        #expect(harness.marks.ids.isEmpty)
    }
}
