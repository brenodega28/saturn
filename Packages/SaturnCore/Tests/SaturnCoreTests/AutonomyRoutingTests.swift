import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct StallRoutingTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor final class Desk {
        let database: AppDatabase
        let reporter: StallReporter
        let builder: Agent
        var nudges: [String] = []
        var hasPilot = true

        init(start: Date) throws {
            database = try AppDatabase.inMemory()
            let projectId = try #require(try database.openProject(at: URL(fileURLWithPath: "/tmp/shop-\(UUID().uuidString)")).id)
            let task = try database.insert(Chat(projectId: projectId, title: "Refunds", body: "", source: .chat, status: .running, createdAt: start, updatedAt: start))
            let run = try database.insert(Run(projectId: projectId, taskId: try #require(task.id), workflow: "w", status: .running, startedAt: start), state: RunEngineState())
            builder = try database.insert(Agent(projectId: projectId, runId: run.id, role: "builder", name: "dev-1", status: .working, createdAt: start, updatedAt: start))
            reporter = StallReporter(database: database)
        }

        func sweep(lastOutput: Date, workerOutput: Date, now: Date) throws -> Int {
            let worker = StalledWorker(agent: builder, lastOutputAt: lastOutput, workerOutputAt: workerOutput, stallMinutes: 10)
            return try reporter.report([worker], now: now, pilot: { _ in
                guard self.hasPilot else { return nil }
                return { self.nudges.append($0) }
            }).count
        }
    }

    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    @Test func thePilotIsNudgedTwiceAStallWindowApartBeforeTheUserSeesACard() throws {
        let desk = try Desk(start: start)
        var cards: [Double: Int] = [:]
        for minute in stride(from: 9.0, through: 45, by: 1) {
            let raised = try desk.sweep(lastOutput: start, workerOutput: start, now: at(minute))
            if raised > 0 { cards[minute] = raised }
            #expect(desk.nudges.count == (minute < 10 ? 0 : minute < 20 ? 1 : 2))
        }
        #expect(cards == [30: 1])
        #expect(desk.nudges.first?.contains("message 1 of 2") == true)
        #expect(desk.nudges.last?.contains("message 2 of 2") == true)
        #expect(desk.nudges.allSatisfy { $0.hasPrefix("Saturn (not the user):") })
    }

    @Test func withoutAPilotTheCardIsRaisedAtOnce() throws {
        let desk = try Desk(start: start)
        desk.hasPilot = false
        #expect(try desk.sweep(lastOutput: start, workerOutput: start, now: at(10)) == 1)
        #expect(desk.nudges.isEmpty)
    }

    @Test func losingThePilotAfterANudgeRaisesTheCardWithoutWaiting() throws {
        let desk = try Desk(start: start)
        #expect(try desk.sweep(lastOutput: start, workerOutput: start, now: at(10)) == 0)
        desk.hasPilot = false
        #expect(try desk.sweep(lastOutput: start, workerOutput: start, now: at(11)) == 1)
    }

    @Test func workerOutputStartsTheNudgesOver() throws {
        let desk = try Desk(start: start)
        for minute in [10.0, 20] { #expect(try desk.sweep(lastOutput: start, workerOutput: start, now: at(minute)) == 0) }
        for minute in [35.0, 45] { #expect(try desk.sweep(lastOutput: at(25), workerOutput: at(25), now: at(minute)) == 0) }
        #expect(desk.nudges.count == 4)
        #expect(desk.nudges[2].contains("message 1 of 2"))
        #expect(try desk.sweep(lastOutput: at(25), workerOutput: at(25), now: at(55)) == 1)
    }

    @Test func aRelaunchWithoutOutputKeepsTheNudgeCount() throws {
        let desk = try Desk(start: start)
        #expect(try desk.sweep(lastOutput: start, workerOutput: start, now: at(10)) == 0)
        #expect(try desk.sweep(lastOutput: at(12), workerOutput: start, now: at(22)) == 0)
        #expect(desk.nudges.last?.contains("message 2 of 2") == true)
        #expect(try desk.sweep(lastOutput: at(24), workerOutput: start, now: at(34)) == 1)
        #expect(desk.nudges.count == 2)
    }
}

@MainActor
@Suite struct AutonomyPromptTests {
    @Test(arguments: GrillLevel.allCases)
    func everyMainAndTaskChatCarriesItsGrillLevel(level: GrillLevel) {
        let main = Chat(projectId: 1, title: "Main", body: "", source: .chat, status: .running, grillLevel: level, kind: .chat, createdAt: .now, updatedAt: .now)
        let task = Chat(projectId: 1, title: "Task", body: "", source: .chat, status: .running, grillLevel: level, kind: .task, createdAt: .now, updatedAt: .now)
        #expect(PlanGuide.section(for: main).contains(PlanGuide.grill(level)))
        #expect(PlanGuide.section(for: main).contains(PlanGuide.draftOnlyWhenAsked))
        #expect(PlanGuide.taskSection(for: task)?.contains(PlanGuide.grill(level)) == true)
        #expect(PlanGuide.grill(level).contains("takes precedence") == (level == .high))
        #expect(PlanGuide.grill(level).contains("Still ask before a destructive or irreversible action") == (level != .high))
    }

    @Test(arguments: GrillLevel.allCases)
    func assembledPromptsSettleWhatTheyCanAndGroupWhatTheyAsk(level: GrillLevel) async throws {
        let harness = try await DaemonHarness.make(mode: "normal")
        let host = harness.host
        let opened = try await host.perform(ProjectCommands.Open(path: harness.repo.root.path))
        let openedId = try #require(opened.id)
        let project = try #require(try host.database.project(id: openedId))
        let main = try host.database.ensureMainChat(projectId: openedId)
        let task = try host.database.insert(Chat(
            projectId: openedId, title: "Refunds", body: "", source: .chat, status: .running, grillLevel: level, kind: .task,
            parentChatId: main.id, createdAt: .now, updatedAt: .now
        ))
        let mainId = try #require(main.id)
        try await host.database.writer.write { db in
            try db.execute(sql: "UPDATE task SET grillLevel = ? WHERE id = ?", arguments: [level.rawValue, mainId])
        }
        for chatId in [mainId, try #require(task.id)] {
            let owner = try host.runtime.createChatOwner(in: project, taskId: chatId)
            let prompt = try host.runtime.turnSetup(for: owner.agent).systemPrompt
            if let folder = ProcessInfo.processInfo.environment["PROMPT_DUMP"] {
                try prompt.write(toFile: "\(folder)/\(chatId == mainId ? "commander" : "pilot")-\(level.rawValue).txt", atomically: true, encoding: .utf8)
            }
            #expect(prompt.contains(AutonomyGuide.objective))
            #expect(prompt.contains(AutonomyGuide.askOnlyWhen))
            #expect(prompt.contains(AutonomyGuide.escalation))
            #expect(prompt.contains(AutonomyGuide.neverAskAboutMerges))
            #expect(prompt.contains(PlanGuide.grill(level)))
            #expect(!prompt.contains("nothing important is left to guess"))
            #expect(!prompt.contains("one decision at a time"))
        }
        await harness.cleanUp()
    }

    @Test func theGeneralFollowsTheSameRules() {
        #expect(General.prompt.contains(AutonomyGuide.objective))
        #expect(General.prompt.contains(AutonomyGuide.askOnlyWhen))
        #expect(!General.prompt.contains("nothing important is left to guess"))
    }

    @Test func aFailedTaskIsRetriedBeforeTheUserHearsWhereverItRuns() {
        let daemon = UUID()
        let id = daemon.uuidString.lowercased()
        let local = TaskReport.chatOwnerPrompt(
            Chat(id: 7, projectId: 1, title: "Refunds", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now), state: .failed
        )
        let remote = RemoteTaskReports.commanderPrompt(
            RemoteTaskRef(destination: "box", daemonId: id, remoteTaskId: 7, remoteProjectId: 2, projectName: "Shop", title: "Refunds", originChatId: 1), state: .failed
        )
        let guest = GuestCommander.commanderPrompt(
            .init(daemon: daemon, homeProjectID: 1, memberProjectID: 2, taskID: 7, title: "Refunds", originChatID: 1, machineName: "box", projectName: "Shop", createdAt: .now),
            machine: "box", state: .failed
        )
        for prompt in [local, remote, guest] {
            #expect(prompt.contains("Get it going again before you tell the user"))
            #expect(prompt.contains(HandoffTool.readChat.qualifiedName) && prompt.contains(HandoffTool.messageTask.qualifiedName))
            #expect(prompt.contains("say what you tried and exactly what you need"))
        }
        for prompt in [remote, guest] {
            #expect(prompt.contains("`\(HandoffTool.readChat.qualifiedName)` (pass daemon \(id))"))
            #expect(prompt.contains("`\(HandoffTool.messageTask.qualifiedName)` (pass daemon \(id))"))
        }
    }

    @Test func aBlockedCheckoutGoesToTheUserAndOtherQuestionsToTheCommanderFirst() {
        let report = MergeReport(summary: "Both rename the tier", needsUser: true, question: "Gold or Premium?")
        let blocked = MergeQueue.questionPrompt(report, taskId: 7, title: "Tiers", checkoutIsBlocked: true)
        let open = MergeQueue.questionPrompt(report, taskId: 7, title: "Tiers", checkoutIsBlocked: false)
        #expect(blocked.contains("agents must not change it, so this needs the user"))
        #expect(open.contains("Settle it yourself first") && open.contains("Only if you can’t"))
    }
}

@MainActor
@Suite(.serialized) struct MergeRetryLimitTests {
    @Test func retriesAreBoundedPerTaskAndResetWhenItLandsOrLeavesTheQueue() async throws {
        let fixture = try MergeQueueTests.Fixture(harness: try await AgentHarness.make(mode: "normal"))
        defer { fixture.harness.cleanUp() }
        let agents = fixture.queue.mergeAgents
        func spend() { while agents.grantRetry(taskId: 7) != nil {} }

        #expect((1...3).map { _ in agents.grantRetry(taskId: 7) } == [1, 2, nil])
        #expect(agents.grantRetry(taskId: 8) == 1)
        agents.landed(taskId: 7, projectId: fixture.projectId)
        #expect(agents.grantRetry(taskId: 7) == 1)
        spend()
        agents.cancel(taskId: 7, projectId: fixture.projectId, runId: 1, stopSession: false)
        #expect(agents.grantRetry(taskId: 7) == 1)
    }

    @Test func aResolveAndFailCycleSpendsTheRetriesUntilTheTaskLands() async throws {
        let fixture = try MergeQueueTests.Fixture(harness: try await AgentHarness.make(mode: "normal"))
        defer { fixture.harness.cleanUp() }
        _ = try await fixture.approvedRun("First", files: ["README.md": "first\n"])
        let second = try await fixture.approvedRun("Second", files: ["README.md": "second\n"])
        await fixture.drain()
        #expect(try fixture.state(of: second) == .conflict)
        let item = try #require(try fixture.queue.item(taskId: second.taskId))
        func setState(_ state: MergeQueueState) async throws {
            try await fixture.harness.database.writer.write { db in
                try db.execute(sql: "UPDATE mergeQueue SET state = ? WHERE id = ?", arguments: [state.rawValue, item.id])
            }
        }

        for _ in 1...4 {
            try await setState(.conflict)
            #expect(fixture.queue.report(MergeReport(summary: "Tests fail"), taskId: second.taskId, projectId: fixture.projectId) == .blocked)
            try await setState(.queued)
            #expect(fixture.queue.report(MergeReport(summary: "Done"), taskId: second.taskId, projectId: fixture.projectId) == .resolved)
        }

        #expect(fixture.wakes.map { $0.prompt.contains("retries are used up") } == [false, false, true, true])
        #expect(fixture.wakes[0].prompt.contains("This is retry 1 of 2"))
        #expect(fixture.wakes[1].prompt.contains("This is retry 2 of 2"))
        fixture.queue.mergeAgents.landed(taskId: second.taskId, projectId: fixture.projectId)
        #expect(fixture.queue.mergeAgents.grantRetry(taskId: second.taskId) == 1)
    }
}

@MainActor
@Suite struct RecoveryNoteTests {
    func message(_ id: Int64, _ kind: ChatMessageKind, title: String? = nil) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 1, kind: kind, text: "x", title: title, createdAt: .now)
    }

    @Test func aReplyIsQuietOnlyWhenEveryFailureOfItsTurnIsBeingRetried() {
        let failed = message(1, .note, title: "task-report:7:failed")
        let recovering = message(2, .note, title: "recovering:task-report:7:failed")
        let otherFailure = message(3, .note, title: "task-report:8:failed")
        let reply = message(4, .agent)

        #expect(ChatNotificationFeed.finalReply(in: [failed, recovering, reply], runs: []) == nil)
        #expect(ChatNotificationFeed.finalReply(in: [failed, reply], runs: [])?.id == 4)
        #expect(ChatNotificationFeed.finalReply(in: [failed, recovering, otherFailure, reply], runs: [])?.id == 4)
    }

    @Test func aReplyToTheUserAlwaysNotifies() {
        let messages = [message(1, .note, title: "task-report:7:failed"), message(2, .user), message(3, .agent)]
        #expect(ChatNotificationFeed.finalReply(in: messages, runs: [])?.id == 3)
        #expect(RecoveryNote.openFailures(in: Array(messages.prefix(2))).isEmpty)
    }
}

@MainActor
@Suite(.serialized) struct AutonomyEndToEndTests {
    @MainActor final class Desk {
        let harness: DaemonHarness
        let project: Project
        let main: Chat
        let feed: ChatNotificationFeed
        private(set) var replies: [ChatNotification] = []

        var database: AppDatabase { harness.host.database }
        var runtime: AgentRuntime { harness.host.runtime }
        var projectId: Int64 { project.id! }

        init(mode: String) async throws {
            harness = try await DaemonHarness.make(mode: mode)
            let opened = try await harness.host.perform(ProjectCommands.Open(path: harness.repo.root.path))
            let openedId = try #require(opened.id)
            project = try #require(try harness.host.database.project(id: openedId))
            main = try harness.host.database.ensureMainChat(projectId: project.id!)
            feed = ChatNotificationFeed(database: harness.host.database)
            feed.onNew = { [weak self] new in self?.replies += new.filter { $0.event == .chatReply } }
            feed.start()
            harness.host.runtime.observeTurnEnds { [weak feed] session in
                guard session.agent.ownsChat, let taskId = session.agent.taskId else { return }
                feed?.chatTurnEnded(taskId: taskId)
            }
        }

        func cleanUp() async {
            feed.stop()
            await harness.cleanUp()
        }

        func addTask(_ title: String, parent: Int64?) throws -> Chat {
            try database.insert(Chat(
                projectId: projectId, title: title, body: "", source: .chat, status: .running, kind: .task,
                parentChatId: parent, createdAt: .now, updatedAt: .now
            ))
        }

        func messages(_ chat: Chat) -> [ChatMessage] { (try? database.chatMessages(taskId: chat.id!)) ?? [] }

        func cards(_ chat: Chat) -> [ChatRequest] { (try? database.chatRequests(taskId: chat.id!)) ?? [] }

        func turns() -> String {
            (try? String(contentsOf: harness.bin.appending(path: "turns.log"), encoding: .utf8)) ?? ""
        }

        func approvedRun(_ title: String, readme: String) async throws -> Run {
            let git = harness.repo.git
            let task = try addTask(title, parent: nil)
            let run = try database.insert(Run(
                projectId: projectId, taskId: task.id!, currentStep: DeliveryPipeline.mergeID, status: .queuedToMerge, startedAt: .now, title: title
            ), state: RunEngineState())
            _ = try database.insert(RunStep(runId: run.id!, stepId: DeliveryPipeline.mergeID, status: .running, startedAt: .now))
            let worktree = try await WorktreeManager(project: project, git: git).create(agent: "delivery-run-\(run.id!)", slug: Slug.make(title), from: "main")
            try readme.write(to: worktree.path.appending(path: "README.md"), atomically: true, encoding: .utf8)
            try await git.run(["commit", "-am", title], in: worktree.path)
            try harness.host.mergeQueue.enqueue(run: run, deliveryBranch: worktree.branch!, baseBranch: "main")
            return run
        }
    }

    @Test func aResolvedConflictMergesWithoutWakingTheCommanderOrNotifyingTheUser() async throws {
        let desk = try await Desk(mode: "workflow")
        _ = try await desk.approvedRun("Rewrite readme", readme: "first\n")
        let second = try await desk.approvedRun("Also rewrite readme", readme: "second\n")

        desk.harness.host.mergeQueue.kick(projectId: desk.projectId)
        try await waitUntil(timeout: .seconds(60)) { (try? desk.database.run(id: second.id!))??.status == .succeeded }
        try await waitUntil(timeout: .seconds(30)) {
            desk.messages(desk.main).contains { $0.title == "merge-report:\(second.taskId):resolved" }
        }
        try await Task.sleep(for: .milliseconds(500))

        #expect(!desk.turns().contains("Saturn merge report"))
        #expect(desk.messages(desk.main).allSatisfy { $0.kind != .agent })
        #expect(desk.cards(desk.main).isEmpty)
        #expect(try desk.database.chatRequests(taskId: second.taskId).isEmpty)
        #expect(desk.replies.isEmpty)
        await desk.cleanUp()
    }

    @Test func aStalledBuilderReachesItsPilotTwiceBeforeTheUserSeesACard() async throws {
        let desk = try await Desk(mode: "slow")
        let task = try desk.addTask("Add refunds", parent: desk.main.id)
        let run = try desk.database.insert(Run(
            projectId: desk.projectId, taskId: task.id!, currentStep: DeliveryPipeline.buildID, status: .running, startedAt: .now, title: task.title
        ), state: RunEngineState())
        let pilot = try desk.runtime.createChatOwner(in: desk.project, taskId: task.id!)
        let builder = try #require(desk.runtime.session(for: try desk.database.insert(Agent(
            projectId: desk.projectId, runId: run.id, role: "builder", name: "Dev 1", status: .idle, readOnly: true, createdAt: .now, updatedAt: .now
        ))))
        builder.send("Build it")
        try await waitUntil { builder.isRunning && String(describing: builder.transcript).contains("pytest -q") }
        try "normal".write(to: desk.harness.bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let silentSince = try #require(builder.lastOutputAt)
        func nudges() -> Int { desk.turns().components(separatedBy: "Saturn (not the user): ").count - 1 }

        for nudge in 1...2 {
            desk.harness.host.reportStalledWorkers(now: silentSince.addingTimeInterval(Double(nudge) * 601))
            try await waitUntil { nudges() == nudge && !pilot.isRunning && !pilot.isQueued }
            #expect(desk.cards(task).isEmpty)
            #expect(desk.replies.isEmpty)
        }
        desk.harness.host.reportStalledWorkers(now: silentSince.addingTimeInterval(3 * 601))
        #expect(desk.cards(task).map(\.kind) == [.failure])
        #expect(desk.cards(task).first?.body.contains("No output for 30 min") == true)
        #expect(nudges() == 2)
        await desk.cleanUp()
    }

    @Test func aStalledPilotGoesStraightToTheUser() async throws {
        let desk = try await Desk(mode: "slow")
        let task = try desk.addTask("Add refunds", parent: desk.main.id)
        let pilot = try desk.runtime.createChatOwner(in: desk.project, taskId: task.id!)
        pilot.send("Plan it")
        try await waitUntil { pilot.isRunning && String(describing: pilot.transcript).contains("pytest -q") }
        let silentSince = try #require(pilot.lastOutputAt)

        desk.harness.host.reportStalledWorkers(now: silentSince.addingTimeInterval(605))

        #expect(desk.cards(task).map(\.kind) == [.failure])
        await desk.cleanUp()
    }

    @MainActor final class FailingTask {
        let desk: Desk
        let task: Chat
        private let reports: TaskReport
        private var run: Run

        init(desk: Desk) throws {
            self.desk = desk
            try "".write(to: desk.harness.bin.appending(path: "commander-recovers"), atomically: true, encoding: .utf8)
            task = try desk.addTask("Add refunds", parent: desk.main.id)
            reports = desk.harness.host.chatSession.taskReport
            reports.debounce = .milliseconds(30)
            run = Run(projectId: desk.projectId, taskId: task.id!, workflow: "small-task", status: .running, startedAt: .now)
            run = try desk.database.insert(run, state: RunEngineState())
            reports.check()
        }

        var told: Int { desk.messages(desk.main).count { $0.kind == .agent && $0.text.contains("Told the Pilot to try again.") } }
        var pilotReplies: Int { desk.messages(task).count { $0.kind == .agent } }

        func setStatus(_ status: RunStatus) async throws {
            let id = run.id!
            try await desk.database.writer.write { db in
                try db.execute(sql: "UPDATE run SET status = ?, endedAt = ? WHERE id = ?", arguments: [status.rawValue, status == .failed ? Date.now : nil, id])
            }
            reports.check()
        }

        func holdPilotReply() throws {
            try "".write(to: desk.harness.bin.appending(path: "pilot-waits"), atomically: true, encoding: .utf8)
        }

        func releasePilotReply() throws {
            try FileManager.default.removeItem(at: desk.harness.bin.appending(path: "pilot-waits"))
        }
    }

    @Test func aFailedTaskNotifiesTheUserOnlyOnceTheCommandersFixesAreSpent() async throws {
        let desk = try await Desk(mode: "workflow")
        let failing = try FailingTask(desk: desk)

        for failure in 1...3 {
            try failing.holdPilotReply()
            try await failing.setStatus(.failed)
            try await waitUntil(timeout: .seconds(20)) { failing.told == failure }
            if failure < 3 { try await failing.setStatus(.running) }
            try failing.releasePilotReply()
            try await waitUntil(timeout: .seconds(20)) { failing.pilotReplies >= failure }
            try await Task.sleep(for: .milliseconds(400))
            if failure <= RecoveryNote.quietLimit { #expect(desk.replies.isEmpty) }
            #expect(desk.cards(failing.task).isEmpty && desk.cards(desk.main).isEmpty)
        }
        #expect(desk.replies.contains { $0.taskId == desk.main.id })
        await desk.cleanUp()
    }

    @Test func aPilotThatRepliesWithItsRunStillFailedReachesTheUser() async throws {
        let desk = try await Desk(mode: "workflow")
        let failing = try FailingTask(desk: desk)

        try await failing.setStatus(.failed)
        try await waitUntil(timeout: .seconds(20)) { failing.told == 1 && failing.pilotReplies == 1 }
        try await waitUntil(timeout: .seconds(20)) { desk.replies.contains { $0.taskId == failing.task.id } }

        #expect(desk.replies.first { $0.taskId == failing.task.id }?.body == "Trying another way.")
        #expect(desk.replies.allSatisfy { $0.taskId != desk.main.id })
        await desk.cleanUp()
    }
}
