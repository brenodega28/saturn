import Foundation
import GRDB
import Testing
@testable import SaturnCore

struct PlanEditingTests {
    static let plan = Plan(summary: "Export orders", tasks: [
        PlanTask(id: "a", title: "Endpoint", skills: ["django"]),
        PlanTask(id: "b", title: "Streaming", skills: ["django"]),
        PlanTask(id: "c", title: "Button", skills: ["react"]),
    ])

    @Test func movesTasksUpAndDownWithinBounds() {
        var plan = Self.plan
        plan.moveTask(id: "b", by: -1)
        #expect(plan.tasks.map(\.id) == ["b", "a", "c"])
        plan.moveTask(id: "b", by: -1)
        #expect(plan.tasks.map(\.id) == ["b", "a", "c"])
        plan.moveTask(id: "a", by: 1)
        #expect(plan.tasks.map(\.id) == ["b", "c", "a"])
        plan.moveTask(id: "a", by: 1)
        plan.moveTask(id: "missing", by: 1)
        #expect(plan.tasks.map(\.id) == ["b", "c", "a"])
    }

    @Test func changesSkills() {
        var plan = Self.plan
        plan.setSkills(["react", "design-tokens"], forTask: "c")
        #expect(plan.tasks.map(\.skills) == [["django"], ["django"], ["react", "design-tokens"]])
        #expect(plan.tasks.allSatisfy { $0.agent == .builder })
    }

    @Test func removesTasksAndDescribesSize() {
        var plan = Self.plan
        #expect(plan.sizeDescription == "3 tasks")
        plan.removeTask(id: "b")
        plan.removeTask(id: "c")
        #expect(plan.tasks.map(\.id) == ["a"])
        #expect(plan.sizeDescription == "1 task")
    }

    @Test func decodesAnOldPlanThatStillHasACount() throws {
        let json = #"{"summary":"Export orders","tasks":[{"id":"b","title":"Streaming","role":"django","count":3,"files":["api/"]}]}"#
        let plan = try JSONDecoder().decode(Plan.self, from: Data(json.utf8))
        #expect(plan.tasks == [PlanTask(id: "b", title: "Streaming", agent: .builder, files: ["api/"])])
        let reencoded = try #require(String(data: try JSONEncoder().encode(plan), encoding: .utf8))
        #expect(!reencoded.contains("count"))
    }
}

struct NewChatTests {
    @Test func titleUsesTheFirstNonEmptyLine() {
        #expect(NewChat.title(for: "\n  Add refunds  \nMore detail") == "Add refunds")
    }

    @Test func longTitlesBreakAtAWord() {
        let text = String(repeating: "refund ", count: 20)
        let title = NewChat.title(for: text)
        #expect(title.hasSuffix("…"))
        #expect(title.count <= NewChat.maxTitleLength)
        #expect(!title.dropLast().hasSuffix(" "))
    }

    @Test func taskIsAChatTaskWithTheWholeRequest() throws {
        #expect(NewChat.task(text: "   \n", projectID: 1, workflowID: "feature-delivery") == nil)
        let task = try #require(NewChat.task(text: " Export orders\nas CSV ", projectID: 7, workflowID: "feature-delivery"))
        #expect(task.projectId == 7)
        #expect(task.title == "Export orders")
        #expect(task.body == "Export orders\nas CSV")
        #expect(task.source == .chat)
        #expect(task.status == .incoming)
        #expect(task.workflow == "feature-delivery")
    }

    @Test func onlyWorkflowsWithAPilotStepHaveAPilot() throws {
        let repository = FileManager.default.temporaryDirectory.appending(path: "saturn-lead-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repository) }
        try ProjectConfigLoader.installDefaults(repository: repository)
        try LegacyWorkflows.install(repository: repository)
        let config = ProjectConfigLoader.load(repository: repository)
        let workflow = try #require(config.workflow("feature-delivery"))

        #expect(config.issues.isEmpty, "\(config.issues)")
        #expect(workflow.hasPilot)
        #expect(workflow.steps.map(\.agent) == [.pilot, .builder, .pilot, .checker, nil])
        #expect(try #require(config.workflow("small-task")).hasPilot == false)
    }

    @Test func pilotOrderingPutsActiveRunsFirstThenNewest() {
        let base = Date(timeIntervalSince1970: 1_000)
        func run(_ id: Int64, _ status: RunStatus, minutes: Double) -> Run {
            Run(id: id, projectId: 1, taskId: id, workflow: "w", status: status, startedAt: base.addingTimeInterval(minutes * 60))
        }
        let runs = [run(1, .succeeded, minutes: 30), run(2, .running, minutes: 0), run(3, .waitingOnYou, minutes: 10), run(4, .failed, minutes: 5)]
        #expect(Run.chatOrdering(runs).map(\.id) == [3, 2, 1, 4])
    }

    @Test func partitionKeepsOpenOrderAndListsClosedNewestFirst() {
        let base = Date(timeIntervalSince1970: 1_000)
        func request(_ id: Int64, closedMinutes: Double? = nil) -> Chat {
            Chat(
                id: id, projectId: 1, title: "R\(id)", body: "", source: .chat, status: .done,
                closedAt: closedMinutes.map { base.addingTimeInterval($0 * 60) }, closeReason: closedMinutes.map { _ in .done },
                createdAt: base, updatedAt: base
            )
        }
        let requests = [request(1), request(2, closedMinutes: 5), request(3), request(4, closedMinutes: 20), request(5, closedMinutes: 10)]

        let partition = NewChat.partition(requests)

        #expect(partition.open.map(\.id) == [1, 3])
        #expect(partition.closed.map(\.id) == [4, 5, 2])
        #expect(partition.closed.allSatisfy(\.isClosed) && !partition.open.contains(where: \.isClosed))
    }

    @Test func requestClosingMigrationKeepsExistingTasksOpen() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v9-direct-messages")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (name, path, isOpen, createdAt, lastOpenedAt) VALUES ('p', '/tmp/p', 1, ?, ?)", arguments: [Date(), Date()])
            try db.execute(sql: "INSERT INTO task (projectId, title, source, status, createdAt, updatedAt) VALUES (1, 'Old', 'chat', 'done', ?, ?)", arguments: [Date(), Date()])
        }

        let database = try AppDatabase(queue)

        let task = try #require(try database.task(id: 1))
        #expect(task.title == "Old" && task.status == .done)
        #expect(!task.isClosed && task.closeReason == nil)
        let closed = try #require(try database.setClosed(taskId: 1, reason: .dropped, at: Date(timeIntervalSince1970: 2_000)))
        #expect(closed.closeReason == .dropped && closed.closedAt == Date(timeIntervalSince1970: 2_000))
    }
}

@MainActor
@Suite(.serialized) struct RunTimelineTests {
    typealias H = WorkflowHarness

    @Test func planHoldExposesThePendingPlanAndStages() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan, costUSD: 0.5)))
        let workflow = try h.workflow("feature-delivery")
        let id = try await h.start(workflow)

        let timeline = try h.database.timeline(for: try h.run(id), workflow: try h.engine.workflow(for: try h.run(id)))
        #expect(timeline.pendingPlan == H.plan)
        #expect(timeline.holdItem?.kind == .planApproval)
        #expect(timeline.holdItem?.body.contains("Refund API") == true)
        #expect(timeline.approvedPlan == nil)
        #expect(timeline.currentStepTitle == "Plan & split the task")
        #expect(timeline.stages.map(\.id) == ["plan", "build", "review", "qa", "approve", "end"])
        #expect(timeline.stages.map(\.state) == [.waiting, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming])
        #expect(timeline.entries.map(\.status) == [.waitingOnYou])
        #expect(timeline.entries.first?.costUSD == 0.5)
    }

    @Test func historyShowsLoopsOutcomesAndSummaries() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("plan", .result(.plan(H.plan)))
        h.driver.script("build", H.done("Built v1"), H.done("Fixed rounding"))
        h.driver.script("review",
            H.verdict(StepOutcome.changesRequested, "Rounding is wrong", issues: [ReviewIssue(description: "Use cents", file: "refunds.py")]),
            H.verdict(StepOutcome.approved, "Looks good"))
        h.driver.script("qa", H.verdict(StepOutcome.passed, "All green"))
        let id = try await h.start(try h.workflow("feature-delivery"))
        var edited = H.plan
        edited.removeTask(id: "ui")
        try h.engine.approvePlan(try h.run(id), plan: edited)
        await h.settle(id)

        let run = try h.run(id)
        let timeline = try h.database.timeline(for: run, workflow: try h.engine.workflow(for: run))
        #expect(timeline.entries.map(\.stepId) == ["plan", "build", "review", "build", "review", "qa", "approve"])
        #expect(timeline.entries.map(\.iteration) == [1, 1, 1, 2, 2, 1, 1])
        #expect(timeline.entries[2].outcomeTitle == "Changes requested")
        #expect(timeline.entries[2].summary == "Rounding is wrong")
        #expect(timeline.entries[2].issues.first?.file == "refunds.py")
        #expect(timeline.entries[3].summary == "Fixed rounding")
        #expect(timeline.approvedPlan == edited)
        #expect(timeline.pendingPlan == nil)
        #expect(timeline.currentStepTitle == "You approve the pins")
        #expect(timeline.stages.map(\.state) == [.done, .done, .done, .done, .waiting, .upcoming])

        try h.engine.resolveApproval(run, approved: true)
        await h.settle(id)
        let finished = try h.run(id)
        let done = try h.database.timeline(for: finished, workflow: try h.engine.workflow(for: finished))
        #expect(done.stages.allSatisfy { $0.state == .done })
        #expect(done.entries.last?.title == "Finish")
    }

    @Test func failureHoldMarksTheStageFailedAndListsOpenQuestions() async throws {
        let h = try H.make()
        defer { h.cleanUp() }
        h.driver.script("build", .failure("Tests crashed"))
        let id = try await h.start(try h.workflow("small-task"))
        let projectID = try #require(h.project.id)
        let agent = try h.database.insert(Agent(projectId: projectID, runId: id, role: "claude-code", name: "Dev 1", status: .working, createdAt: .now, updatedAt: .now))
        try h.database.createChatRequest(ChatRequest(projectId: projectID, runId: id, agentId: agent.id, kind: .question, title: "Squash migrations?", createdAt: .now))
        let answered = try h.database.createChatRequest(ChatRequest(projectId: projectID, runId: id, kind: .question, title: "Old question", createdAt: .now))
        try h.database.resolveChatRequest(id: try #require(answered.id), response: "Yes")

        let run = try h.run(id)
        let timeline = try h.database.timeline(for: run, workflow: try h.engine.workflow(for: run))
        #expect(try h.hold(id)?.reason == .stepFailed)
        #expect(timeline.stages.first?.state == .failed)
        #expect(timeline.holdItem?.kind == .failure)
        #expect(timeline.entries.first?.summary == "Tests crashed")
        #expect(timeline.questions.map(\.title) == ["Squash migrations?"])
        #expect(timeline.questions.first?.agentId == agent.id)
    }
}

@MainActor
@Suite(.serialized) struct ChatOwnerPromptTests {
    static let oldSelfService = "Do everything you can yourself: run the commands, read the files, fix the environment. Hand a step to the user only as a last resort, when your tools or permissions can't do it. Whenever you need the user to do something, give the exact commands to run, each in its own code block, with the directory to run it from."
    static let oldReadOnlyRule = "Because you are read-only, commands that change files (mv, cp, mkdir, touch, sed -i, tee, > redirects, formatters that write, and git commands that change the repo) need the user’s OK too, except file changes inside temp folders (/tmp, /private/tmp, the scratchpad), which don’t need asking."
    static let ownerHandOff = "Never give the user a command you could run yourself: run it, and let Saturn ask the user for the OK. Hand a step to the user only after a command is denied or your tools can't do it; then say what was denied and give the exact command, in its own code block, with the directory to run it from."
    static let sourceRule = "Writes to tracked or new source files in the repo (including through mv, cp, sed -i, tee and > redirects) and git commands that change the repo need the user’s OK, while builds, tests, generators and writes to git-ignored paths or temp folders don’t."

    let directory = URL(fileURLWithPath: "/tmp/repo")
    var owner: PermissionPolicy { PermissionsConfig().policy(for: .pilot, readOnly: true, repository: "/tmp/repo") }
    var reviewer: PermissionPolicy { PermissionsConfig().policy(for: .checker, readOnly: true, repository: "/tmp/repo") }

    @Test func thePilotIsToldToRunCommandsItselfAndHandOffOnlyAfterADenial() {
        let rules = ClaudeLaunch.shellRules(owner)
        let prompt = ClaudeLaunch.readOnlySystemPrompt(
            agentName: "Pilot", directory: directory, canOpenWorktree: true, shellRules: rules, selfService: ClaudeLaunch.selfService(for: owner)
        )
        #expect(prompt.contains(Self.ownerHandOff))
        #expect(prompt.contains("Do everything you can yourself: run the commands, read the files, fix the environment. " + Self.ownerHandOff))
        #expect(!prompt.contains("give the exact commands to run"))
        #expect(!prompt.contains(Self.oldSelfService))
        #expect(rules.contains(Self.sourceRule))
        #expect(!rules.contains("Because you are read-only"))
    }

    @Test func otherReadOnlyPromptsAreUnchanged() {
        let rules = ClaudeLaunch.shellRules(reviewer)
        #expect(rules.contains(Self.oldReadOnlyRule) && !rules.contains(Self.sourceRule))
        let expected = """
        You are Reviewer, a read-only agent run by Saturn. You work from /tmp/repo and can read every file \
        and worktree you are given, run tests and inspect history. You never edit, create or delete files outside temp folders and never commit. \
        Report what you find; the coding agents and the user make the changes.

        \(Self.oldSelfService)

        \(rules)
        """
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Reviewer", directory: directory, shellRules: rules) == expected)
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Reviewer", directory: directory, shellRules: rules, selfService: ClaudeLaunch.selfService(for: reviewer)) == expected)
        #expect(ClaudeLaunch.selfService(for: reviewer) == Self.oldSelfService)
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Reviewer", directory: directory).contains(Self.oldSelfService + "\n\n" + ClaudeLaunch.shellRules(PermissionPolicy(profile: PermissionsConfig().resolve(for: nil, readOnly: true), readOnly: true))))
        #expect(ClaudeLaunch.systemPrompt(agentName: "Builder", worktree: directory, branch: nil).contains(Self.oldSelfService))
        for mode in PermissionMode.allCases {
            #expect(ClaudeLaunch.shellRules(reviewer, mode: mode) == ClaudeLaunch.shellRules(PermissionPolicy(profile: reviewer.profile, readOnly: true), mode: mode))
        }
    }

    @Test func aLaunchedPilotGetsThePilotRulesAndACheckerKeepsItsOwn() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try await harness.startHookServer()
        try harness.supervise()
        let owner = try #require(try await harness.runtime.spawn(in: harness.project, kind: .pilot, count: 1, git: harness.repo.git).first)
        let checker = try #require(try await harness.runtime.spawn(in: harness.project, kind: .checker, count: 1, git: harness.repo.git).first)

        let chatOwnerPrompt = try harness.runtime.turnSetup(for: owner.agent).systemPrompt
        #expect(chatOwnerPrompt.contains(Self.ownerHandOff) && chatOwnerPrompt.contains(Self.sourceRule))
        #expect(!chatOwnerPrompt.contains(Self.oldSelfService) && !chatOwnerPrompt.contains(Self.oldReadOnlyRule))

        let checkerPrompt = try harness.runtime.turnSetup(for: checker.agent).systemPrompt
        #expect(checkerPrompt.contains(Self.oldSelfService) && checkerPrompt.contains(Self.oldReadOnlyRule))
        #expect(!checkerPrompt.contains(Self.ownerHandOff) && !checkerPrompt.contains(Self.sourceRule))
    }
}
