import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct SubtaskDefaultsTests {
    private let cutoff = Date(timeIntervalSince1970: 1_800_000_000)

    private func chat(kind: RequestKind, createdAt: Date) -> Chat {
        Chat(projectId: 1, title: "t", body: "", source: .chat, status: .running, kind: kind, createdAt: createdAt, updatedAt: createdAt)
    }

    private func freshStore() throws -> UserDefaults {
        let name = "SubtaskDefaultsTests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func taskCreatedAfterCutoffOpens() {
        #expect(SubtaskDefaults.opensByDefault(chat(kind: .task, createdAt: cutoff.addingTimeInterval(60)), since: cutoff))
        #expect(SubtaskDefaults.opensByDefault(chat(kind: .task, createdAt: cutoff), since: cutoff))
    }

    @Test func taskCreatedBeforeCutoffStaysClosed() {
        #expect(!SubtaskDefaults.opensByDefault(chat(kind: .task, createdAt: cutoff.addingTimeInterval(-60)), since: cutoff))
    }

    @Test func nonTaskChatStaysClosed() {
        #expect(!SubtaskDefaults.opensByDefault(chat(kind: .chat, createdAt: cutoff.addingTimeInterval(60)), since: cutoff))
    }

    @Test func missingCutoffStaysClosed() {
        #expect(!SubtaskDefaults.opensByDefault(chat(kind: .task, createdAt: cutoff.addingTimeInterval(60)), since: nil))
    }

    @Test func cutoffIsWrittenOnce() throws {
        let store = try freshStore()
        #expect(SubtaskDefaults.cutoff(in: store) == nil)
        SubtaskDefaults.recordCutoff(in: store, now: cutoff)
        SubtaskDefaults.recordCutoff(in: store, now: cutoff.addingTimeInterval(3600))
        #expect(SubtaskDefaults.cutoff(in: store) == cutoff)
    }
}
