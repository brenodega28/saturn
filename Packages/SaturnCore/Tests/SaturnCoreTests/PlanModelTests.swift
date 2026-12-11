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
            Chat(projectId: 1, title: "", body: "", source: .chat, status: .incoming, chatModel: model, createdAt: .now, updatedAt: .now)
        }
        #expect(ChatSession.pilotModel(parent: parent("sonnet")) == "opus")
        #expect(ChatSession.pilotModel(parent: parent("fable")) == "opus")
        #expect(ChatSession.pilotModel(parent: parent("claude-haiku-5-5")) == "opus")
        #expect(ChatSession.pilotModel(parent: parent(nil)) == "opus")
        #expect(ChatSession.pilotModel(parent: parent("agy:gemini-4-hydrogen-low")) == neon)
        #expect(ChatSession.pilotModel(parent: parent("agy:gemini-4-neon-xhigh")) == neon)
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
        #expect(unknown.contains { $0.contains("checkers names steps that don’t run a checker in this run: build") })
    }

    @Test func checkerStepsAreTheSpecCheckersInOrder() {
        let crew = PipelineCrew(checkers: [PipelineChecker(name: "Reviewer", role: "checker"), PipelineChecker(name: "QA", role: "qa-tester")])
        #expect(PlanModels.checkerSteps(in: DeliveryPipeline(crew: crew)) == ["check:Reviewer", "check:QA"])
    }

    let approvedCrew = [
        SpecWorker(role: "builder", name: "Builder 1", model: "sonnet", modelReason: "Small UI change"),
        SpecWorker(role: "builder", name: "Builder 2", model: "sonnet", modelReason: "Docs"),
        SpecWorker(role: "code-reviewer", name: "Reviewer", model: "sonnet", modelReason: "Short diff"),
        SpecWorker(role: "qa-tester", name: "QA", model: "opus", modelReason: "End to end across the engine"),
    ]

    @Test func specCheckersMapToStepsByRoleThenByOrder() {
        let crew = SpecCrew(workers: approvedCrew, checkerSteps: ["qa", "review"])
        #expect(crew.checkers["review"]?.name == "Reviewer" && crew.checkers["qa"]?.name == "QA")
        let unnamed = SpecCrew(workers: [SpecWorker(role: "checker", name: "C1", model: "opus"), SpecWorker(role: "checker", name: "C2", model: "sonnet")], checkerSteps: ["review", "qa"])
        #expect(unnamed.checkers["review"]?.name == "C1" && unnamed.checkers["qa"]?.name == "C2")
        let reviewerWithoutAReviewStep = SpecCrew(workers: [SpecWorker(role: "code-reviewer", name: "R", model: "sonnet")], checkerSteps: ["qa"])
        #expect(reviewerWithoutAReviewStep.checkers["qa"]?.name == "R")
    }

    @Test func aPlanWithoutModelsGetsTheSpecsModels() {
        let crew = SpecCrew(workers: approvedCrew, checkerSteps: ["review", "qa"])
        let filled = crew.filling(plan([nil, nil]))
        #expect(filled.tasks.map(\.model) == ["sonnet", "sonnet"])
        #expect(filled.tasks.map(\.modelReason) == ["Small UI change", "Docs"])
        #expect(filled.checkerModel(forStep: "review") == "sonnet" && filled.checkerModel(forStep: "qa") == "opus")
        #expect(crew.offSpecProblems(in: filled).isEmpty)
    }

    @Test func aPlanModelTheSpecDidntApproveIsListedWithTheApprovedOnes() {
        let crew = SpecCrew(workers: approvedCrew, checkerSteps: ["review", "qa"])
        let problems = crew.offSpecProblems(in: plan(["opus"], checkers: [PlanChecker(step: "review", model: "opus")]))
        #expect(problems == ["Use only the models approved in the spec (builders: sonnet; QA: opus; Reviewer: sonnet). Not allowed: Task 0 (opus), checker step review (opus). Leave model out and Saturn fills in the approved one."])
        #expect(crew.offSpecProblems(in: plan(["sonnet"], checkers: [PlanChecker(step: "qa", model: "opus")])).isEmpty)
    }

    @Test func specWorkersTakeACrewModelFromTheChatsProvider() {
        #expect(PlanModels.specProblems(approvedCrew, provider: .claude).isEmpty)
        let offPair = approvedCrew + [SpecWorker(role: "builder", name: "Fast", model: "haiku"), SpecWorker(role: "pilot", name: "P", model: "fable")]
        let problems = PlanModels.specProblems(offPair, provider: .claude)
        #expect(problems.count == 1)
        #expect(problems[0].hasPrefix("Builders and checkers take a model from opus or sonnet (this chat runs on Claude). Not allowed: Fast (haiku)."))
        #expect(PlanModels.specProblems(approvedCrew, provider: .antigravity).first?.contains("Builder 1 (sonnet)") == true)
    }

    @Test func thePlanReceiptSaysTheBuildStartsNow() {
        #expect(AgentWorkflowDriver.planReceipt(count: 2) == "Plan received with 2 tasks. The build starts now. End your turn; don’t ask the user to approve the plan.")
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
        #expect(old.checkers.isEmpty && old.tasks[0].model == nil)

        guard case .object(let root) = HandoffTool.submitPlan.inputSchema, case .object(let properties)? = root["properties"],
              case .object(let tasks)? = properties["tasks"], case .object(let items)? = tasks["items"], case .object(let fields)? = items["properties"] else {
            Issue.record("no plan schema")
            return
        }
        #expect(fields["model"] != nil && fields["model_reason"] != nil && properties["checkers"] != nil)
        #expect(HandoffTool.submitPlan.description.contains(PlanModels.rule))
        #expect(AgentKind.pilotPrompt.contains("Use the models approved in the spec"))
        #expect(!AgentKind.pilotPrompt.contains("waits for the user's OK"))
        #expect(AgentKind.chatOwnerPrompt.contains(PlanModels.rule) && AgentKind.chatOwnerPrompt.contains("approved with the spec"))
        #expect(AgentKind.chatOwnerPrompt.contains("frozen contract"))
        #expect(HandoffTool.draftSpec.description.contains("even when they share a protocol"))
        #expect(AgentWorkflowDriver.planGuide.contains("don’t collapse them into one builder"))
        #expect(AgentWorkflowDriver.compactToolsGuide.contains("avoid calling `Read` on screenshot PNGs mid-build"))
    }

}

@MainActor
@Suite(.serialized) struct SpecCrewModelTests {
    typealias Setup = WorkflowDriverTests.Setup

    func crew(_ setup: Setup, run: Run) throws -> [Agent] {
        try setup.harness.database.agents(inProject: setup.project.id!).filter { $0.runId == run.id && $0.kind != .pilot }
    }

    func spec(_ builderModel: String = "sonnet") -> SpecDraftRequest {
        var request = MainChatTaskTests().spec("Alpha and beta", draftId: "alpha")
        request.workers = [
            SpecWorker(role: "builder", name: "Builder 1", model: builderModel, modelReason: "One small file"),
            SpecWorker(role: "builder", name: "Builder 2", model: builderModel, modelReason: "One small file"),
            SpecWorker(role: "code-reviewer", name: "Reviewer", model: "sonnet", modelReason: "Short diff"),
            SpecWorker(role: "qa-tester", name: "QA", model: "opus", modelReason: "End to end"),
        ]
        return request
    }

    @Test func approvingTheSpecApprovesTheCrewModelsAndThePlanBuildsWithoutAHold() async throws {
        let main = MainChatTaskTests()
        let (setup, chat, reviews, _) = try await main.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let database = setup.harness.database
        let (parent, commander) = try await main.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec()), from: commander.id!)

        let task = try await chat.approveMainChatSpec(chatId: parent.id!, draftId: "alpha", in: setup.project)
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        let run = try #require(try database.runs(taskId: task.id!).first)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .approval, timeout: .seconds(120))

        let steps = try database.runSteps(runId: run.id!)
        #expect(steps.map(\.stepId) == ["plan", "build", "checks", "gates", "check:Reviewer", "check:QA", "approve"])
        #expect(try database.chatRequests(runId: run.id!).map(\.kind) == [.approval])
        #expect(main.sent(setup, to: pilot).contains { $0.contains("## Crew models") && $0.contains(AgentWorkflowDriver.specModelsGuide) })
        let agents = try crew(setup, run: run)
        #expect(agents.filter { $0.planTaskId != nil }.map(\.model) == ["sonnet", "sonnet"])
        func checkerModel(_ stepId: String) -> String? {
            let ids = Set(steps.filter { $0.stepId == stepId }.compactMap(\.id))
            return agents.first { $0.kind == .checker && $0.runStepId.map(ids.contains) == true }?.model
        }
        #expect(checkerModel("check:Reviewer") == "sonnet")
        #expect(checkerModel("check:QA") == "opus")
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func aPlanWithAModelTheSpecDidntApproveIsRejected() async throws {
        let main = MainChatTaskTests()
        let (setup, chat, reviews, _) = try await main.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let database = setup.harness.database
        try "opus".write(to: setup.harness.bin.appending(path: "plan-model"), atomically: true, encoding: .utf8)
        let (parent, commander) = try await main.mainChat(setup, chat)
        _ = try await setup.driver.receive(.draftSpec(spec()), from: commander.id!)

        let task = try await chat.approveMainChatSpec(chatId: parent.id!, draftId: "alpha", in: setup.project)
        let pilot = try #require(try database.chatOwner(taskId: task.id!))
        let run = try #require(try database.runs(taskId: task.id!).first)

        let plan = Plan(summary: "S", tasks: [PlanTask(title: "Add alpha", model: "opus"), PlanTask(title: "Add beta")])
        do {
            _ = try await setup.driver.receive(.plan(plan), from: pilot.id!)
            Issue.record("A plan with an unapproved model was accepted")
        } catch {
            #expect(error.localizedDescription.contains("Use only the models approved in the spec (builders: sonnet; QA: opus; Reviewer: sonnet). Not allowed: Add alpha (opus)."))
        }
        #expect(try crew(setup, run: run).isEmpty)
        try await setup.engine.cancel(try #require(try database.run(id: run.id!)))
    }

    @Test func draftSpecRejectsAModelOutsideTheChatsCrewPair() async throws {
        let main = MainChatTaskTests()
        let (setup, chat, reviews, _) = try await main.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (_, commander) = try await main.mainChat(setup, chat)
        var request = spec()
        request.workers[0].model = "haiku"
        request.workers[3].model = "agy:gemini-4-neon-medium"
        do {
            _ = try await setup.driver.receive(.draftSpec(request), from: commander.id!)
            Issue.record("draft_spec accepted an off-pair model")
        } catch {
            #expect(error.localizedDescription.contains("take a model from opus or sonnet (this chat runs on Claude). Not allowed: Builder 1 (haiku), QA (agy:gemini-4-neon-medium)."))
        }
        let accepted = try await setup.driver.receive(.draftSpec(spec()), from: commander.id!)
        #expect(accepted.hasPrefix("Saved spec v1"))
    }

    @Test func aBuildersOnlySpecRunsWithoutCheckers() async throws {
        let main = MainChatTaskTests()
        let (setup, chat, reviews, _) = try await main.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let database = setup.harness.database
        let (parent, commander) = try await main.mainChat(setup, chat)
        var buildersOnly = spec()
        buildersOnly.workers = buildersOnly.workers.filter { $0.kind == .builder }
        _ = try await setup.driver.receive(.draftSpec(buildersOnly), from: commander.id!)

        let task = try await chat.approveMainChatSpec(chatId: parent.id!, draftId: "alpha", in: setup.project)
        let run = try #require(try database.runs(taskId: task.id!).first)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .approval, timeout: .seconds(120))

        let steps = try database.runSteps(runId: run.id!)
        #expect(steps.map(\.stepId) == ["plan", "build", "checks", "gates", "approve"])
        #expect(try database.engineState(runId: run.id!).crew?.checkers.isEmpty == true)
        #expect(try crew(setup, run: run).filter { $0.kind == .checker }.isEmpty)
    }
}
