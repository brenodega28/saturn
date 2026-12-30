import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct MergeQueueTests {
    @MainActor final class Fixture {
        let harness: AgentHarness
        let driver: AgentRunDriver
        let engine: RunEngine
        var queue: MergeQueue
        let mainChat: Chat
        var wakes: [(chat: Chat, prompt: String)] = []
        var mergerPrompts: [(agent: Agent, prompt: String)] = []

        init(harness: AgentHarness) throws {
            self.harness = harness
            driver = AgentRunDriver(runtime: harness.runtime)
            driver.gitProvider = { harness.repo.git }
            engine = RunEngine(database: harness.database, driver: driver)
            driver.engine = engine
            queue = MergeQueue(driver: driver, engine: engine)
            mainChat = try harness.database.ensureMainChat(projectId: harness.project.id!)
            listen()
        }

        func listen() {
            queue.wakeCommander = { [weak self] chat, prompt in self?.wakes.append((chat, prompt)) }
            queue.mergeAgents.prepare = {}
            queue.mergeAgents.deliver = { [weak self] session, prompt in self?.mergerPrompts.append((session.agent, prompt)) }
        }

        func waitForMerger(prompts count: Int = 1) async throws {
            try await waitUntil { self.mergerPrompts.count >= count }
        }

        var merger: Agent? {
            try? harness.runtime.mergeAgent(inProject: projectId)?.agent
        }

        var projectId: Int64 { harness.project.id! }
        var git: GitClient { harness.repo.git }
        var root: URL { harness.repo.root }

        func approvedRun(_ title: String, files: [String: String], parent: Chat? = nil, in project: Project? = nil) async throws -> Run {
            let now = Date()
            let projectId = project?.id ?? projectId
            let manager = project.map { WorktreeManager(project: $0, git: git) } ?? harness.repo.manager
            let parentChat = try parent ?? (project == nil ? mainChat : harness.database.ensureMainChat(projectId: projectId))
            let task = try harness.database.insert(Chat(
                projectId: projectId, title: title, body: "", source: .chat, status: .running, kind: .task,
                parentChatId: parentChat.id, createdAt: now, updatedAt: now
            ))
            var run = try harness.database.insert(Run(
                projectId: projectId, taskId: task.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge,
                startedAt: now, title: title
            ), state: RunEngineState())
            _ = try harness.database.insert(RunStep(runId: run.id!, stepId: DeliveryPipeline.mergeID, status: .running, startedAt: now))
            let worktree = try await manager.create(agent: "delivery-run-\(run.id!)", slug: Slug.make(title), from: "main")
            for (file, contents) in files {
                try contents.write(to: worktree.path.appending(path: file), atomically: true, encoding: .utf8)
            }
            try await git.run(["add", "-A"], in: worktree.path)
            try await git.run(["commit", "-m", title], in: worktree.path)
            try queue.enqueue(run: run, deliveryBranch: worktree.branch!, baseBranch: "main")
            run = try #require(try harness.database.run(id: run.id!))
            return run
        }

        func notes(in chat: Chat? = nil) throws -> [String] {
            try harness.database.chatMessages(taskId: (chat ?? mainChat).id!).filter { $0.kind == .note }.map(\.text)
        }

        func state(of run: Run) throws -> MergeQueueState? {
            try queue.item(runId: run.id!)?.state
        }

        func mainLog() async throws -> [String] {
            try await git.run(["log", "--first-parent", "--format=%s", "main"], in: root).split(separator: "\n").map(String.init)
        }

        func mainFile(_ file: String) async throws -> String {
            try await git.run(["show", "main:\(file)"], in: root)
        }

        func drain() async {
            queue.kick(projectId: projectId)
            await queue.waitUntilIdle(projectId: projectId)
        }
    }

    func makeFixture() async throws -> Fixture {
        try Fixture(harness: try await AgentHarness.make())
    }

    func mergedTitles(_ log: [String]) -> [String] {
        log.compactMap { line in line.hasPrefix("Merge branch") ? line : nil }
    }

    @Test func enqueueingKeepsApprovalOrderAndPostsItsPlace() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let first = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let second = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])

        let items = try fixture.queue.items(projectId: fixture.projectId)
        #expect(items.map(\.runId) == [first.id!, second.id!])
        #expect(items.allSatisfy { $0.state == .queued && $0.parentChatId == fixture.mainChat.id })
        #expect(try fixture.notes() == ["Queued “Add alpha” to merge (#1)", "Queued “Add beta” to merge (#2)"])
        #expect(fixture.queue.entries.map(\.title) == ["Add alpha", "Add beta"])
        #expect(fixture.queue.entries.map(\.position) == [1, 2])
        #expect(try fixture.queue.enqueue(run: first, deliveryBranch: first.deliveryBranch!, baseBranch: "main").id == items[0].id)
    }

    @Test func threeTasksApprovedTogetherMergeOneAtATimeInApprovalOrder() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let runs = [
            try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"]),
            try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"]),
            try await fixture.approvedRun("Add gamma", files: ["gamma.txt": "c\n"]),
        ]
        let mergeHead = fixture.root.appending(path: ".git/MERGE_HEAD")
        var sawMidMerge = false
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if FileManager.default.fileExists(atPath: mergeHead.path) { sawMidMerge = true }
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        for _ in runs { fixture.queue.kick(projectId: fixture.projectId) }
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        watcher.cancel()

        #expect(!sawMidMerge)
        let merges = mergedTitles(try await fixture.mainLog())
        #expect(merges.count == 3)
        #expect(merges.reversed().map { $0.contains("add-alpha") || $0.contains("add-beta") || $0.contains("add-gamma") } == [true, true, true])
        #expect(merges.reversed()[0].contains("add-alpha") && merges.reversed()[1].contains("add-beta") && merges.reversed()[2].contains("add-gamma"))
        for run in runs {
            let done = try #require(try fixture.harness.database.run(id: run.id!))
            #expect(done.status == .succeeded)
            #expect(done.mergedAt != nil)
            #expect(try fixture.state(of: run) == .merged)
            #expect(try await !fixture.git.hasCommit("refs/heads/\(run.deliveryBranch!)", in: fixture.root))
        }
        let merged = try fixture.notes().filter { $0.hasPrefix("Merged") }
        #expect(merged.count == 3)
        #expect(merged[0].hasPrefix("Merged “Add alpha” into main · "))
        #expect(try await fixture.git.run(["status", "--porcelain", "--untracked-files=no"], in: fixture.root).isEmpty)
        #expect(try await fixture.harness.repo.manager.list().isEmpty)
        #expect(fixture.queue.entries.isEmpty)
    }

    @Test func theIntegrationMergeHappensOffTheCheckoutAndFastForwardsBase() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let run = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let before = try await fixture.git.run(["rev-parse", "main"], in: fixture.root).trimmed

        await fixture.drain()

        let reflog = try await fixture.git.run(["reflog", "-1", "--format=%gs", "main"], in: fixture.root)
        #expect(reflog.contains("Fast-forward"))
        let parents = try await fixture.git.run(["rev-list", "--parents", "-n", "1", "main"], in: fixture.root).split(separator: " ")
        #expect(parents.count == 3)
        #expect(parents[1].trimmingCharacters(in: .whitespacesAndNewlines) == before)
        #expect(try await fixture.mainFile("alpha.txt") == "a\n")
        #expect(try fixture.harness.database.run(id: run.id!)?.status == .succeeded)
        let finish = try fixture.harness.database.runSteps(runId: run.id!).last
        #expect(finish?.status == .succeeded)
    }

    @Test func aConflictMovesOnAndWakesTheMergeAgentWithItsFiles() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let first = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n"])
        let third = try await fixture.approvedRun("Add gamma", files: ["gamma.txt": "c\n"])

        await fixture.drain()

        #expect(try fixture.state(of: first) == .merged)
        #expect(try fixture.state(of: third) == .merged)
        let conflicted = try #require(try fixture.queue.item(runId: second.id!))
        #expect(conflicted.state == .conflict)
        #expect(conflicted.conflictFiles == ["README.md"])
        #expect(try fixture.harness.database.run(id: second.id!)?.status == .queuedToMerge)
        #expect(try fixture.notes().contains("Conflict merging “Also rewrite readme” in README.md. The merge agent is resolving it."))
        try await fixture.waitForMerger()
        #expect(fixture.wakes.isEmpty)
        #expect(fixture.mergerPrompts.count == 1)
        #expect(fixture.mergerPrompts.first?.agent.kind == .merger)
        #expect(fixture.mergerPrompts.first?.prompt.contains(HandoffTool.takeMergeConflict.qualifiedName) == true)
        #expect(fixture.mergerPrompts.first?.prompt.contains(HandoffTool.reportToCommander.qualifiedName) == true)
        #expect(fixture.mergerPrompts.first?.prompt.contains("README.md") == true)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: ".git/MERGE_HEAD").path))
        #expect(try await fixture.mainFile("README.md") == "first\n")
        #expect(fixture.queue.entries.map(\.state) == [.conflict])
        #expect(fixture.queue.entries.first?.currentConflict == ["README.md"])
        let task = try #require(try fixture.harness.database.task(id: second.taskId))
        #expect(fixture.driver.taskFacts(task).latestRun?.status == .queuedToMerge)
        #expect(ChatStage.of(fixture.driver.taskFacts(task)) == .queuedToMerge)
    }

    @Test func theMergeAgentTakesAConflictResolvesItRequeuesAndItMerges() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Also rewrite readme", files: ["README.md": "second\n", "notes.txt": "n\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        let merger = try #require(fixture.merger)

        #expect(fixture.driver.tools(for: merger) == HandoffTool.mergerTools)
        let listing = try await fixture.driver.receive(.mergeQueue, from: merger.id!)
        #expect(listing.contains("task \(second.taskId) “Also rewrite readme”: conflict; conflicts in README.md"))

        let taken = try await fixture.driver.receive(.takeMergeConflict(taskID: second.taskId), from: merger.id!)
        #expect(taken.contains("Conflicts in: README.md"))
        let item = try #require(try fixture.queue.item(runId: second.id!))
        #expect(item.state == .resolving)
        let adopted = try #require(try fixture.harness.database.agent(id: merger.id!))
        let worktree = try #require(adopted.worktreeURL)
        #expect(!adopted.readOnly)
        #expect(adopted.branch == second.deliveryBranch)
        #expect(try String(contentsOf: worktree.appending(path: "README.md"), encoding: .utf8).contains("<<<<<<<"))

        await #expect(throws: HandoffError.self) {
            _ = try await fixture.driver.receive(.requeueMerge(taskID: second.taskId, summary: "Too early", checks: []), from: merger.id!)
        }

        try "first\nsecond\n".write(to: worktree.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try await fixture.git.run(["add", "README.md"], in: worktree)
        try await fixture.git.run(["commit", "--no-edit"], in: worktree)
        let reply = try await fixture.driver.receive(
            .requeueMerge(taskID: second.taskId, summary: "Kept both lines", checks: ["swift test --filter Readme (passed)"]), from: merger.id!
        )
        #expect(reply.contains("back in the merge queue"))
        #expect(reply.contains(HandoffTool.reportToCommander.qualifiedName))
        #expect(try fixture.harness.database.agent(id: merger.id!)?.readOnly == true)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        #expect(try fixture.state(of: second) == .merged)
        #expect(try await fixture.mainFile("README.md") == "first\nsecond\n")
        #expect(try fixture.harness.database.run(id: second.id!)?.status == .succeeded)
        #expect(try fixture.notes().contains { $0.hasPrefix("Requeued “Also rewrite readme” to merge: Kept both lines") })
        #expect(try fixture.notes().contains { $0.hasPrefix("Merged “Also rewrite readme” into main · ") })
        #expect(try fixture.queue.item(runId: second.id!)?.note?.contains("swift test --filter Readme") == true)
        #expect(fixture.wakes.isEmpty)
    }

    @Test func reorderingChangesWhichTaskMergesFirst() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        let gamma = try await fixture.approvedRun("Add gamma", files: ["gamma.txt": "c\n"])

        try fixture.queue.reorder(projectId: fixture.projectId, taskIds: [gamma.taskId, alpha.taskId])
        #expect(fixture.queue.entries.map(\.title) == ["Add gamma", "Add alpha", "Add beta"])
        #expect(throws: MergeQueueError.self) { try fixture.queue.reorder(projectId: fixture.projectId, taskIds: [9999]) }

        await fixture.drain()
        let merges = Array(mergedTitles(try await fixture.mainLog()).reversed())
        #expect(merges.count == 3)
        #expect(merges[0].contains("add-gamma") && merges[1].contains("add-alpha") && merges[2].contains("add-beta"))
        _ = beta
    }
}

@MainActor
@Suite(.serialized) struct MergeQueueRecoveryTests {
    typealias Fixture = MergeQueueTests.Fixture

    func makeFixture() async throws -> Fixture { try await MergeQueueTests().makeFixture() }
    func mergedTitles(_ log: [String]) -> [String] { MergeQueueTests().mergedTitles(log) }

    @Test func aHeldTaskMergesRightAfterTheTaskItWaitsFor() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        _ = try await fixture.approvedRun("Add gamma", files: ["gamma.txt": "c\n"])
        _ = try await fixture.approvedRun("Add delta", files: ["delta.txt": "d\n"])

        try fixture.queue.hold(taskId: alpha.taskId, until: beta.taskId)
        #expect(fixture.queue.entries.first?.state == .held)
        #expect(fixture.queue.entries.first?.holdUntilTitle == "Add beta")
        #expect(throws: MergeQueueError.self) { try fixture.queue.hold(taskId: beta.taskId, until: alpha.taskId) }

        await fixture.drain()
        let merges = Array(mergedTitles(try await fixture.mainLog()).reversed())
        #expect(merges.count == 4)
        let order = merges.map { line in ["alpha", "beta", "gamma", "delta"].first { line.contains("add-\($0)") } ?? "" }
        #expect(order == ["beta", "alpha", "gamma", "delta"])
    }

    @Test func releasingAHoldPutsTheTaskBackInLine() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        try fixture.queue.hold(taskId: alpha.taskId, until: 4242)
        await fixture.drain()
        #expect(try fixture.state(of: alpha) == .held)

        try fixture.queue.hold(taskId: alpha.taskId, until: nil)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        #expect(try fixture.state(of: alpha) == .merged)
    }

    @Test func aDirtyCheckoutBlocksTheQueueAndWakesTheMergeAgentOnceToReportIt() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        try "local edit\n".write(to: fixture.root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        await fixture.drain()
        _ = try await fixture.approvedRun("Add gamma", files: ["gamma.txt": "c\n"])
        await fixture.drain()

        let blocked = try #require(try fixture.queue.item(runId: alpha.id!))
        #expect(blocked.state == .failed)
        #expect(blocked.error?.contains("uncommitted changes") == true)
        #expect(try fixture.state(of: beta) == .queued)
        try await fixture.waitForMerger()
        #expect(fixture.mergerPrompts.count == 1)
        #expect(fixture.mergerPrompts.first?.prompt.contains(HandoffTool.reportToCommander.qualifiedName) == true)
        #expect(fixture.mergerPrompts.first?.prompt.contains("needs_user") == true)
        #expect(fixture.mergerPrompts.first?.prompt.contains("once") == true)
        #expect(fixture.wakes.isEmpty)
        #expect(try fixture.notes().filter { $0.hasPrefix("Merge queue blocked") }.count == 1)
        #expect(try await fixture.git.run(["status", "--porcelain", "--untracked-files=no"], in: fixture.root).contains("README.md"))
        #expect(fixture.queue.entries.first?.state == .failed)

        try await fixture.git.run(["checkout", "--", "README.md"], in: fixture.root)
        try await fixture.queue.requeue(taskId: alpha.taskId, summary: "The user committed their change")
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)
        #expect(mergedTitles(try await fixture.mainLog()).count == 3)
        #expect(fixture.mergerPrompts.count == 1)
    }

    @Test func aTaskQueuedWhileFinishIsStillRunningWaitsInsteadOfFailing() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        var beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        beta.status = .running
        try fixture.harness.database.save(beta)

        await fixture.drain()

        #expect(try fixture.state(of: alpha) == .merged)
        #expect(try fixture.state(of: beta) == .queued)
        #expect(try fixture.harness.database.run(id: beta.id!)?.status == .running)
        #expect(fixture.wakes.isEmpty)

        beta.status = .queuedToMerge
        try fixture.harness.database.save(beta)
        fixture.engine.queuedToMerge?(beta)
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        #expect(try fixture.state(of: beta) == .merged)
        #expect(try fixture.harness.database.run(id: beta.id!)?.status == .succeeded)
        #expect(try await fixture.mainFile("beta.txt") == "b\n")
    }

    @Test func restartingMidMergeResumesWithoutMergingTwice() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        let alpha = try await fixture.approvedRun("Add alpha", files: ["alpha.txt": "a\n"])
        let beta = try await fixture.approvedRun("Add beta", files: ["beta.txt": "b\n"])
        try await fixture.git.run(["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost", "merge", "--no-ff", "--no-edit", alpha.deliveryBranch!], in: fixture.root)
        try await fixture.harness.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = 'merging' WHERE runId = ?", arguments: [alpha.id!])
        }
        let landed = try await fixture.git.run(["rev-parse", "main"], in: fixture.root).trimmed

        fixture.queue = MergeQueue(driver: fixture.driver, engine: fixture.engine)
        fixture.listen()
        try fixture.queue.recover()
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        #expect(try fixture.state(of: alpha) == .merged)
        #expect(try fixture.state(of: beta) == .merged)
        #expect(try fixture.harness.database.run(id: alpha.id!)?.status == .succeeded)
        let merges = mergedTitles(try await fixture.mainLog())
        #expect(merges.count == 2)
        #expect(merges.filter { $0.contains("add-alpha") }.count == 1)
        let parents = try await fixture.git.run(["rev-list", "--parents", "-n", "1", "main"], in: fixture.root).split(separator: " ")
        #expect(parents[1].trimmingCharacters(in: .whitespacesAndNewlines) == landed)
        #expect(try fixture.notes().filter { $0.hasPrefix("Merged “Add alpha”") }.count == 1)
    }

    @Test func restartingHandsConflictAndResolvingItemsToTheMergeAgentAgain() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Rewrite readme again", files: ["README.md": "second\n"])
        let third = try await fixture.approvedRun("Rewrite readme once more", files: ["README.md": "third\n"])
        await fixture.drain()
        try await fixture.waitForMerger()
        try await fixture.harness.database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = 'resolving' WHERE runId = ?", arguments: [second.id!])
        }
        #expect(try fixture.state(of: third) == .conflict)

        fixture.queue = MergeQueue(driver: fixture.driver, engine: fixture.engine)
        fixture.listen()
        try fixture.queue.recover()
        try fixture.queue.recover()
        try await fixture.waitForMerger(prompts: 2)
        try await Task.sleep(for: .milliseconds(60))

        let agents = fixture.queue.mergeAgents
        #expect(agents.current[fixture.projectId] == second.taskId)
        #expect(agents.waiting(projectId: fixture.projectId) == [third.taskId])
        #expect(fixture.mergerPrompts.count == 2)
        #expect(fixture.mergerPrompts[1].prompt.contains("merging task \(second.taskId)"))
        #expect(!fixture.mergerPrompts[1].prompt.contains("Message from the Commander"))
    }

    @Test func globalCommanderTasksQueueInTheirProjectAndConflictsGoToTheProjectsMergeAgent() async throws {
        let fixture = try await makeFixture()
        defer { fixture.harness.cleanUp() }
        _ = try fixture.harness.database.globalProject(home: fixture.harness.data)
        let global = try fixture.harness.database.generalChat()
        _ = try await fixture.approvedRun("Rewrite readme", files: ["README.md": "first\n"])
        let theirs = try await fixture.approvedRun("Global readme", files: ["README.md": "global\n"], parent: global)

        let item = try #require(try fixture.queue.item(runId: theirs.id!))
        #expect(item.projectId == fixture.projectId)
        #expect(try fixture.notes(in: global) == ["Queued “Global readme” to merge (#2)"])
        #expect(MergeQueueEntry.shown(in: global, isGlobal: true, entries: fixture.queue.entries).map(\.title) == ["Global readme"])
        #expect(MergeQueueEntry.shown(in: fixture.mainChat, isGlobal: false, entries: fixture.queue.entries).count == 2)

        await fixture.drain()
        #expect(try fixture.state(of: theirs) == .conflict)
        #expect(fixture.wakes.isEmpty)
        #expect(try fixture.notes(in: global).contains("Conflict merging “Global readme” in README.md. The merge agent is resolving it."))
        try await fixture.waitForMerger()
        #expect(fixture.mergerPrompts.first?.agent.projectId == fixture.projectId)

        let globalProject = try #require(try fixture.harness.database.existingGlobalProject())
        let general = try fixture.harness.runtime.createChatOwner(in: globalProject, taskId: global.id!).agent
        let generalTools = fixture.driver.tools(for: general)
        #expect(HandoffTool.mergeQueueTools.isSubset(of: generalTools))
        #expect(!generalTools.contains(.takeMergeConflict) && !generalTools.contains(.requeueMerge) && !generalTools.contains(.messageMergeAgent))
        await #expect(throws: HandoffError.notAllowed(AgentRunDriver.mergeAgentOnly)) {
            _ = try await fixture.driver.receive(.takeMergeConflict(taskID: theirs.taskId), from: general.id!)
        }
        let taken = try await fixture.driver.receive(.takeMergeConflict(taskID: theirs.taskId), from: fixture.merger!.id!)
        #expect(taken.contains("Conflicts in: README.md"))
    }

    @Test func approvingTheFinalStepQueuesTheRunAndItMerges() async throws {
        let harness = try await AgentHarness.make(mode: "workflow")
        defer { harness.cleanUp() }
        try LegacyWorkflows.install(repository: harness.repo.root)
        try await harness.repo.git.run(["add", ".saturn"], in: harness.repo.root)
        try await harness.repo.git.run(["commit", "-m", "Add Saturn config"], in: harness.repo.root)
        let fixture = try Fixture(harness: harness)
        fixture.driver.pollInterval = .milliseconds(20)
        let now = Date()
        let task = try harness.database.insert(Chat(
            projectId: fixture.projectId, title: "Add gamma", body: "One file.", source: .chat, status: .incoming, kind: .task,
            parentChatId: fixture.mainChat.id, createdAt: now, updatedAt: now
        ))
        let project = try #require(try harness.database.project(id: fixture.projectId))
        let run = try fixture.engine.start(task: task, project: project, crew: WorkflowHarness.reviewOnly)
        try await waitUntil(timeout: .seconds(30)) { fixture.engine.holds[run.id!]?.reason == .approval }

        try fixture.engine.resolveApproval(run, approved: true)
        try await waitUntil(timeout: .seconds(30)) { (try? harness.database.run(id: run.id!))??.status == .succeeded }
        await fixture.queue.waitUntilIdle(projectId: fixture.projectId)

        let notes = try fixture.notes()
        #expect(notes.contains("Queued “Add gamma” to merge (#1)"))
        #expect(notes.contains { $0.hasPrefix("Merged “Add gamma” into main · ") })
        #expect(try fixture.state(of: run) == .merged)
        #expect(try harness.database.run(id: run.id!)?.mergedAt != nil)
        #expect(try await harness.repo.manager.list().isEmpty)
    }
}
