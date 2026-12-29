import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct MajorTaskStorageTests {
    @Test func oldChatJSONDecodesAsAnOrdinaryTask() throws {
        let at = Date(timeIntervalSince1970: 1_798_000_000)
        var chat = Chat(id: 7, projectId: 1, title: "T", body: "", source: .chat, status: .incoming, kind: .task, createdAt: at, updatedAt: at)
        chat.majorTaskId = 3
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var object = try #require(try JSONSerialization.jsonObject(with: try encoder.encode(chat)) as? [String: Any])
        #expect(object["majorTaskId"] as? Int == 3 && object["isMajorTask"] as? Bool == false)
        #expect(try decoder.decode(Chat.self, from: try encoder.encode(chat)).majorTaskId == 3)
        object["majorTaskId"] = nil
        object["isMajorTask"] = nil
        let old = try decoder.decode(Chat.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(old.majorTaskId == nil && old.isMajorTask == false)
    }

    @Test func oldSpecDraftJSONDecodesWithoutTheLiveTaskFields() throws {
        let json = #"{"version":1,"criteria":0,"tasks":[{"key":"a","title":"Part A","brief":"A","dependsOn":[],"workers":[]}]}"#
        let info = try JSONDecoder().decode(SpecDraftInfo.self, from: Data(json.utf8))
        #expect(info.majorTaskId == nil)
        let task = try #require(info.tasks?.first)
        #expect(task.taskId == nil && task.status == nil && task.stage == nil)

        var live = info
        live.majorTaskId = 9
        live.tasks?[0].taskId = 10
        live.tasks?[0].status = .running
        live.tasks?[0].stage = ChatStage.building.rawValue
        let object = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(live)) as? [String: Any])
        #expect(object["majorTaskId"] as? Int == 9)
        let entry = try #require((object["tasks"] as? [[String: Any]])?.first)
        #expect(entry["taskId"] as? Int == 10 && entry["status"] as? String == "running" && entry["stage"] as? String == "building")
    }

    struct Fixture {
        let queue: DatabaseQueue
        let commander: Int64
        let unrelated: Int64
    }

    func draftText(_ titles: [String], brief: String) throws -> String {
        let tasks = titles.enumerated().map { SpecDraftTask(key: "k\($0.offset)", title: $0.element, brief: "Do \($0.element).") }
        let info = SpecDraftInfo(version: 1, criteria: 1, review: SpecReviewStatus(), draftId: "roadmap-\(titles[0])", brief: brief, tasks: tasks)
        return String(decoding: try JSONEncoder().encode(info), as: UTF8.self)
    }

    func fixture() throws -> Fixture {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v47-chat-stopped-at")
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        return try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, createdAt, lastOpenedAt) VALUES ('P', '/tmp/major-backfill', ?, ?)", arguments: [start, start])
            func task(_ title: String, kind: String, parent: Int64?, at: Date) throws -> Int64 {
                try db.execute(
                    sql: "INSERT INTO task (projectId, title, body, source, status, kind, parentChatId, createdAt, updatedAt) VALUES (1, ?, '', 'chat', 'running', ?, ?, ?, ?)",
                    arguments: [title, kind, parent, at, at]
                )
                return db.lastInsertedRowID
            }
            func draft(_ title: String, _ tasks: [String], commander: Int64, at: Date) throws {
                try db.execute(
                    sql: "INSERT INTO chatMessage (projectId, taskId, kind, text, title, status, createdAt) VALUES (1, ?, 'specDraft', ?, ?, 'started', ?)",
                    arguments: [commander, try draftText(tasks, brief: "Brief of \(title)"), title, at]
                )
            }
            let commander = try task("Commander", kind: "main", parent: nil, at: start)
            let unrelated = try task("Part A", kind: "task", parent: commander, at: start.addingTimeInterval(5))
            try draft("Cards", ["Part A", "Part B"], commander: commander, at: start.addingTimeInterval(10))
            let a = try task("Part A", kind: "task", parent: commander, at: start.addingTimeInterval(20))
            _ = try task("Part B", kind: "task", parent: commander, at: start.addingTimeInterval(20))
            try db.execute(sql: "INSERT INTO run (projectId, taskId, workflow, status, startedAt, mergedAt) VALUES (1, ?, 'w', 'succeeded', ?, ?)", arguments: [a, start, start])
            try draft("Jobs", ["Row", "Badge"], commander: commander, at: start.addingTimeInterval(100))
            _ = try task("Row", kind: "task", parent: commander, at: start.addingTimeInterval(110))
            _ = try task("Badge", kind: "task", parent: commander, at: start.addingTimeInterval(110))
            try db.execute(
                sql: "INSERT INTO chatMessage (projectId, taskId, kind, text, title, status, createdAt) VALUES (1, ?, 'specDraft', ?, 'Unstarted', 'open', ?)",
                arguments: [commander, try draftText(["Later"], brief: "Not yet"), start.addingTimeInterval(200)]
            )
            _ = try task("Later", kind: "task", parent: commander, at: start.addingTimeInterval(210))
            return Fixture(queue: queue, commander: commander, unrelated: unrelated)
        }
    }

    @Test func theMigrationGroupsStartedRoadmapsAndLeavesOtherTasksAlone() throws {
        let fixture = try fixture()
        let database = try AppDatabase(fixture.queue)
        let columns = try database.writer.read { db in try db.columns(in: "task").map(\.name) }
        #expect(columns.contains("majorTaskId") && columns.contains("isMajorTask"))

        let tasks = try database.tasks(parentChatId: fixture.commander)
        let majors = tasks.filter(\.isMajorTask)
        #expect(majors.map(\.title) == ["Cards", "Jobs"])
        let (cards, jobs) = (majors[0], majors[1])
        #expect(cards.body == "Brief of Cards" && cards.kind == .task && cards.parentChatId == fixture.commander)
        #expect(try database.runs(taskId: cards.id!).isEmpty)
        #expect(try database.tasks(majorTaskId: cards.id!).map(\.title) == ["Part A", "Part B"])
        #expect(try database.tasks(majorTaskId: jobs.id!).map(\.title) == ["Row", "Badge"])
        #expect(try database.tasks(majorTaskId: cards.id!).allSatisfy { $0.id != fixture.unrelated })
        let unrelated = try #require(try database.task(id: fixture.unrelated))
        #expect(unrelated.majorTaskId == nil && !unrelated.isMajorTask)
        #expect(try #require(tasks.first { $0.title == "Later" }).majorTaskId == nil)
        #expect(cards.finishedAt == nil && jobs.finishedAt == nil)

        let drafts = try database.chatMessages(taskId: fixture.commander).filter { $0.kind == .specDraft }
        let infos = drafts.compactMap { try? JSONDecoder().decode(SpecDraftInfo.self, from: Data($0.text.utf8)) }
        #expect(infos.map(\.majorTaskId) == [cards.id, jobs.id, nil])
        #expect(infos[0].tasks?.map(\.taskId) == (try database.tasks(majorTaskId: cards.id!)).map(\.id))
        #expect(infos[2].tasks?.map(\.taskId) == [nil])

        try database.writer.write { db in try MajorTasks.backfill(db) }
        #expect(try database.tasks(parentChatId: fixture.commander).filter(\.isMajorTask).count == 2)
        #expect(try database.chatMessages(taskId: fixture.commander).filter { $0.kind == .specDraft }.map(\.text) == drafts.map(\.text))
    }

    @Test func aFullyMergedRoadmapBackfillsAsFinished() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v47-chat-stopped-at")
        let at = Date(timeIntervalSince1970: 1_798_000_000)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, createdAt, lastOpenedAt) VALUES ('P', '/tmp/major-merged', ?, ?)", arguments: [at, at])
            try db.execute(sql: "INSERT INTO task (projectId, title, body, source, status, kind, createdAt, updatedAt) VALUES (1, 'C', '', 'chat', 'running', 'main', ?, ?)", arguments: [at, at])
            try db.execute(
                sql: "INSERT INTO chatMessage (projectId, taskId, kind, text, title, status, createdAt) VALUES (1, 1, 'specDraft', ?, 'Done', 'started', ?)",
                arguments: [try draftText(["Only"], brief: "B"), at]
            )
            try db.execute(sql: "INSERT INTO task (projectId, title, body, source, status, kind, parentChatId, createdAt, updatedAt) VALUES (1, 'Only', '', 'chat', 'done', 'task', 1, ?, ?)", arguments: [at, at])
            try db.execute(sql: "INSERT INTO run (projectId, taskId, workflow, status, startedAt, mergedAt) VALUES (1, 2, 'w', 'succeeded', ?, ?)", arguments: [at, at.addingTimeInterval(60)])
        }
        let database = try AppDatabase(queue)
        let major = try #require(try database.tasks(parentChatId: 1).first(where: \.isMajorTask))
        #expect(major.finishedAt == at.addingTimeInterval(60))
    }
}

@MainActor
@Suite(.serialized) struct MajorTaskTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()
    let roadmaps = TaskDependencyTests()

    func make() async throws -> (Setup, ChatSession, SpecReviews, FakeLavish) {
        let result = try await base.make()
        result.1.taskReport.debounce = .milliseconds(30)
        return result
    }

    struct Approved {
        let roadmap: TaskDependencyTests.Roadmap
        let major: Chat
        let members: [Chat]
    }

    func approve(_ setup: Setup, _ chat: ChatSession, tasks: [SpecTask] = Roadmaps.threeParts) async throws -> Approved {
        let roadmap = try await roadmaps.approveRoadmap(setup, chat, tasks: tasks)
        let major = try #require(try setup.harness.database.tasks(parentChatId: roadmap.main.id!).first(where: \.isMajorTask))
        let members = try setup.harness.database.tasks(majorTaskId: major.id!)
        return Approved(roadmap: roadmap, major: major, members: members)
    }

    func majorPilot(_ setup: Setup, _ major: Chat) async throws -> Agent {
        try await waitUntil { ((try? setup.harness.database.chatOwner(taskId: major.id!)) ?? nil) != nil }
        return try #require(try setup.harness.database.chatOwner(taskId: major.id!))
    }

    func updates(_ setup: Setup, to agent: Agent, about task: Chat) -> [String] {
        base.sent(setup, to: agent).filter { $0.contains("Saturn task update (not written by the user): task \(task.id!) ") }
    }

    func majorUpdates(_ setup: Setup, to agent: Agent, about major: Chat) -> [String] {
        base.sent(setup, to: agent).filter { $0.contains("Saturn task update (not written by the user): major task \(major.id!) ") }
    }

    func question(_ setup: Setup, task: Chat) throws {
        _ = try setup.harness.database.createChatRequest(ChatRequest(
            projectId: task.projectId, taskId: task.id, kind: .question, title: "Pilot asks", body: "Blue or green?", createdAt: .now
        ))
    }

    func specInfo(_ setup: Setup, _ main: Chat) throws -> SpecDraftInfo {
        let message = try #require(base.messages(setup, main).last { $0.kind == .specDraft })
        return try JSONDecoder().decode(SpecDraftInfo.self, from: Data(message.text.utf8))
    }

    @Test func approvingARoadmapCreatesOneMajorTaskWithItsOwnPilotAndNoRun() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let (main, major) = (approved.roadmap.main, approved.major)
        let database = setup.harness.database
        defer { Task { try? await roadmaps.stop(setup, approved.members) } }

        #expect(try database.tasks(parentChatId: main.id!).filter(\.isMajorTask).count == 1)
        #expect(major.title == "Three parts" && major.body == "Build it in three steps.")
        #expect(major.kind == .task && major.parentChatId == main.id && major.majorTaskId == nil)
        #expect(try database.runs(taskId: major.id!).isEmpty)
        #expect(try database.workerAgents(taskId: major.id!).isEmpty)
        #expect(approved.members.map(\.title) == ["Part A", "Part B", "Part C"])
        #expect(approved.members.allSatisfy { $0.parentChatId == main.id && $0.majorTaskId == major.id && !$0.isMajorTask })
        #expect(approved.roadmap.first.id == approved.members[0].id)

        let pilot = try await majorPilot(setup, major)
        try await waitUntil { base.sent(setup, to: pilot).contains { $0.contains("you are the Pilot of the major task “Three parts”") } }
        let seed = try #require(base.sent(setup, to: pilot).first { $0.contains("Pilot of the major task") })
        #expect(seed.contains("Build it in three steps."))
        for member in approved.members { #expect(seed.contains("task \(member.id!) “\(member.title)”")) }
        #expect(base.messages(setup, major).contains { $0.title == MajorTaskSeed.specNoteTitle })
        #expect(setup.driver.tools(for: pilot) == HandoffTool.majorTaskTools)

        let info = try specInfo(setup, main)
        #expect(info.majorTaskId == major.id)
        #expect(info.tasks?.map(\.taskId) == approved.members.map(\.id))
        try await waitUntil { (try? specInfo(setup, main).tasks?.allSatisfy { $0.status != nil && $0.stage != nil }) == true }
        #expect(try specInfo(setup, main).tasks?.last?.stage == ChatStage.waiting.rawValue)
        try await roadmaps.stop(setup, approved.members)
    }

    @Test func memberUpdatesWakeTheMajorPilotAndNotTheCommander() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat, tasks: [Roadmaps.task("a", "Part A"), Roadmaps.task("b", "Part B"), Roadmaps.task("c", "Part C")])
        let (main, owner, major) = (approved.roadmap.main, approved.roadmap.owner, approved.major)
        let (a, b, c) = (approved.members[0], approved.members[1], approved.members[2])
        let database = setup.harness.database
        let pilot = try await majorPilot(setup, major)

        try await roadmaps.markFailed(setup, a)
        try await roadmaps.stop(setup, [b])
        try database.setFinished(taskId: b.id!, at: .now)
        try question(setup, task: c)

        try await waitUntil {
            updates(setup, to: pilot, about: a).contains { $0.contains("failed") }
                && updates(setup, to: pilot, about: b).contains { $0.contains("finished") }
                && updates(setup, to: pilot, about: c).contains { $0.contains("needs you") }
        }
        let finished = MajorTaskSeed.update(try roadmaps.current(setup, b), state: .finished)
        #expect(updates(setup, to: pilot, about: b).contains { $0.contains(finished) })
        try await Task.sleep(for: .milliseconds(300))
        for member in [a, b, c] { #expect(updates(setup, to: owner, about: member).isEmpty) }
        let notes = Set(base.messages(setup, major).compactMap(\.title).filter { $0.hasPrefix("task-report:") })
        #expect(notes.isSuperset(of: ["task-report:\(a.id!):failed", "task-report:\(b.id!):finished", "task-report:\(c.id!):needs-you"]))
        #expect(base.messages(setup, main).contains { $0.title == "task-report:\(a.id!):failed" })
        #expect(try chat.pendingTaskUpdatesNote(taskId: main.id!)?.contains("Part A") == true)

        let cards = database.childTaskCards(ownerChatId: main.id!)
        #expect(cards.map(\.task.id).contains(c.id))
        try await roadmaps.stop(setup, approved.members)
    }

    @Test func theMajorTaskFinishesOnceWhenEveryTaskMerged() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let (main, owner, major) = (approved.roadmap.main, approved.roadmap.owner, approved.major)
        let database = setup.harness.database
        _ = try await majorPilot(setup, major)

        _ = try await roadmaps.markMerged(setup, approved.members[0])
        _ = try await roadmaps.markMerged(setup, approved.members[1])
        chat.taskReport.check()
        try await Task.sleep(for: .milliseconds(200))
        #expect(try roadmaps.current(setup, major).isFinished == false)
        #expect(majorUpdates(setup, to: owner, about: major).isEmpty)

        _ = try await roadmaps.markMerged(setup, approved.members[2])
        chat.taskReport.check()
        try await waitUntil { majorUpdates(setup, to: owner, about: major).count == 1 }
        #expect(try roadmaps.current(setup, major).isFinished)
        #expect(majorUpdates(setup, to: owner, about: major).first?.contains("every one of its tasks has merged") == true)

        chat.taskReport.check()
        TaskReport(chat: chat, now: .distantPast).check()
        try await Task.sleep(for: .milliseconds(300))
        #expect(majorUpdates(setup, to: owner, about: major).count == 1)
        #expect(base.messages(setup, main).filter { $0.title == "task-report:\(major.id!):finished" }.count == 1)
        try await waitUntil { (try? specInfo(setup, main).tasks?.last?.stage) == ChatStage.finished.rawValue }
    }

    @Test func theMajorPilotCannotFinishOrResolveTheMajorTaskWhileTasksAreOpen() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let (main, owner, major) = (approved.roadmap.main, approved.roadmap.owner, approved.major)
        try await roadmaps.stop(setup, approved.members)
        let pilot = try await majorPilot(setup, major)

        for status in [ChatStatusTarget.finished, .resolved] {
            #expect(throws: HandoffError.notAllowed(AgentRunDriver.majorTaskStillOpen)) {
                _ = try setup.driver.setChatStatus(status, reason: nil, from: pilot)
            }
        }
        let current = try roadmaps.current(setup, major)
        #expect(!current.isFinished && !current.isClosed)
        chat.taskReport.check()
        try await Task.sleep(for: .milliseconds(200))
        #expect(majorUpdates(setup, to: owner, about: major).isEmpty)
        #expect(base.messages(setup, main).filter { $0.title == "task-report:\(major.id!):finished" }.isEmpty)
    }

    @Test func closingOrDeletingAMajorTaskAsksBeforeTakingItsOpenTasks() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let major = approved.major
        let database = setup.harness.database
        let git = setup.harness.repo.git
        try await roadmaps.stop(setup, approved.members)

        #expect(try database.openDependents(of: major.id!).map(\.title) == ["Part A", "Part B", "Part C"])
        await #expect(throws: TaskDependencyError.hasDependents(["Part A", "Part B", "Part C"])) {
            try await chat.close(try roadmaps.current(setup, major), as: .dropped, withDependents: false, in: setup.project, git: git)
        }
        await #expect(throws: TaskDependencyError.hasDependents(["Part A", "Part B", "Part C"])) {
            try await chat.delete(try roadmaps.current(setup, major), withDependents: false, in: setup.project, git: git)
        }
        let pilot = try await majorPilot(setup, major)
        #expect(throws: (any Error).self) { _ = try setup.driver.setChatStatus(.closed, reason: nil, from: pilot) }

        _ = try await roadmaps.markMerged(setup, approved.members[0])
        #expect(try database.openDependents(of: major.id!).map(\.title) == ["Part B", "Part C"])
        let closed = try await chat.close(try roadmaps.current(setup, major), as: .dropped, withDependents: true, in: setup.project, git: git)
        #expect(closed.isClosed)
        #expect(try approved.members.dropFirst().allSatisfy { try roadmaps.current(setup, $0).closeReason == .dropped })
        #expect(try roadmaps.current(setup, approved.members[0]).isClosed == false)
    }

    @Test func deletingAMajorTaskWithItsTasksDeletesThem() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let database = setup.harness.database
        try await roadmaps.stop(setup, approved.members)

        try await chat.delete(try roadmaps.current(setup, approved.major), withDependents: true, in: setup.project, git: setup.harness.repo.git)
        #expect(try database.task(id: approved.major.id!) == nil)
        #expect(try approved.members.allSatisfy { try database.task(id: $0.id!) == nil })
    }

    @Test func listTasksNestsRoadmapTasksUnderTheirMajorTask() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let approved = try await approve(setup, chat)
        let (main, owner, major) = (approved.roadmap.main, approved.roadmap.owner, approved.major)
        let side = try base.task(setup, parent: main, title: "Side")
        try await roadmaps.stop(setup, approved.members)

        let lines = try await setup.driver.listTasks(from: owner).components(separatedBy: "\n")
        let ids = approved.members.map(\.id!)
        #expect(lines.count == 5)
        #expect(lines[0].hasPrefix("- major task \(major.id!) “Three parts”: "))
        #expect(lines[1].hasPrefix("  - task \(ids[0]) “Part A”: "))
        #expect(lines[2].hasPrefix("  - task \(ids[1]) “Part B”: "))
        #expect(lines[3].hasPrefix("  - task \(ids[2]) “Part C”: "))
        #expect(lines[4].hasPrefix("- task \(side.id!) “Side”: "))

        let pilot = try await majorPilot(setup, major)
        let own = try await setup.driver.listTasks(from: pilot).components(separatedBy: "\n")
        #expect(own.map { String($0.prefix(while: { $0 != ":" })) } == ["- task \(ids[0]) “Part A”", "- task \(ids[1]) “Part B”", "- task \(ids[2]) “Part C”"])
        await #expect(throws: HandoffError.self) { _ = try await setup.driver.messageTask(side.id!, message: "hi", from: pilot) }
    }
}
