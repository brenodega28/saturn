import Foundation
import Testing
@testable import SaturnCore

@Suite struct SpecWorkerLeadPickTests {
    @Test func theLeadsPickIsKeptFromTheFirstChangeOnly() {
        let picked = SpecWorker(role: "builder", name: "Dev", model: "opus")
        #expect(picked.isLeadPicked && !picked.isChanged)

        let first = picked.editing(role: nil, model: "sonnet")
        #expect(first.model == "sonnet" && first.leadRole == "builder" && first.leadModel == "opus")
        #expect(first.isChanged)

        let second = first.editing(role: "django-builder", model: "haiku")
        #expect(second.role == "django-builder" && second.model == "haiku")
        #expect(second.leadRole == "builder" && second.leadModel == "opus")

        let back = second.editing(role: "builder", model: "opus")
        #expect(!back.isChanged && back.leadModel == "opus")
    }

    @Test func leadFieldsRoundTripThroughJSONAndFrontmatterAndOldOnesStillDecode() throws {
        let edited = SpecWorker(role: "builder", name: "Dev", model: "opus").editing(role: nil, model: "sonnet")
        let json = String(decoding: try JSONEncoder().encode(edited), as: UTF8.self)
        #expect(json.contains(#""leadRole":"builder""#) && json.contains(#""leadModel":"opus""#))
        #expect(try JSONDecoder().decode(SpecWorker.self, from: Data(json.utf8)) == edited)

        let old = try JSONDecoder().decode(SpecWorker.self, from: Data(#"{"role":"builder","name":"Dev","model":"opus"}"#.utf8))
        #expect(old.leadRole == nil && old.leadModel == nil && !old.isChanged)
        #expect(!String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("lead"))

        let document = SpecDocument(title: "T", status: .draft, workers: [edited], tasks: [
            SpecTask(key: "a", title: "A", workers: [edited]),
        ])
        #expect(document.markdown.contains("lead_role: builder"))
        #expect(document.markdown.contains("lead_model: opus"))
        let parsed = try SpecDocument(markdown: document.markdown)
        #expect(parsed.workers == [edited])
        #expect(parsed.tasks.first?.workers == [edited])

        let plain = try SpecDocument(markdown: "---\ntitle: Old\nworkers:\n  - {role: builder, name: Dev, model: opus}\n---\n## Summary\n\nHi\n")
        #expect(plain.workers == [SpecWorker(role: "builder", name: "Dev", model: "opus")])
    }
}

@MainActor
@Suite(.serialized) struct SpecWorkerEditTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()

    func profiles(in setup: Setup) throws {
        let folder = setup.project.filesRoot.appending(path: ".saturn/agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "name: Django Builder\nkind: builder\ndescription: Builds Django.\n".write(to: folder.appending(path: "django-builder.yaml"), atomically: true, encoding: .utf8)
        try "name: UI Reviewer\nkind: checker\ndescription: Reviews the UI.\n".write(to: folder.appending(path: "ui-reviewer.yaml"), atomically: true, encoding: .utf8)
    }

    func request(draftId: String) -> SpecDraftRequest {
        SpecDraftRequest(
            title: "Alpha and beta", summary: "Add two text files.", acceptanceCriteria: ["alpha.txt exists"], verification: "ls",
            workers: [
                SpecWorker(role: "django-builder", name: "Builder", reason: "Writes it", model: "opus"),
                SpecWorker(role: "ui-reviewer", name: "Reviewer", reason: "Reviews it", model: "sonnet"),
            ],
            draftId: draftId
        )
    }

    func drafted(_ request: SpecDraftRequest? = nil) async throws -> (Setup, ChatSession, SpecReviews, Chat) {
        let (setup, chat, reviews, _) = try await base.make()
        try profiles(in: setup)
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(request ?? self.request(draftId: "alpha")), from: owner.id!)
        return (setup, chat, reviews, main)
    }

    func editor(_ setup: Setup) -> SpecWorkerEditor {
        SpecWorkerEditor(database: setup.harness.database, paths: setup.harness.runtime.paths)
    }

    func draft(_ setup: Setup, _ main: Chat, _ draftId: String?) throws -> SpecDocument? {
        try SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database).draft(projectId: main.projectId, taskId: main.id!, draftId: draftId)
    }

    func card(_ setup: Setup, _ main: Chat) -> SpecDraftInfo? {
        base.messages(setup, main).last { $0.kind == .specDraft }?.specDraft
    }

    @Test func changingTheModelRewritesTheDraftAndTheCard() async throws {
        let (setup, _, reviews, main) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }

        let info = try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, model: "sonnet"))

        let expected = SpecWorker(role: "django-builder", name: "Builder", reason: "Writes it", model: "sonnet", leadRole: "django-builder", leadModel: "opus")
        #expect(info.workers?.first == expected)
        #expect(try draft(setup, main, "alpha")?.workers.first == expected)
        #expect(card(setup, main)?.workers?.first == expected)
        #expect(card(setup, main)?.workers?[1] == SpecWorker(role: "ui-reviewer", name: "Reviewer", reason: "Reviews it", model: "sonnet"))
        #expect(base.messages(setup, main).last { $0.kind == .specDraft }?.text.contains(#""leadModel":"opus""#) == true)
    }

    @Test func changingTheRoleToAProfileOfTheSameKindKeepsTheLeadsFirstPick() async throws {
        let (setup, _, reviews, main) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        try "name: React Builder\nkind: builder\n".write(to: setup.project.filesRoot.appending(path: ".saturn/agents/react-builder.yaml"), atomically: true, encoding: .utf8)

        _ = try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, model: "haiku"))
        let info = try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, role: "react-builder"))

        let worker = try #require(info.workers?.first)
        #expect(worker.role == "react-builder" && worker.model == "haiku")
        #expect(worker.leadRole == "django-builder" && worker.leadModel == "opus")
        #expect(try draft(setup, main, "alpha")?.workers.first == worker)
    }

    @Test func aRoleOfAnotherKindOrAnUnknownOneIsRefused() async throws {
        let (setup, _, reviews, main) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }

        #expect(throws: SpecWorkerEditError.wrongRole(role: "ui-reviewer", kind: .builder, allowed: ["django-builder"])) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, role: "ui-reviewer"))
        }
        #expect(throws: SpecWorkerEditError.wrongRole(role: "django-builder", kind: .checker, allowed: ["ui-reviewer"])) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 1, role: "django-builder"))
        }
        #expect(throws: SpecWorkerEditError.wrongRole(role: "builder", kind: .builder, allowed: ["django-builder"])) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, role: "builder"))
        }
        #expect(throws: SpecWorkerEditError.unknownModel("gpt-9")) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, model: "gpt-9"))
        }
        #expect(throws: SpecWorkerEditError.noWorker(5)) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 5, model: "haiku"))
        }
        #expect(SpecWorkerEditError.wrongRole(role: "ui-reviewer", kind: .builder, allowed: ["django-builder"]).localizedDescription
            == "“ui-reviewer” isn’t a builder profile in this project. Use one of: django-builder.")
        #expect(try draft(setup, main, "alpha")?.workers == request(draftId: "alpha").workers)
    }

    @Test func aSpecThatIsNoLongerOpenIsRefused() async throws {
        let (setup, chat, reviews, main) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }

        #expect(throws: SpecWorkerEditError.notOpen) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "other", index: 0, model: "haiku"))
        }
        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)
        #expect(throws: SpecWorkerEditError.notOpen) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 0, model: "haiku"))
        }
        #expect(SpecWorkerEditError.notOpen.localizedDescription == "spec is not open")
        try await TaskDependencyTests().stop(setup, [task])
    }

    @Test func theApprovedTaskRunsWithTheEditedWorkers() async throws {
        let (setup, chat, reviews, main) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        _ = try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "alpha", index: 1, model: "haiku"))

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "alpha", in: setup.project)

        let database = setup.harness.database
        let store = SpecStore(paths: setup.harness.runtime.paths, database: database)
        let workers = try #require(try store.draft(projectId: task.projectId, taskId: task.id!)?.workers)
        #expect(workers[1].model == "haiku" && workers[1].leadModel == "sonnet")
        let run = try #require(try database.runs(taskId: task.id!).first)
        let crew = try #require(try database.engineState(runId: run.id!).crew)
        #expect(crew.checkers.map(\.model) == ["haiku"])
        try await TaskDependencyTests().stop(setup, [task])
    }

    @Test func aRoadmapTaskWorkerEditReachesThatTask() async throws {
        let worker = [SpecWorker(role: "django-builder", name: "Builder", model: "opus")]
        let tasks = [
            SpecTask(key: "a", title: "Part A", brief: "Do A.", acceptanceCriteria: ["A exists"], workers: worker),
            SpecTask(key: "b", title: "Part B", brief: "Do B.", acceptanceCriteria: ["B exists"], workers: worker, dependsOn: ["a"]),
        ]
        let (setup, chat, reviews, main) = try await drafted(Roadmaps.request(tasks))
        defer { reviews.stopListening(); setup.harness.cleanUp() }

        #expect(throws: SpecWorkerEditError.unknownTask("z")) {
            try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "roadmap", taskKey: "z", index: 0, model: "haiku"))
        }
        let info = try editor(setup).apply(SpecWorkerEdit(chatId: main.id!, draftId: "roadmap", taskKey: "b", index: 0, model: "sonnet"))
        #expect(info.tasks?.first { $0.key == "b" }?.workers.first?.model == "sonnet")
        #expect(info.tasks?.first { $0.key == "a" }?.workers.first?.model == "opus")
        #expect(try draft(setup, main, "roadmap")?.tasks[1].workers.first?.leadModel == "opus")

        _ = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "roadmap", in: setup.project)

        let database = setup.harness.database
        let created = try database.tasks(parentChatId: main.id!)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: database)
        let b = try #require(created.first { $0.title == "Part B" })
        let a = try #require(created.first { $0.title == "Part A" })
        #expect(try store.draft(projectId: b.projectId, taskId: b.id!)?.workers.first?.model == "sonnet")
        #expect(try store.draft(projectId: a.projectId, taskId: a.id!)?.workers.first?.model == "opus")
        try await TaskDependencyTests().stop(setup, created)
    }
}
