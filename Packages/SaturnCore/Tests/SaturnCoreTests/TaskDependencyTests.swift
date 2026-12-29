import Foundation
import GRDB
import Testing
@testable import SaturnCore

enum Roadmaps {
    static let builder = [SpecWorker(role: "builder", name: "Builder")]

    static func task(_ key: String, _ title: String, dependsOn: [String] = []) -> SpecTask {
        SpecTask(
            key: key, title: title, brief: "Do \(title).", summary: "Adds \(title).",
            acceptanceCriteria: ["\(title) exists"], workers: builder, dependsOn: dependsOn
        )
    }

    static let threeParts = [task("a", "Part A"), task("b", "Part B", dependsOn: ["a"]), task("c", "Part C", dependsOn: ["b"])]

    static func document(_ tasks: [SpecTask] = threeParts, status: SpecStatus = .draft) -> SpecDocument {
        SpecDocument(
            title: "Three parts", status: status, summary: "Build it in three steps.",
            acceptanceCriteria: [SpecCriterion(text: "All three parts land")], verification: "ls", tasks: tasks
        )
    }

    static func request(_ tasks: [SpecTask] = threeParts, draftId: String = "roadmap") -> SpecDraftRequest {
        SpecDraftRequest(
            title: "Three parts", summary: "Build it in three steps.", acceptanceCriteria: ["All three parts land"],
            verification: "ls", draftId: draftId, tasks: tasks
        )
    }

    static func json(_ tasks: [JSONValue]) -> JSONValue {
        .object([
            "title": .string("Three parts"), "summary": .string("Build it."),
            "acceptance_criteria": .array([.string("It lands")]), "tasks": .array(tasks),
        ])
    }

    static func jsonTask(_ key: String, dependsOn: [String] = []) -> JSONValue {
        .object([
            "key": .string(key), "title": .string("Task \(key)"), "brief": .string("b"), "summary": .string("s"),
            "acceptance_criteria": .array([.string("done")]),
            "workers": .array([.object(["role": .string("builder"), "name": .string("Builder")])]),
            "depends_on": .array(dependsOn.map(JSONValue.string)),
        ])
    }
}

@Suite struct RoadmapSpecTests {
    func refusal(_ arguments: JSONValue) -> String? {
        do {
            _ = try HandoffTool.draftSpec.decode(arguments)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @Test func draftSpecDecodesTasksAndIgnoresTopLevelWorkers() throws {
        var arguments = Roadmaps.json([Roadmaps.jsonTask("a"), Roadmaps.jsonTask("b", dependsOn: ["a"])])
        if case .object(var fields) = arguments {
            fields["workers"] = .array([.object(["role": .string("builder"), "name": .string("Ignored")])])
            arguments = .object(fields)
        }
        guard case .draftSpec(let request) = try HandoffTool.draftSpec.decode(arguments) else { Issue.record("not a draft"); return }
        #expect(request.isRoadmap)
        #expect(request.workers.isEmpty)
        #expect(request.tasks?.map(\.key) == ["a", "b"])
        #expect(request.tasks?[1].dependsOn == ["a"])
        #expect(request.tasks?[0].workers.map(\.name) == ["Builder"])
    }

    @Test func aSingleTaskDraftStillDecodesWithoutTasks() throws {
        let arguments = JSONValue.object([
            "title": .string("One"), "summary": .string("s"), "acceptance_criteria": .array([.string("c")]),
            "workers": .array([.object(["role": .string("builder"), "name": .string("Builder")])]),
        ])
        guard case .draftSpec(let request) = try HandoffTool.draftSpec.decode(arguments) else { Issue.record("not a draft"); return }
        #expect(!request.isRoadmap && request.tasks == nil && request.workers.count == 1)
    }

    @Test func decodingRejectsUnknownSelfCyclicAndDuplicateKeysNamingThem() {
        let unknown = refusal(Roadmaps.json([Roadmaps.jsonTask("a", dependsOn: ["ghost"])]))
        #expect(unknown?.contains("ghost") == true)
        let selfDependent = refusal(Roadmaps.json([Roadmaps.jsonTask("a", dependsOn: ["a"])]))
        #expect(selfDependent?.contains("a") == true && selfDependent?.contains("itself") == true)
        let cycle = refusal(Roadmaps.json([Roadmaps.jsonTask("a", dependsOn: ["b"]), Roadmaps.jsonTask("b", dependsOn: ["a"])]))
        #expect(cycle?.contains("a → b → a") == true || cycle?.contains("b → a → b") == true)
        let duplicate = refusal(Roadmaps.json([Roadmaps.jsonTask("a"), Roadmaps.jsonTask("a")]))
        #expect(duplicate?.contains("a") == true && duplicate?.contains("repeat") == true)
        let badKey = refusal(Roadmaps.json([Roadmaps.jsonTask("Not Kebab")]))
        #expect(badKey?.contains("Not Kebab") == true)
    }

    @Test func createTaskDecodesDependsOn() throws {
        let message = try HandoffTool.createTask.decode(.object(["draft_id": .string("x"), "depends_on": .array([.number(7), .number(3), .number(7)])]))
        #expect(message == .createTask(draftId: "x", inline: nil, dependsOn: [3, 7]))
    }

    @Test func aRoadmapRoundTripsThroughTheSpecFile() throws {
        var document = Roadmaps.document()
        document.tasks[0].interfaces = ["chat.dependents"]
        let markdown = document.markdown
        #expect(markdown.contains("tasks:"))
        #expect(markdown.contains("## Task: Part B"))
        #expect(markdown.contains("### Depends on\n\n- Part A"))
        let parsed = try SpecDocument(markdown: markdown)
        #expect(parsed.tasks.map(\.key) == ["a", "b", "c"])
        #expect(parsed.tasks.map(\.dependsOn) == [[], ["a"], ["b"]])
        #expect(parsed.tasks[1].summary == "Adds Part B.")
        #expect(parsed.tasks[1].acceptanceCriteria == ["Part B exists"])
        #expect(parsed.tasks[0].interfaces == ["chat.dependents"])
        #expect(parsed.tasks[0].workers == Roadmaps.builder)
        #expect(parsed.extraSections.isEmpty)
        #expect(parsed.markdown == markdown)
    }

    @Test func aSingleTaskSpecFileIsUnchanged() throws {
        let document = SpecDocument(title: "One", summary: "s", acceptanceCriteria: [SpecCriterion(text: "c")])
        #expect(!document.markdown.contains("tasks:"))
        #expect(!document.markdown.contains("## Task:"))
        #expect(try SpecDocument(markdown: document.markdown).tasks.isEmpty)
    }

    @Test func eachTaskBecomesItsOwnSpec() {
        let roadmap = Roadmaps.document(status: .approved)
        let part = roadmap.tasks[1].document(in: roadmap)
        #expect(part.title == "Part B" && part.status == .approved)
        #expect(part.summary == "Adds Part B." && part.acceptanceCriteria.map(\.text) == ["Part B exists"])
        #expect(part.workers == Roadmaps.builder && part.tasks.isEmpty)
    }

    @Test func theDraftCardCarriesTasksWithExactKeys() throws {
        let task = SpecDraftTask(Roadmaps.threeParts[1])
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(task)) as? [String: Any])
        #expect(Set(object.keys) == ["key", "title", "brief", "dependsOn", "workers"])
        #expect(object["dependsOn"] as? [String] == ["a"])
    }

    @Test func theReviewPageRendersEachTaskWithItsWorkersAndDependencies() {
        let html = SpecPageRenderer().render(Roadmaps.document())
        #expect(html.contains("data-task=\"a\"") && html.contains("data-task=\"c\""))
        #expect(html.contains("Part B"))
        #expect(html.contains("Depends on"))
        #expect(html.contains("Builder"))
    }

    @Test func aWaitingTaskShowsWhatItWaitsOn() {
        let facts = ChatStage.Facts(waitingOn: ["Part A"])
        #expect(ChatStage.of(facts) == .waiting)
        #expect(ChatStage.waitingDetail(["Part A"]) == "Waiting on Part A")
        #expect(ChatStage.waitingDetail(["Part A", "Part B", "Part C"]) == "Waiting on Part A +2")
        #expect(ChatStage.waitingDetail([]) == nil)
        #expect(ChatStage.of(ChatStage.Facts(closeReason: .dropped, isClosed: true, waitingOn: ["Part A"])) == .dropped)
    }

    @Test func theMigrationAddsDependsOnTaskIds() throws {
        let database = try AppDatabase(DatabaseQueue())
        let columns = try database.writer.read { db in try db.columns(in: "task").map(\.name) }
        #expect(columns.contains("dependsOnTaskIds"))
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/p-\(UUID().uuidString)"))
        let now = Date()
        let task = try database.insert(Chat(projectId: project.id!, title: "T", body: "", source: .chat, status: .incoming, kind: .task, createdAt: now, updatedAt: now))
        #expect(try database.task(id: task.id!)?.dependsOnTaskIds == nil)
        try database.setDependencies(taskId: task.id!, on: [9, 4, 9])
        #expect(try database.task(id: task.id!)?.dependsOnTaskIds == [4, 9])
        let raw = try database.writer.read { db in try String.fetchOne(db, sql: "SELECT dependsOnTaskIds FROM task WHERE id = ?", arguments: [task.id!]) }
        #expect(raw == "[4,9]")
    }
}

@MainActor
@Suite(.serialized) struct MergedHookTests {
    typealias H = WorkflowHarness

    final class Merges { var taskIds: [Int64] = [] }

    func approved(_ h: H) async throws -> Int64 {
        let id = try await h.startBuilding(H.buildersOnly)
        try h.engine.resolveApproval(try h.run(id), approved: true)
        await h.settle(id)
        return id
    }

    func listen(_ h: H) -> Merges {
        let merges = Merges()
        h.engine.merged = { run in merges.taskIds.append(run.taskId) }
        return merges
    }

    @Test func aFinishThatMergesIntoBaseFiresTheHook() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let merges = listen(h)
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(summary: "Merged", baseBranch: "main", mergedIntoBase: true))]
        let id = try await approved(h)
        #expect(merges.taskIds == [try h.run(id).taskId])
    }

    @Test func aDirectMergeFiresTheHook() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let merges = listen(h)
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(deliveryBranch: "crew/delivery", baseBranch: "main"))]
        let id = try await approved(h)
        #expect(merges.taskIds.isEmpty)
        try await h.engine.mergeDelivery(try h.run(id), method: .squash)
        #expect(merges.taskIds == [try h.run(id).taskId])
    }

    @Test func completingAQueuedMergeFiresTheHook() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        let merges = listen(h)
        h.driver.script("build", H.done())
        h.driver.finishReplies = [.success(FinishResult(summary: "Queued", baseBranch: "main", queuedToMerge: true))]
        let id = try await approved(h)
        #expect(merges.taskIds.isEmpty)
        try h.engine.completeQueuedMerge(runID: id, summary: "Merged")
        #expect(merges.taskIds == [try h.run(id).taskId])
    }

    @Test func theMergeQueueLandingFiresTheHook() async throws {
        let fixture = try await MergeQueueTests().makeFixture()
        defer { fixture.harness.cleanUp() }
        let merges = Merges()
        fixture.engine.merged = { run in merges.taskIds.append(run.taskId) }
        let run = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        await fixture.drain()
        #expect(try fixture.harness.database.run(id: run.id!)?.mergedAt != nil)
        #expect(merges.taskIds.contains(run.taskId))
    }
}

@MainActor
@Suite(.serialized) struct TaskDependencyTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()

    struct Roadmap {
        let main: Chat
        let owner: Agent
        let tasks: [String: Chat]
        let first: Chat
    }

    func approveRoadmap(_ setup: Setup, _ chat: ChatSession, tasks: [SpecTask] = Roadmaps.threeParts) async throws -> Roadmap {
        let (main, owner) = try await base.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(Roadmaps.request(tasks)), from: owner.id!)
        let first = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "roadmap", in: setup.project)
        let created = try setup.harness.database.tasks(parentChatId: main.id!)
        let byTitle = Dictionary(uniqueKeysWithValues: created.map { ($0.title, $0) })
        let keyed = Dictionary(uniqueKeysWithValues: tasks.compactMap { task in byTitle[task.title].map { (task.key, $0) } })
        return Roadmap(main: main, owner: owner, tasks: keyed, first: first)
    }

    func runs(_ setup: Setup, _ task: Chat) -> [Run] {
        (try? setup.harness.database.runs(taskId: task.id!)) ?? []
    }

    func stop(_ setup: Setup, _ tasks: [Chat]) async throws {
        for task in tasks {
            for run in runs(setup, task) where run.isActive {
                try await setup.engine.cancel(run)
            }
        }
    }

    func markMerged(_ setup: Setup, _ task: Chat) async throws -> Run {
        try await stop(setup, [task])
        let now = Date()
        return try setup.harness.database.insert(Run(
            projectId: task.projectId, taskId: task.id!, status: .succeeded, startedAt: now, endedAt: now, title: task.title,
            deliveryBranch: "crew/\(task.id!)", baseBranch: "main", mergedAt: now
        ), state: RunEngineState())
    }

    func markFailed(_ setup: Setup, _ task: Chat) async throws {
        try await stop(setup, [task])
        let now = Date()
        _ = try setup.harness.database.insert(Run(
            projectId: task.projectId, taskId: task.id!, status: .failed, startedAt: now, endedAt: now, title: task.title
        ), state: RunEngineState())
    }

    func current(_ setup: Setup, _ task: Chat) throws -> Chat {
        try #require(try setup.harness.database.task(id: task.id!))
    }

    @Test func approvingARoadmapCreatesEveryTaskAndStartsOnlyTheRoots() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat, tasks: [
            Roadmaps.task("a", "Part A"), Roadmaps.task("b", "Part B", dependsOn: ["a"]), Roadmaps.task("x", "Part X"),
        ])
        let database = setup.harness.database
        let (a, b, x) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["x"]))
        defer { Task { try? await stop(setup, [a, b, x]) } }

        #expect(roadmap.first.id == a.id)
        #expect(runs(setup, a).count == 1 && runs(setup, x).count == 1)
        #expect(runs(setup, b).isEmpty)
        #expect(try current(setup, b).dependsOnTaskIds == [a.id!])
        #expect(try current(setup, b).status == .incoming)
        #expect(try database.chatOwner(taskId: b.id!) == nil)
        #expect(database.waitingOn(try current(setup, b)) == ["Part A"])
        #expect(setup.driver.taskFacts(try current(setup, b)).waitingOn == ["Part A"])
        #expect(ChatStage.of(setup.driver.taskFacts(try current(setup, b))) == .waiting)

        let store = SpecStore(paths: setup.harness.runtime.paths, database: database)
        #expect(try store.draft(projectId: roadmap.main.projectId, taskId: roadmap.main.id!, draftId: "roadmap") == nil)
        let spec = try #require(try store.draft(projectId: b.projectId, taskId: b.id!))
        #expect(spec.title == "Part B" && spec.workers == Roadmaps.builder && spec.tasks.isEmpty)
        #expect(base.messages(setup, roadmap.main).first { $0.kind == .specDraft }?.status == .started)
        try await stop(setup, [a, x])
    }

    @Test func aMergeStartsADependentWhoseDependenciesAllMerged() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))

        let merged = try await markMerged(setup, a)
        setup.engine.merged?(merged)
        try await waitUntil { !runs(setup, b).isEmpty }

        #expect(runs(setup, c).isEmpty)
        let note = "Started Part B: everything it waited on has merged."
        try await waitUntil { base.messages(setup, roadmap.main).contains { $0.text == note } }
        #expect(base.messages(setup, b).contains { $0.text == note })
        #expect(try setup.harness.database.chatOwner(taskId: b.id!) != nil)
        await chat.startReadyDependents(afterMerging: a.id!)
        #expect(runs(setup, b).count == 1)
        try await stop(setup, [a, b, c])
    }

    @Test func aTaskWithSeveralDependenciesWaitsForAllOfThem() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat, tasks: [
            Roadmaps.task("a", "Part A"), Roadmaps.task("b", "Part B"), Roadmaps.task("c", "Part C", dependsOn: ["a", "b"]),
        ])
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))

        _ = try await markMerged(setup, a)
        await chat.startReadyDependents(afterMerging: a.id!)
        #expect(runs(setup, c).isEmpty)
        #expect(setup.harness.database.waitingOn(try current(setup, c)) == ["Part B"])

        _ = try await markMerged(setup, b)
        await chat.startReadyDependents(afterMerging: b.id!)
        #expect(runs(setup, c).count == 1)
        try await stop(setup, [c])
    }

    @Test func aFailedDependencyKeepsItsDependentsWaitingUntilARetryMerges() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]))

        try await markFailed(setup, a)
        await chat.startReadyDependents(afterMerging: a.id!)
        await chat.startReadyTasks()
        #expect(runs(setup, b).isEmpty)
        #expect(setup.harness.database.waitingOn(try current(setup, b)) == ["Part A"])

        _ = try await markMerged(setup, a)
        await chat.startReadyDependents(afterMerging: a.id!)
        #expect(runs(setup, b).count == 1)
        try await stop(setup, [b])
    }

    @Test func restartReconciliationStartsTasksWhoseDependenciesMergedWhileSaturnWasDown() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))

        _ = try await markMerged(setup, a)
        #expect(try setup.harness.database.waitingTasks().map(\.id) == [b.id, c.id])
        await chat.startReadyTasks()
        #expect(runs(setup, b).count == 1)
        #expect(runs(setup, c).isEmpty)
        #expect(try setup.harness.database.waitingTasks().map(\.id) == [c.id])
        try await stop(setup, [b])
    }

    @Test func closeAndDeleteRefuseOpenDependentsUnlessAskedToTakeThemToo() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))
        try await stop(setup, [a])
        let database = setup.harness.database
        let git = setup.harness.repo.git

        #expect(try database.openDependents(of: a.id!).map(\.title) == ["Part B", "Part C"])
        #expect(try database.openDependents(of: b.id!).map(\.title) == ["Part C"])
        await #expect(throws: TaskDependencyError.hasDependents(["Part B", "Part C"])) {
            try await chat.close(try current(setup, a), as: .dropped, withDependents: false, in: setup.project, git: git)
        }
        await #expect(throws: TaskDependencyError.hasDependents(["Part C"])) {
            try await chat.delete(try current(setup, b), withDependents: false, in: setup.project, git: git)
        }
        #expect(try database.task(id: b.id!) != nil && database.task(id: c.id!) != nil)

        try await chat.delete(try current(setup, b), withDependents: true, in: setup.project, git: git)
        #expect(try database.task(id: b.id!) == nil && database.task(id: c.id!) == nil)
        #expect(try database.openDependents(of: a.id!).isEmpty)
        let closed = try await chat.close(try current(setup, a), as: .dropped, withDependents: false, in: setup.project, git: git)
        #expect(closed.isClosed)
    }

    @Test func closingWithDependentsDeletesThemAndClosesTheTask() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))
        try await stop(setup, [a])
        let database = setup.harness.database

        let closed = try await chat.close(try current(setup, a), as: .dropped, withDependents: true, in: setup.project, git: setup.harness.repo.git)
        #expect(closed.isClosed)
        #expect(try database.task(id: b.id!) == nil && database.task(id: c.id!) == nil)
    }

    @Test func closingAMergedTaskKeepsItsStartedAndWaitingDependents() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b, c) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]), try #require(roadmap.tasks["c"]))
        let database = setup.harness.database
        let git = setup.harness.repo.git

        _ = try await markMerged(setup, a)
        await chat.startReadyDependents(afterMerging: a.id!)
        #expect(runs(setup, b).count == 1)
        #expect(try database.openDependents(of: a.id!).isEmpty)
        #expect(try database.openDependents(of: b.id!).map(\.title) == ["Part C"])

        let pilot = try #require(try database.chatOwner(taskId: a.id!))
        _ = try setup.driver.setChatStatus(.closed, reason: nil, from: pilot)
        #expect(try current(setup, a).isClosed)
        #expect(try database.task(id: b.id!) != nil && database.task(id: c.id!) != nil)
        #expect(runs(setup, b).count == 1)
        try await stop(setup, [b])

        _ = try await markMerged(setup, b)
        try await chat.delete(try current(setup, b), withDependents: true, in: setup.project, git: git)
        #expect(try database.task(id: c.id!) != nil)
    }

    @Test func theAgentCantCloseATaskWithDependents() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let roadmap = try await approveRoadmap(setup, chat)
        let (a, b) = (try #require(roadmap.tasks["a"]), try #require(roadmap.tasks["b"]))
        try await stop(setup, [a])
        let pilot = try #require(try setup.harness.database.chatOwner(taskId: a.id!))

        do {
            _ = try setup.driver.setChatStatus(.closed, reason: nil, from: pilot)
            Issue.record("closing was allowed")
        } catch {
            #expect(error.localizedDescription == "This task has dependent tasks; ask the user to close it from the app.")
        }
        #expect(try current(setup, a).isClosed == false)
        _ = try setup.driver.setChatStatus(.finished, reason: nil, from: pilot)
        #expect(try current(setup, b).isClosed == false)
    }

    @Test func createTaskDependsOnMakesTheNewTaskWait() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let blocker = try base.task(setup, parent: main, title: "Blocker")
        _ = try await setup.driver.receive(.draftSpec(base.spec("Follow-up", draftId: "follow")), from: owner.id!)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        var draft = try #require(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "follow"))
        draft.status = .approved
        try store.write(draft, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "follow"))

        await #expect(throws: HandoffError.self) {
            _ = try await setup.driver.receive(.createTask(draftId: "follow", inline: nil, dependsOn: [987_654]), from: owner.id!)
        }
        let reply = try await setup.driver.receive(.createTask(draftId: "follow", inline: nil, dependsOn: [blocker.id!]), from: owner.id!)
        #expect(reply.contains("waits on “Blocker”"))
        let follow = try #require(try setup.harness.database.tasks(parentChatId: main.id!).first { $0.title == "Follow-up" })
        #expect(follow.dependsOnTaskIds == [blocker.id!])
        #expect(runs(setup, follow).isEmpty)

        _ = try await markMerged(setup, blocker)
        await chat.startReadyDependents(afterMerging: blocker.id!)
        #expect(runs(setup, follow).count == 1)
        try await stop(setup, [follow])
    }

    @Test func aRoadmapDraftRefusesDependsOn() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let blocker = try base.task(setup, parent: main, title: "Blocker")
        _ = try await setup.driver.receive(.draftSpec(Roadmaps.request()), from: owner.id!)
        let store = SpecStore(paths: setup.harness.runtime.paths, database: setup.harness.database)
        var draft = try #require(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "roadmap"))
        draft.status = .approved
        try store.write(draft, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "roadmap"))

        await #expect(throws: HandoffError.self) {
            _ = try await setup.driver.receive(.createTask(draftId: "roadmap", inline: nil, dependsOn: [blocker.id!]), from: owner.id!)
        }
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).map(\.title) == ["Blocker"])
    }
}

@MainActor
@Suite(.serialized) struct RoadmapDaemonTests {
    @Test func approvingAThreeTaskRoadmapAndMergingTheFirstStartsTheNext() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        let origin = h.data.appending(path: "origin.git", directoryHint: .isDirectory)
        let git = h.repo.git
        try await git.run(["init", "--bare", "-b", "main", origin.path], in: h.data)
        try await git.run(["remote", "add", "origin", origin.path], in: h.repo.root)
        try await git.run(["push", "origin", "main"], in: h.repo.root)
        let client = try await h.connectedClient()
        defer { client.stop() }
        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        let main = try await client.send(ChatCommands.MainChat(projectID: projectID))
        let store = SpecStore(paths: h.paths)
        try store.write(Roadmaps.document(), to: store.draftURL(projectId: projectID, taskId: main.id!, draftId: "roadmap"))

        let runID = try await client.send(ChatCommands.ApproveSpec(chatID: main.id!, draftID: "roadmap"))

        let database = h.host.database
        let major = try #require(try database.tasks(parentChatId: main.id!).first(where: \.isMajorTask))
        let tasks = try database.tasks(parentChatId: main.id!).filter { !$0.isMajorTask }
        #expect(tasks.map(\.title) == ["Part A", "Part B", "Part C"])
        #expect(tasks.allSatisfy { $0.majorTaskId == major.id })
        let (a, b, c) = (tasks[0], tasks[1], tasks[2])
        #expect(try database.run(id: runID)?.taskId == a.id)
        #expect(try database.runs(taskId: b.id!).isEmpty && database.runs(taskId: c.id!).isEmpty)
        #expect(b.dependsOnTaskIds == [a.id!] && c.dependsOnTaskIds == [b.id!])

        let dependents = try await client.send(ChatCommands.Dependents(chatID: a.id!))
        #expect(dependents == ChatCommands.DependentTasks(dependents: [.init(id: b.id!, title: "Part B"), .init(id: c.id!, title: "Part C")]))
        do {
            _ = try await client.send(ChatCommands.Close(chatID: b.id!, reason: .dropped))
            Issue.record("closing a task with dependents was allowed")
        } catch let failure as CommandFailure {
            #expect(failure.code == .hasDependents)
            #expect(failure.message.contains("Part C"))
        }

        let run = try #require(try database.run(id: runID))
        if run.isActive { try await h.host.engine.cancel(run) }
        try await git.run(["checkout", "-b", "crew/part-a"], in: h.repo.root)
        try "a\n".write(to: h.repo.root.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try await git.run(["add", "a.txt"], in: h.repo.root)
        try await git.run(["commit", "-m", "Add part A"], in: h.repo.root)
        try await git.run(["checkout", "main"], in: h.repo.root)
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE run SET status = ?, deliveryBranch = ?, baseBranch = ? WHERE id = ?",
                arguments: [RunStatus.succeeded.rawValue, "crew/part-a", "main", runID]
            )
        }

        try await client.send(RunCommands.Merge(runID: runID, method: .mergeCommit))

        #expect(try database.run(id: runID)?.mergedAt != nil)
        try await waitUntil(timeout: .seconds(30)) { ((try? database.runs(taskId: b.id!)) ?? []).count == 1 }
        let note = "Started Part B: everything it waited on has merged."
        try await waitUntil { ((try? database.chatMessages(taskId: main.id!)) ?? []).contains { $0.text == note } }
        #expect(try database.runs(taskId: c.id!).isEmpty)
        #expect(database.waitingOn(try #require(try database.task(id: c.id!))) == ["Part B"])

        let bRun = try #require(try database.runs(taskId: b.id!).first)
        if bRun.isActive { try await h.host.engine.cancel(bRun) }
        _ = try await client.send(ChatCommands.Delete(chatID: b.id!, withDependents: true))
        #expect(try database.task(id: b.id!) == nil && database.task(id: c.id!) == nil)
        await h.cleanUp()
    }
}
