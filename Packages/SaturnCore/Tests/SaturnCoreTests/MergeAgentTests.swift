import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct MergeAgentTests {
    typealias Fixture = MergeQueueTests.Fixture

    func makeFixture(mode: String = "normal") async throws -> Fixture {
        try Fixture(harness: try await AgentHarness.make(mode: mode))
    }

    func liveFixture() async throws -> (Fixture, AgentSession) {
        let fixture = try await makeFixture(mode: "workflow")
        fixture.driver.pollInterval = .milliseconds(20)
        try await fixture.driver.ensureServer()
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!)
        fixture.queue.mergeAgents.prepare = { [weak driver = fixture.driver] in try await driver?.ensureServer() }
        fixture.queue.mergeAgents.deliver = { session, prompt in session.send(prompt) }
        fixture.queue.wakeCommander = { [weak fixture] chat, prompt in
            fixture?.wakes.append((chat, prompt))
            commander.send(prompt)
        }
        return (fixture, commander)
    }

    func reports(_ fixture: Fixture) throws -> [ChatMessage] {
        try fixture.harness.database.chatMessages(taskId: fixture.mainChat.id!).filter { MergeReportTitle.parse($0.title) != nil }
    }

    func fakeFile(_ fixture: Fixture, _ name: String) -> String {
        (try? String(contentsOf: fixture.harness.bin.appending(path: name), encoding: .utf8)) ?? ""
    }

    // MARK: End to end with fake claude

    @Test func aConflictGoesToTheMergeAgentWhichResolvesRequeuesReportsAndTheTaskMerges() async throws {
        let (fixture, commander) = try await liveFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])

        await fixture.drain()
        try await waitUntil(timeout: .seconds(60)) { (try? fixture.harness.database.run(id: second.id!))??.status == .succeeded }
        try await waitUntil(timeout: .seconds(30)) { !commander.isRunning && ((try? reports(fixture)) ?? []).count == 1 }

        let merger = try #require(fixture.merger)
        #expect(merger.kind == .merger)
        #expect(merger.model == ModelCatalog.midModel(for: .claude))
        #expect(merger.taskId == nil && merger.runId == nil)
        #expect(merger.readOnly && merger.worktreePath == nil)
        #expect(try fixture.harness.database.run(id: second.id!)?.status == .succeeded)
        let readme = try await fixture.mainFile("README.md")
        #expect(readme.contains("first") && readme.contains("second") && !readme.contains("<<<<<<<"))
        #expect(fakeFile(fixture, "merge-tasks.log").split(separator: "\n") == ["\(second.taskId)"])

        let notes = try reports(fixture)
        #expect(notes.count == 1)
        #expect(notes.first?.title == "merge-report:\(second.taskId):resolved")
        #expect(notes.first?.text.contains("make test passed") == true)
        #expect(fixture.wakes.isEmpty)
        let commanderAgent = try #require(try fixture.harness.database.agent(id: commander.id))
        #expect(commanderAgent.worktreePath == nil)
        #expect(try fixture.harness.database.chatMessages(taskId: fixture.mainChat.id!).allSatisfy { $0.kind != .agent || !$0.text.contains("Resolved and requeued") })

        let spent = try await fixture.harness.database.writer.read { db in
            try Double.fetchOne(db, sql: "SELECT SUM(costUSD) FROM usage WHERE agentId = ?", arguments: [merger.id!]) ?? 0
        }
        #expect(spent > 0)
    }

    @Test func aMergeAgentThatNeedsTheUserGetsTheAnswerRelayedByTheCommander() async throws {
        let (fixture, commander) = try await liveFixture()
        defer { fixture.harness.cleanUp() }
        try "yes".write(to: fixture.harness.bin.appending(path: "merge-needs-user"), atomically: true, encoding: .utf8)
        _ = try await fixture.approvedRun("Name the tier Gold", files: ["README.md": "Gold\n"])
        let second = try await fixture.approvedRun("Name the tier Premium", files: ["README.md": "Premium\n"])

        await fixture.drain()
        try await waitUntil(timeout: .seconds(60)) {
            (try? fixture.harness.database.chatRequests(taskId: fixture.mainChat.id!))?.contains { $0.kind == .question } == true
        }
        #expect(try reports(fixture).map(\.title) == ["merge-report:\(second.taskId):needs-user"])
        #expect(try reports(fixture).first?.text.contains("Question: Keep the Gold tier name or the Premium one?") == true)
        #expect(fixture.wakes.first?.prompt.contains(HandoffTool.askHuman.qualifiedName) == true)
        #expect(fixture.wakes.first?.prompt.contains(HandoffTool.messageMergeAgent.qualifiedName) == true)
        #expect(try fixture.state(of: second) == .resolving)

        try await waitUntil(timeout: .seconds(30)) { !commander.isRunning }
        commander.send("MERGE-RELAY the user answered: keep Gold")
        try await waitUntil(timeout: .seconds(60)) { (try? fixture.harness.database.run(id: second.id!))??.status == .succeeded }

        #expect(fakeFile(fixture, "merge-answer.txt").contains("The user says: keep Gold."))
        try await waitUntil(timeout: .seconds(30)) { ((try? reports(fixture)) ?? []).count == 2 }
        #expect(try reports(fixture).map(\.title) == ["merge-report:\(second.taskId):needs-user", "merge-report:\(second.taskId):resolved"])
    }

    // MARK: Routing

    @Test func conflictsInOneProjectGoToTheSameMergeAgentOneAfterAnother() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Rewrite readme again", files: ["README.md": "second\n"])
        let third = try await fixture.approvedRun("Rewrite readme once more", files: ["README.md": "third\n"])

        await fixture.drain()
        try await fixture.waitForMerger()
        #expect(fixture.mergerPrompts.count == 1)
        #expect(fixture.mergerPrompts[0].prompt.contains("merging task \(second.taskId)"))
        #expect(fixture.queue.mergeAgents.waiting(projectId: fixture.projectId) == [third.taskId])
        let merger = try #require(fixture.merger)

        _ = try await fixture.driver.receive(.reportToCommander(MergeReport(summary: "Can’t reconcile yet")), from: merger.id!)
        try await fixture.waitForMerger(prompts: 2)
        #expect(fixture.mergerPrompts[1].prompt.contains("merging task \(third.taskId)"))
        #expect(fixture.mergerPrompts[1].agent.id == merger.id)
        #expect(try fixture.harness.database.agents(inProject: fixture.projectId).count { $0.kind == .merger } == 1)
        #expect(try reports(fixture).map(\.title) == ["merge-report:\(second.taskId):blocked"])
        #expect(fixture.wakes.count == 1)
    }

    @Test func aNeedsUserReportKeepsTheMergeAgentOnItsTaskUntilItReportsAgain() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Rewrite readme again", files: ["README.md": "second\n"])
        let third = try await fixture.approvedRun("Rewrite readme once more", files: ["README.md": "third\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let merger = try #require(fixture.merger)
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent
        let agents = fixture.queue.mergeAgents

        _ = try await fixture.driver.receive(.reportToCommander(MergeReport(summary: "Gold or Premium?", needsUser: true, question: "Which name?")), from: merger.id!)
        try await Task.sleep(for: .milliseconds(60))
        #expect(fixture.mergerPrompts.count == 1)
        #expect(agents.current[fixture.projectId] == second.taskId)
        #expect(agents.awaitingUser == [fixture.projectId])
        #expect(agents.waiting(projectId: fixture.projectId) == [third.taskId])

        _ = try await fixture.driver.receive(.messageMergeAgent("Keep Gold"), from: commander.id!)
        #expect(fixture.mergerPrompts.count == 2)
        #expect(agents.awaitingUser.isEmpty)
        #expect(agents.current[fixture.projectId] == second.taskId)

        _ = try await fixture.driver.receive(.reportToCommander(MergeReport(summary: "Kept Gold")), from: merger.id!)
        try await fixture.waitForMerger(prompts: 3)
        #expect(fixture.mergerPrompts[2].prompt.contains("merging task \(third.taskId)"))
        #expect(try reports(fixture).map(\.title) == ["merge-report:\(second.taskId):needs-user", "merge-report:\(second.taskId):blocked"])
    }

    @Test func conflictsInTwoProjectsRunInParallelWithTheirOwnMergeAgents() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let otherRepo = try await TestRepository.make()
        defer { otherRepo.delete() }
        let other = try fixture.harness.database.openProject(at: otherRepo.root)

        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        _ = try await fixture.approvedRun("Rewrite readme again", files: ["README.md": "second\n"])
        _ = try await fixture.approvedRun("Other readme", files: ["README.md": "one\n"], in: other)
        _ = try await fixture.approvedRun("Other readme again", files: ["README.md": "two\n"], in: other)

        fixture.queue.kick(projectId: fixture.projectId)
        fixture.queue.kick(projectId: other.id!)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        await fixture.queue.waitUntilIdle(projectId: other.id!)
        try await fixture.waitForMerger(prompts: 2)

        let agents = Set(fixture.mergerPrompts.map(\.agent.id))
        #expect(agents.count == 2)
        #expect(Set(fixture.mergerPrompts.map(\.agent.projectId)) == [fixture.projectId, other.id!])
    }

    // MARK: Tools

    @Test func onlyTheMergeAgentTakesAndRequeuesConflicts() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent
        let merger = try #require(fixture.merger)

        let tools = fixture.driver.tools(for: commander)
        #expect(tools.isSuperset(of: [.mergeQueue, .reorderMergeQueue, .holdMerge, .removeFromMergeQueue, .messageMergeAgent]))
        #expect(tools.isDisjoint(with: [.takeMergeConflict, .requeueMerge, .reportToCommander]))
        #expect(fixture.driver.tools(for: merger) == [.mergeQueue, .takeMergeConflict, .requeueMerge, .removeFromMergeQueue, .reportToCommander, .readChat])

        for message in [HandoffMessage.takeMergeConflict(taskID: second.taskId), .requeueMerge(taskID: second.taskId, summary: "x", checks: [])] {
            do {
                _ = try await fixture.driver.receive(message, from: commander.id!)
                Issue.record("A Commander ran \(message)")
            } catch HandoffError.notAllowed(let reason) {
                #expect(reason.contains("merge agent"))
            }
        }
        await #expect(throws: HandoffError.self) {
            _ = try await fixture.driver.receive(.reportToCommander(MergeReport(summary: "x")), from: commander.id!)
        }
        await #expect(throws: HandoffError.self) {
            _ = try await fixture.driver.receive(.reorderMergeQueue(taskIDs: [second.taskId]), from: merger.id!)
        }
        #expect(try fixture.queue.item(runId: second.id!)?.state == .conflict)
    }

    @Test func messageMergeAgentDeliversToTheProjectsMergeAgent() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent
        await #expect(throws: HandoffError.self) {
            _ = try await fixture.driver.receive(.messageMergeAgent("Keep Gold"), from: commander.id!)
        }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        _ = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await fixture.waitForMerger()

        let reply = try await fixture.driver.receive(.messageMergeAgent("Keep Gold"), from: commander.id!)
        #expect(reply.contains("Sent to the merge agent"))
        #expect(fixture.mergerPrompts.last?.prompt == "Message from the Commander:\n\nKeep Gold")
    }

    @Test func messageMergeAgentHandsAStuckConflictToANewMergeAgentWhenNoneIsWorking() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let oldMerger = try #require(fixture.merger)
        try await fixture.harness.database.writer.write { db in
            try db.execute(sql: "UPDATE agent SET archivedAt = ? WHERE id = ?", arguments: [Date(), oldMerger.id!])
        }
        fixture.queue = MergeQueue(driver: fixture.driver, engine: fixture.engine)
        fixture.listen()
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent

        let reply = try await fixture.driver.receive(.messageMergeAgent("Keep Gold"), from: commander.id!)
        try await fixture.waitForMerger(prompts: 2)

        #expect(reply.contains("No merge agent was working on task \(second.taskId)"))
        let prompt = try #require(fixture.mergerPrompts.last?.prompt)
        #expect(prompt.contains("merging task \(second.taskId)"))
        #expect(prompt.hasSuffix("\n\nMessage from the Commander:\n\nKeep Gold"))
        let merger = try #require(fixture.merger)
        #expect(merger.id != oldMerger.id && fixture.mergerPrompts.last?.agent.id == merger.id)
        #expect(fixture.queue.mergeAgents.current[fixture.projectId] == second.taskId)
    }

    @Test func messageMergeAgentRefusesWhenNothingIsInConflictOrFailed() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        await fixture.drain()
        #expect(try fixture.state(of: alpha) == .merged)

        do {
            _ = try await fixture.driver.receive(.messageMergeAgent("Keep Gold"), from: commander.id!)
            Issue.record("message_merge_agent didn’t refuse")
        } catch HandoffError.notAllowed(let reason) {
            #expect(reason.contains("Nothing in this project’s merge queue is in conflict or failed"))
        }
        #expect(fixture.mergerPrompts.isEmpty && fixture.merger == nil)
    }

    @Test func aMergeAgentThatGivesUpCanBeRetriedWithMessageMergeAgent() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        try await fixture.driver.ensureServer()
        fixture.queue.mergeAgents.deliver = { [weak fixture] session, prompt in
            fixture?.mergerPrompts.append((session.agent, prompt))
            session.send(prompt)
        }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await waitUntil(timeout: .seconds(60)) { fixture.wakes.contains { $0.prompt.contains("ended its turn twice") } }

        let note = try #require(try fixture.notes().first { $0.contains("ended its turn twice without reporting on task \(second.taskId)") })
        #expect(!note.contains(HandoffTool.messageMergeAgent.qualifiedName))
        #expect(fixture.wakes.last?.prompt.contains("This is retry 1 of 2") == true)
        #expect(fixture.queue.mergeAgents.current[fixture.projectId] == nil)
        let merger = try #require(fixture.merger)
        try await waitUntil(timeout: .seconds(30)) { fixture.harness.runtime.session(for: merger)?.isRunning == false }
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent

        let before = fixture.mergerPrompts.count
        let reply = try await fixture.driver.receive(.messageMergeAgent("Try again"), from: commander.id!)
        try await fixture.waitForMerger(prompts: before + 1)

        #expect(reply.contains("handed it the conflict again"))
        let retry = fixture.mergerPrompts[before]
        #expect(retry.agent.id == merger.id)
        #expect(retry.prompt.contains("merging task \(second.taskId)"))
        #expect(retry.prompt.hasSuffix("Message from the Commander:\n\nTry again"))
    }

    @Test func theStoppedPromptSendsTheCommanderToRetryWithMessageMergeAgent() {
        let note = MergeAgents.gaveUp(taskId: 277)
        #expect(note.hasPrefix("The merge agent ended its turn twice without reporting on task 277."))
        let retry = MergeQueue.stoppedPrompt(taskId: 277, reason: note, plan: .retry(1))
        #expect(retry.contains(HandoffTool.messageMergeAgent.qualifiedName))
        #expect(retry.contains("Saturn hands the task to a merge agent again"))
        #expect(retry.contains("don’t tell the user while retries are left"))
        let spent = MergeQueue.stoppedPrompt(taskId: 277, reason: note, plan: .spent)
        #expect(spent.contains("don’t retry it on your own") && spent.contains("Tell the user what was tried and exactly what you need"))
        let blocked = MergeQueue.stoppedPrompt(taskId: 277, reason: note, plan: .userMustFixCheckout)
        #expect(blocked.contains("agents must not change it") && blocked.contains(HandoffTool.askHuman.qualifiedName))
    }

    @Test func reportToCommanderDecodesItsArguments() throws {
        let report = try HandoffTool.reportToCommander.decode(.object(["summary": .string("Blocked"), "needs_user": .bool(true), "question": .string("Gold or Premium?")]))
        #expect(report == .reportToCommander(MergeReport(summary: "Blocked", needsUser: true, question: "Gold or Premium?")))
        #expect(throws: HandoffError.missing("question")) { try HandoffTool.reportToCommander.decode(.object(["summary": .string("x"), "needs_user": .bool(true)])) }
        #expect(throws: HandoffError.missing("text")) { try HandoffTool.messageMergeAgent.decode(.object([:])) }
        #expect(MergeReportTitle.parse("merge-report:12:needs-user") == MergeReportTitle(taskId: 12, state: .needsUser))
        #expect(MergeReportTitle.parse("task-report:12:finished") == nil)
    }

    // MARK: Hidden

    @Test func theMergeAgentIsHiddenFromListingsButCountsInUsage() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        _ = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let merger = try #require(fixture.merger)
        let commander = try fixture.harness.runtime.createChatOwner(in: fixture.harness.project, taskId: fixture.mainChat.id!).agent

        #expect(merger.isHidden && !commander.isHidden)
        #expect(!AgentKind.allCases.contains(.merger))
        #expect(AgentKind(id: "merger") == .merger)
        let listing = try await fixture.driver.receive(.listAgents, from: commander.id!)
        #expect(!listing.contains(merger.name))
        await #expect(throws: HandoffError.self) {
            _ = try await fixture.driver.receive(.agentMessage(agent: merger.name, message: "hi"), from: commander.id!)
        }
        let chats = try await fixture.harness.database.writer.read { db in try Chat.fetchAll(db) }
        #expect(chats.allSatisfy { $0.id != merger.taskId })

        let projectId = fixture.projectId
        let entry = UsageEntry(projectId: projectId, agentId: merger.id, model: merger.model, costUSD: 1.5, recordedAt: .now)
        try await fixture.harness.database.writer.write { db in
            var row = entry
            try row.insert(db)
        }
        let projectSpend = try await fixture.harness.database.writer.read { db in
            try Double.fetchOne(db, sql: "SELECT SUM(costUSD) FROM usage WHERE projectId = ?", arguments: [projectId]) ?? 0
        }
        #expect(projectSpend >= 1.5)
    }

    // MARK: Grouping

    @Test func queuedTasksLeaveTheirGroupForTheMergeQueueInQueueOrder() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        try fixture.queue.reorder(projectId: fixture.projectId, taskIds: [beta.taskId])
        let building = try fixture.harness.database.insert(Chat(
            projectId: fixture.projectId, title: "Still building", body: "", source: .chat, status: .running, kind: .task,
            parentChatId: fixture.mainChat.id, createdAt: .now, updatedAt: .now
        ))

        let tasks = try await fixture.harness.database.writer.read { db in try Chat.filter(Column("kind") == "task").fetchAll(db) }
        let entries = fixture.queue.entries
        func group() -> [ChatGroup: [String]] {
            ChatGroup.groupedTasks(
                tasks, chat: { $0 }, stage: { ChatStage.of(fixture.driver.taskFacts($0)) }, lastActivity: \.updatedAt,
                queueEntry: { task in entries.first { $0.taskId == task.id } }
            ).mapValues { $0.map(\.title) }
        }
        let groups = group()
        #expect(groups[.mergeQueue] == ["Add beta", "Rewrite readme", "Add alpha"])
        #expect(groups[.inProgress] == nil)
        #expect(groups[.notStarted] == [building.title])
        #expect(entries.map(\.state.title) == ["Queued", "Queued", "Queued"])

        await fixture.drain()
        let merged = try await fixture.harness.database.writer.read { db in try Chat.filter(Column("kind") == "task").fetchAll(db) }
        let after = ChatGroup.groupedTasks(
            merged, chat: { $0 }, stage: { ChatStage.of(fixture.driver.taskFacts($0)) }, lastActivity: \.updatedAt,
            queueEntry: { task in fixture.queue.entries.first { $0.taskId == task.id } }
        )
        #expect(after[.mergeQueue] == nil)
        #expect(Set(after[.finished]?.map(\.title) ?? []) == ["Rewrite readme", "Add alpha", "Add beta"])
        _ = alpha
    }

    @Test func groupingKeepsOnlyLiveQueueStates() {
        let now = Date()
        func task(_ id: Int64) -> Chat {
            Chat(id: id, projectId: 1, title: "\(id)", body: "", source: .chat, status: .running, kind: .task, parentChatId: 9, createdAt: now, updatedAt: now)
        }
        func entry(_ taskId: Int64, _ state: MergeQueueState, _ position: Int) -> MergeQueueEntry {
            MergeQueueEntry(id: taskId, projectId: 1, taskId: taskId, runId: taskId, ownerChatId: 9, title: "\(taskId)", state: state, position: position)
        }
        let entries = [entry(1, .failed, 3), entry(2, .resolving, 1), entry(3, .merged, 2), entry(4, .held, 2)]
        let groups = ChatGroup.groupedTasks(
            [task(1), task(2), task(3), task(4), task(5)], chat: { $0 }, stage: { _ in .queuedToMerge }, lastActivity: { _ in now },
            queueEntry: { chat in entries.first { $0.taskId == chat.id } }
        )
        #expect(groups[.mergeQueue]?.compactMap(\.id) == [2, 4, 1])
        #expect(groups[.inProgress]?.compactMap(\.id).sorted() == [3, 5])
    }
}
