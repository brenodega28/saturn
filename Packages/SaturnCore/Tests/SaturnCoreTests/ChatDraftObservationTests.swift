import Foundation
import Observation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct ChatDraftObservationTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "draft-observation-\(UUID().uuidString)", directoryHint: .isDirectory)

    func makeStore() -> ChatDraftStore {
        ChatDraftStore(directory: directory, saveDelay: .seconds(60))
    }

    @Test func typingIntoANewDraftLeavesTheListAlone() {
        let store = makeStore()
        let draft = store.createNewDraft(projectID: 1)
        let fired = Fired()

        withObservationTracking { _ = store.newDrafts() } onChange: { fired.mark() }
        for text in ["F", "Fi", "Fix", "Fix the bug"] {
            store.updateNewDraft(id: draft.id, with: PendingMessage(text: text))
        }

        #expect(!fired.value)
        #expect(store.newDraft(id: draft.id)?.text == "Fix the bug")
    }

    @Test func theComposerSeesEachKeystroke() {
        let store = makeStore()
        let draft = store.createNewDraft(projectID: 1)
        let fired = Fired()

        withObservationTracking { _ = store.newDraft(id: draft.id) } onChange: { fired.mark() }
        store.updateNewDraft(id: draft.id, with: PendingMessage(text: "a"))

        #expect(fired.value)
    }

    @Test func creatingADraftUpdatesTheList() {
        let store = makeStore()
        let fired = Fired()

        withObservationTracking { _ = store.newDrafts() } onChange: { fired.mark() }
        store.createNewDraft(projectID: 1)

        #expect(fired.value)
    }

    @Test func deletingADraftUpdatesTheList() {
        let store = makeStore()
        let draft = store.createNewDraft(projectID: 1)
        let fired = Fired()

        withObservationTracking { _ = store.newDrafts() } onChange: { fired.mark() }
        store.deleteNewDraft(id: draft.id)

        #expect(fired.value)
        #expect(store.newDrafts().isEmpty)
    }

    @Test func flushPublishesThePreviewAndPersistsTheLatestText() {
        let store = makeStore()
        let draft = store.createNewDraft(projectID: 1)
        store.updateNewDraft(id: draft.id, with: PendingMessage(text: "first"))
        store.updateNewDraft(id: draft.id, with: PendingMessage(text: "latest"))
        let fired = Fired()

        withObservationTracking { _ = store.newDrafts() } onChange: { fired.mark() }
        store.flush()

        #expect(fired.value)
        #expect(store.newDrafts().map(\.preview) == ["latest"])
        #expect(makeStore().newDraft(id: draft.id)?.text == "latest")
    }

    @Test func renumberingADraftUpdatesTheList() throws {
        let store = makeStore()
        var draft = store.createNewDraft(projectID: 1)
        let fired = Fired()

        withObservationTracking { _ = store.newDrafts() } onChange: { fired.mark() }
        draft.number = 9
        store.save(draft)

        #expect(fired.value)
        #expect(store.newDrafts().map(\.title) == ["New chat 9"])
    }
}

final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    var value: Bool { lock.withLock { fired } }

    func mark() { lock.withLock { fired = true } }
}
