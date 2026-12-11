import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct PlanModelRuleTests {
    let neon = "agy:gemini-4-neon-medium"
    let carbon = "agy:gemini-4-carbon-medium"

    func plan(_ models: [String?], checkers: [PlanChecker] = []) -> Plan {
        Plan(summary: "S", tasks: models.enumerated().map { PlanTask(id: "t\($0.offset)", title: "Task \($0.offset)", model: $0.element, modelReason: "Small") }, checkers: checkers)
    }

    @Test func taskLeadsRunOnTheirProvidersMidModel() {
        func parent(_ model: String?) -> Chat {
            Chat(projectId: 1, title: "", body: "", source: .chat, status: .incoming, leadModel: model, createdAt: .now, updatedAt: .now)
        }
        #expect(LeadChat.taskLeadModel(parent: parent("sonnet")) == "opus")
        #expect(LeadChat.taskLeadModel(parent: parent("fable")) == "opus")
        #expect(LeadChat.taskLeadModel(parent: parent("claude-haiku-5-5")) == "opus")
        #expect(LeadChat.taskLeadModel(parent: parent(nil)) == "opus")
        #expect(LeadChat.taskLeadModel(parent: parent("agy:gemini-4-hydrogen-low")) == neon)
        #expect(LeadChat.taskLeadModel(parent: parent("agy:gemini-4-neon-xhigh")) == neon)
    }

    @Test func aPlanNeedsAModelFromTheCrewPairForEveryWorker() {
        #expect(PlanModels.problems(in: plan(["sonnet", "opus"], checkers: [PlanChecker(step: "qa", model: "sonnet")]), provider: .claude, checkerSteps: ["qa"]).isEmpty)

        let missing = PlanModels.problems(in: plan(["sonnet", nil]), provider: .claude, checkerSteps: ["qa"])
        #expect(missing == ["Each worker needs a model: opus or sonnet (this task runs on Claude). Missing for: Task 1, checker step qa."])

        let offPair = PlanModels.problems(in: plan([neon, "haiku"]), provider: .claude, checkerSteps: [])
        #expect(offPair == ["Use only opus or sonnet (this task runs on Claude). Not allowed: Task 0 (\(neon)), Task 1 (haiku)."])

        let onAntigravity = PlanModels.problems(in: plan(["opus"]), provider: .antigravity, checkerSteps: [])
        #expect(onAntigravity.first?.contains("\(neon) or \(carbon) (this task runs on Antigravity)") == true)

        let unknown = PlanModels.problems(in: plan(["opus"], checkers: [PlanChecker(step: "build", model: "opus")]), provider: .claude, checkerSteps: ["qa"])
        #expect(unknown.contains { $0.contains("checkers names steps that don’t run a checker in this workflow: build") })
    }

    @Test func overridesMustNameAWorkerAndUseTheCrewPair() {
        let proposed = plan(["sonnet"], checkers: [PlanChecker(step: "qa", model: "sonnet")])
        #expect(PlanModels.overrideProblems(["t0": "opus", "qa": "opus"], plan: proposed, provider: .claude).isEmpty)
        #expect(PlanModels.overrideProblems(["t0": "haiku"], plan: proposed, provider: .claude) == ["“haiku” isn’t allowed for t0: use opus or sonnet (this task runs on Claude)."])
        #expect(PlanModels.overrideProblems(["nobody": "opus"], plan: proposed, provider: .claude) == ["No worker “nobody” in this plan."])
        let applied = proposed.applying(models: ["t0": "opus", "qa": "opus"])
        #expect(applied.tasks[0].model == "opus" && applied.checkerModel(forStep: "qa") == "opus")
        #expect(applied.models == ["t0": "opus", "qa": "opus"])
    }

    @Test func checkerStepsAreAgentStepsThatResolveToACheckerOrItsProfile() {
        let workflow = WorkflowDefinition(id: "w", name: "W", description: "", steps: [
            WorkflowStep(id: "plan", type: .agent, agent: .lead, next: "build"),
            WorkflowStep(id: "build", type: .spawn, agent: .builder, next: "review"),
            WorkflowStep(id: "review", type: .agent, agent: .checker, next: "qa"),
            WorkflowStep(id: "qa", type: .agent, profile: "qa-tester", next: "approve"),
            WorkflowStep(id: "approve", type: .approval),
        ])
        let config = ProjectConfig(agents: [AgentProfile(id: "qa-tester", name: "QA Tester", kind: .checker)])
        #expect(PlanModels.checkerSteps(in: workflow, config: config) == ["review", "qa"])
    }

    @Test func theModelApprovalHoldAppliesEvenWhenTheSpecCoversThePlan() {
        let workers = [SpecWorker(role: "builder", name: "Dev")]
        #expect(SpecApproval.check(plan(["sonnet"]), workers: workers, approvesPlans: true) == .proceed)
        #expect(SpecApproval.check(plan(["sonnet"]), workers: workers, approvesPlans: true, approvesModels: true) == .hold(excess: nil))
        #expect(SpecApproval.check(plan(["sonnet", "opus"]), workers: workers, approvesPlans: false, approvesModels: true) == .hold(excess: "Exceeds the approved spec: 2 builders planned, 1 approved"))
        let task = Chat(projectId: 1, title: "", body: "", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now)
        let chat = Chat(projectId: 1, title: "", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now)
        #expect(PlanModels.needsApproval(plan(["sonnet"]), chat: task))
        #expect(!PlanModels.needsApproval(plan(["sonnet"]), chat: chat))
        #expect(!PlanModels.needsApproval(plan([nil]), chat: task))
        let receipt = AgentWorkflowDriver.planReceipt(count: 1, check: .hold(excess: nil), models: true)
        #expect(receipt.contains("waits for the user’s OK on each worker’s model"))
    }

    @Test func planJSONCarriesModelsReasonsAndCheckers() throws {
        let json = #"{"summary":"S","tasks":[{"id":"a","title":"A","model":"sonnet","model_reason":"Docs only"},{"title":"B","model":7}],"checkers":[{"step":"qa","model":"opus","model_reason":"Engine"}]}"#
        let plan = try JSONDecoder().decode(Plan.self, from: Data(json.utf8))
        #expect(plan.tasks[0].model == "sonnet" && plan.tasks[0].modelReason == "Docs only")
        #expect(plan.tasks[1].model == nil)
        #expect(plan.checkers == [PlanChecker(step: "qa", model: "opus", modelReason: "Engine")])
        let encoded = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        #expect(encoded.contains(#""model_reason":"Docs only""#) && encoded.contains(#""checkers":[{"#))
        #expect(try JSONDecoder().decode(Plan.self, from: Data(encoded.utf8)) == plan)
        let old = try JSONDecoder().decode(Plan.self, from: Data(#"{"summary":"S","tasks":[{"title":"A"}]}"#.utf8))
        #expect(old.checkers.isEmpty && old.tasks[0].model == nil && !old.proposesModels)

        guard case .object(let root) = HandoffTool.submitPlan.inputSchema, case .object(let properties)? = root["properties"],
              case .object(let tasks)? = properties["tasks"], case .object(let items)? = tasks["items"], case .object(let fields)? = items["properties"] else {
            Issue.record("no plan schema")
            return
        }
        #expect(fields["model"] != nil && fields["model_reason"] != nil && properties["checkers"] != nil)
        #expect(HandoffTool.submitPlan.description.contains(PlanModels.rule))
        #expect(AgentKind.taskLeadPrompt.contains(PlanModels.rule))
    }

    @Test func approvePlanDecodesOptionalModels() throws {
        let command = try JSONDecoder().decode(RunCommands.ApprovePlan.self, from: Data(#"{"runID":3,"plan":{"summary":"S","tasks":[]},"models":{"t0":"opus"}}"#.utf8))
        #expect(command.models == ["t0": "opus"])
        let old = try JSONDecoder().decode(RunCommands.ApprovePlan.self, from: Data(#"{"runID":3,"plan":{"summary":"S","tasks":[]}}"#.utf8))
        #expect(old.models == nil)
    }
}

@MainActor
@Suite(.serialized) struct TaskLeadCrewModelTests {
    typealias Setup = WorkflowDriverTests.Setup

    func heldPlan(_ setup: Setup, run: Run) throws -> Plan {
        let step = try #require(try setup.harness.database.runSteps(runId: run.id!).last { $0.stepId == "plan" })
        return try #require(RunTimeline.decodeOutput(step.output).plan)
    }

    func crew(_ setup: Setup, run: Run) throws -> [Agent] {
        try setup.harness.database.agents(inProject: setup.project.id!).filter { $0.runId == run.id && $0.kind != .lead }
    }

    func useCheckerReview(_ setup: Setup) async throws {
        var feature = try #require(setup.config.workflow("feature-delivery"))
        let index = try #require(feature.steps.firstIndex { $0.id == "review" })
        feature.steps[index].agent = .checker
        try ProjectConfigLoader.write(feature, repository: setup.harness.repo.root)
        try await setup.harness.repo.git.run(["commit", "-am", "Checker review"], in: setup.harness.repo.root)
    }

    @Test func aTaskFromASonnetChatRunsOpusProposesCrewModelsAndStartsTheApprovedOnes() async throws {
        let main = MainChatTaskTests()
        let (setup, chat, reviews, _) = try await main.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        try await useCheckerReview(setup)
        let database = setup.harness.database
        let (parent, lead) = try await main.mainChat(setup, chat)
        try await database.writer.write { db in try db.execute(sql: "UPDATE task SET leadModel = 'sonnet' WHERE id = ?", arguments: [parent.id!]) }
        _ = try await setup.driver.receive(.draftSpec(main.spec("Alpha and beta", draftId: "alpha")), from: lead.id!)

        let task = try await chat.approveMainChatSpec(chatId: parent.id!, draftId: "alpha", in: setup.project)
        #expect(task.leadModel == "opus" && task.leadEffort == .medium)
        let subLead = try #require(try database.leadAgent(taskId: task.id!))
        #expect(subLead.model == "opus")
        let run = try #require(try database.runs(taskId: task.id!).first)

        try await WorkflowDriverTests().waitForHold(setup, run: run, .planApproval)
        let proposed = try heldPlan(setup, run: run)
        #expect(proposed.tasks.map(\.model) == ["sonnet", "sonnet"])
        #expect(proposed.tasks.allSatisfy { $0.modelReason == "One small file" })
        #expect(proposed.checkers.map(\.step).contains("review"))
        #expect(try crew(setup, run: run).isEmpty)
        let hold = try #require(try database.chatRequests(runId: run.id!).first { $0.kind == .planApproval })
        #expect(hold.body.contains("• Add alpha (builder) · Sonnet: One small file") && hold.body.contains("• Checker step review · Sonnet: Small check"))
        #expect(main.sent(setup, to: subLead).contains { $0.contains("## Crew models") && $0.contains(PlanModels.rule) })

        let bare = Plan(summary: "S", tasks: [PlanTask(title: "A")])
        await #expect(throws: HandoffError.self) { _ = try await setup.driver.receive(.plan(bare), from: subLead.id!) }
        let wrongProvider = proposed.applying(models: ["alpha": "agy:gemini-4-neon-medium"])
        do {
            _ = try await setup.driver.receive(.plan(wrongProvider), from: subLead.id!)
            Issue.record("An Antigravity model was accepted on a Claude task")
        } catch {
            #expect(error.localizedDescription.contains("Use only opus or sonnet (this task runs on Claude)"))
        }
        do {
            _ = try await setup.driver.receive(.spawnAgent(AgentSpawnRequest(agent: .builder, task: "x", model: "haiku")), from: subLead.id!)
            Issue.record("spawn_agent accepted an off-pair model")
        } catch {
            #expect(error.localizedDescription.contains("Use opus or sonnet (this task runs on Claude)"))
        }

        let held = try #require(try database.run(id: run.id!))
        #expect(throws: RunEngineError.self) { try setup.engine.approvePlan(held, plan: proposed, models: ["alpha": "haiku"]) }
        #expect(try crew(setup, run: run).isEmpty)
        try setup.engine.approvePlan(held, plan: proposed, models: ["alpha": "opus", "review": "opus"])

        try await waitUntil(timeout: .seconds(60)) { (try? crew(setup, run: run))?.contains { $0.kind == .checker } == true }
        let agents = try crew(setup, run: run)
        #expect(agents.first { $0.planTaskId == "alpha" }?.model == "opus")
        #expect(agents.first { $0.planTaskId == "beta" }?.model == "sonnet")
        #expect(agents.first { $0.kind == .checker }?.model == "opus")
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }
}
