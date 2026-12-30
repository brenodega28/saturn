import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SpecRedraftGuardTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()
    let roadmaps = TaskDependencyTests()

    func refusal(_ setup: Setup, _ request: SpecDraftRequest, from owner: Agent) async -> String? {
        do {
            _ = try await setup.driver.receive(.draftSpec(request), from: owner.id!)
            return nil
        } catch HandoffError.notAllowed(let reason) {
            return reason
        } catch {
            return "unexpected \(error)"
        }
    }

    func specDrafts(_ setup: Setup, _ main: Chat) -> [ChatMessage] {
        base.messages(setup, main).filter { $0.kind == .specDraft }
    }

    @Test func redraftingAnApprovedSpecIsRefusedAndNamesItsTask() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha and beta", draftId: "alpha")), from: owner.id!)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        defer { Task { try? await roadmaps.stop(setup, [task]) } }
        var renamed = try #require(try setup.harness.database.task(id: task.id!))
        renamed.title = "Alpha renamed"
        try setup.harness.database.save(renamed)

        #expect(try setup.harness.database.startedSpecDraft(chatId: main.id!, draftId: "alpha")?.specDraft?.createdTaskId == task.id)
        let before = specDrafts(setup, main).count
        let reason = try #require(await refusal(setup, base.spec("Alpha and beta", draftId: "alpha"), from: owner))

        #expect(reason.contains("The spec “Alpha and beta” (draft “alpha”) was approved and became task \(task.id!) “Alpha renamed”."))
        #expect(reason.contains("message_task") && reason.contains("new draft_id"))
        #expect(specDrafts(setup, main).count == before)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "alpha") == nil)

        #expect(await refusal(setup, base.spec("Gamma", draftId: "gamma"), from: owner) == nil)
        try await roadmaps.stop(setup, [task])
    }

    @Test func approvingASpecPostsANoteToTheCommanderChatNamingTheTask() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha and beta", draftId: "alpha")), from: owner.id!)
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        defer { Task { try? await roadmaps.stop(setup, [task]) } }

        let expected = "The user approved the spec “Alpha and beta” (draft “alpha”); it is now task \(task.id!) “Alpha and beta”. Don't re-draft it."
        let notes = base.messages(setup, main).filter { $0.kind == .note && $0.text == expected }
        #expect(notes.count == 1 && notes.first?.title == SpecDraftNotes.approvedTitle)
        #expect(try chat.pendingTaskUpdatesNote(taskId: main.id!)?.contains(expected) == true)
        try await roadmaps.stop(setup, [task])
    }

    @Test func redraftingAnApprovedRoadmapIsRefusedAndNamesTheMajorTask() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await roadmaps.approveRoadmap(setup, chat)
        let main = roadmap.main
        let created = try setup.harness.database.tasks(parentChatId: main.id!)
        defer { Task { try? await roadmaps.stop(setup, created) } }
        let major = try #require(created.first { $0.isMajorTask })

        let before = specDrafts(setup, main).count
        let reason = try #require(await refusal(setup, Roadmaps.request(), from: roadmap.owner))

        #expect(reason.contains("The spec “Three parts” (draft “roadmap”) was approved and became task \(major.id!) “Three parts”."))
        #expect(specDrafts(setup, main).count == before)
        let note = "The user approved the spec “Three parts” (draft “roadmap”); it is now task \(major.id!) “Three parts”. Don't re-draft it."
        #expect(base.messages(setup, main).filter { $0.kind == .note && $0.text == note }.count == 1)
        try await roadmaps.stop(setup, created)
    }

    @Test func redraftingAnUnapprovedCommanderSpecStillBumpsItsVersion() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)
        _ = try await setup.driver.receive(.draftSpec(base.spec("Alpha", draftId: "alpha")), from: owner.id!)

        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "alpha")?.version == 2)
        #expect(specDrafts(setup, main).map(\.status) == [.dismissed, .open])
    }

    @Test func aRemoteTaskWithoutAnIdIsNamedWithoutOne() {
        let text = SpecDraftNotes.alreadyStarted(title: "Alpha", draftId: nil, task: nil, taskTitle: nil)
        #expect(text.hasPrefix("The spec “Alpha” (draft without a draft_id) was approved and became a task. Don't re-draft it:"))
    }
}
