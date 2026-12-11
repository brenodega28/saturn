import Foundation
import Testing
import Yams
@testable import SaturnCore

@Suite struct SpecPlanSectionTests {
    let document = SpecDocument(
        title: "One-stop approval", status: .draft,
        workers: [
            SpecWorker(role: "builder", name: "Swift Dev 1", reason: "Builds it", skills: ["swift"], model: "opus", modelReason: "Engine work"),
            SpecWorker(role: "checker", name: "QA 1", reason: "Tests it end to end", skills: ["qa-engineer"]),
        ],
        workflow: "delivery",
        acceptanceCriteria: [SpecCriterion(text: "It works")]
    )

    let workflow = WorkflowDefinition(id: "delivery", name: "Delivery", description: "Plan, build, review, approve.", steps: [
        WorkflowStep(id: "plan", type: .agent, title: "Plan the work", agent: .pilot, next: "build"),
        WorkflowStep(id: "build", type: .spawn, title: "Build the plan", agent: .builder, next: "gates"),
        WorkflowStep(id: "gates", type: .gates, title: "Gates", routes: ["passed": WorkflowRoute(to: "review"), "changes_requested": WorkflowRoute(to: "build")]),
        WorkflowStep(id: "review", type: .agent, title: "AI review", agent: .pilot, routes: ["approved": WorkflowRoute(to: "qa"), "changes_requested": WorkflowRoute(to: "build")]),
        WorkflowStep(id: "qa", type: .agent, title: "QA", agent: .checker, routes: ["passed": WorkflowRoute(to: "approve"), "failed": WorkflowRoute(to: "build")]),
        WorkflowStep(id: "approve", type: .approval, title: "You approve", routes: ["approved": WorkflowRoute(to: "end")]),
    ])

    @Test func showsTheWorkflowWorkersTotalAndRemainingApprovals() {
        let html = SpecPageRenderer().render(document, workflow: workflow)
        #expect(SpecPageRenderer.sectionID(SpecPageRenderer.planHeading) == "section-plan-approvals")
        #expect(html.contains("<section id=\"section-plan-approvals\""))
        #expect(html.contains("<strong>Delivery v1</strong> <code>delivery</code>"))
        for step in ["Plan the work", "Build the plan", "AI review", "QA", "You approve"] { #expect(html.contains("<li>\(step) <span")) }
        #expect(html.contains("<td>builder</td><td><strong>Swift Dev 1</strong></td><td>Builds it</td><td><code>swift</code></td><td>opus</td><td>Engine work</td>"))
        #expect(html.contains("<td>checker</td><td><strong>QA 1</strong></td><td>Tests it end to end</td><td><code>qa-engineer</code></td><td></td><td></td>"))
        #expect(html.contains("<strong>3 agents total</strong> (the Pilot and 2 workers)"))
        #expect(!html.contains("{{"))

        let remaining = SpecPlanSection(document: document, workflow: workflow).remainingApprovals
        #expect(remaining.contains("You approve: you approve the finished work"))
        #expect(remaining.contains("Gates: you decide on blocking findings"))
        #expect(remaining.contains("AI review: may send the work back for changes"))
        #expect(remaining.contains("QA: may send the work back for changes"))
        #expect(!remaining.contains { $0.hasPrefix("Plan the work") })
        #expect(remaining.first?.hasPrefix("The plan: goes straight to build") == true)
        #expect(remaining.last == SpecPlanSection.permissionLine)
        #expect(html.contains(SpecPlanSection.permissionLine))
    }

    @Test func theSpecCardCarriesEachWorkersModelAndReason() throws {
        let info = SpecDraftInfo(document: document, review: SpecReviewStatus())
        #expect(info.workers == document.workers)
        #expect(info.json.contains(#""model":"opus","model_reason":"Engine work""#))
        let old = try JSONDecoder().decode(SpecDraftInfo.self, from: Data(#"{"version":1,"criteria":2}"#.utf8))
        #expect(old.workers == nil)
        #expect(SpecDraftInfo(document: SpecDocument(title: "T"), review: SpecReviewStatus()).workers == nil)
    }

    @Test func draftsGetTheApproveControlAndCommittedSpecsDoNot() {
        let html = SpecPageRenderer().render(document, workflow: workflow)
        #expect(html.contains("<button id=\"spec-approve\" type=\"button\""))
        #expect(html.contains("window.lavish.queuePrompt('approve',{element:this,selector:'#spec-approve'"))
        #expect(html.contains("window.lavish.sendQueuedPrompts()"))
        #expect(SpecPageRenderer.bundledTemplate.contains("#spec-approve {"))
        var approved = document
        approved.status = .inProgress
        #expect(!SpecPageRenderer().render(approved, workflow: workflow).contains("id=\"spec-approve\""))
    }

    @Test func anUnresolvedWorkflowStillShowsWorkersAndTheCount() {
        let html = SpecPageRenderer().render(document)
        #expect(html.contains("<code>delivery</code> isn’t in this project"))
        #expect(html.contains("<strong>Swift Dev 1</strong>"))
        #expect(html.contains("<strong>3 agents total</strong>"))
        #expect(html.contains(SpecPlanSection.permissionLine))
        #expect(html.contains("id=\"spec-approve\""))
    }

    @Test func workflowSkillsAndModelRoundTripAndOldSpecsStillParse() throws {
        let parsed = try SpecDocument(markdown: document.markdown)
        #expect(parsed.workflow == "delivery")
        #expect(parsed.workers == document.workers)
        #expect(parsed.extraFrontMatter.isEmpty)
        #expect(try SpecDocument(markdown: parsed.markdown) == parsed)

        let old = try SpecDocument(markdown: "---\ntitle: Old\nworkers:\n  - {role: builder, name: Dev}\n---\n## Summary\n\nHi\n")
        #expect(old.workflow == nil)
        #expect(old.workers == [SpecWorker(role: "builder", name: "Dev")])
        #expect(old.workers[0].skills.isEmpty && old.workers[0].model == nil)

        let request = try JSONDecoder().decode(SpecDraftRequest.self, from: Data(#"{"title":"T","summary":"S","acceptance_criteria":["a"],"workflow":" delivery ","workers":[{"role":"builder","name":"Dev","skills":["swift",""],"model":"opus","model_reason":" Engine work "}]}"#.utf8))
        #expect(request.workflow == "delivery")
        #expect(request.workers == [SpecWorker(role: "builder", name: "Dev", skills: ["swift"], model: "opus", modelReason: "Engine work")])
        #expect(String(decoding: try JSONEncoder().encode(request.workers[0]), as: UTF8.self).contains(#""model_reason":"Engine work""#))
        let schema = HandoffTool.draftSpec.inputSchema
        guard case .object(let root) = schema, case .object(let properties)? = root["properties"] else { Issue.record("no schema"); return }
        #expect(properties["workflow"] != nil)
        guard case .object(let workers)? = properties["workers"], case .object(let items)? = workers["items"], case .object(let fields)? = items["properties"] else {
            Issue.record("no worker schema")
            return
        }
        #expect(fields["skills"] != nil && fields["model"] != nil && fields["model_reason"] != nil)
    }
}

@Suite struct SpecApprovalRuleTests {
    let workers = [SpecWorker(role: "builder", name: "Dev 1"), SpecWorker(role: "checker", name: "QA 1")]

    func plan(_ count: Int) -> Plan {
        Plan(summary: "S", tasks: (0..<count).map { PlanTask(id: "t\($0)", title: "Task \($0)") })
    }

    @Test func aPlanWithinTheApprovedBuildersFits() {
        #expect(SpecApproval.excess(plan: plan(1), workers: workers) == nil)
        #expect(SpecApproval.excess(plan: plan(1), workers: workers + [SpecWorker(role: "builder", name: "Dev 2")]) == nil)
        #expect(SpecApproval.excess(plan: plan(0), workers: workers) == nil)
    }

    @Test func moreBuildersOrANewRoleIsNamed() {
        #expect(SpecApproval.excess(plan: plan(3), workers: workers) == "Exceeds the approved spec: 3 builders planned, 1 approved")
        #expect(SpecApproval.excess(plan: plan(1), workers: [SpecWorker(role: "checker", name: "QA")]) == "Exceeds the approved spec: new role: builder")
    }

    @Test func onlyApprovedOrRunningSpecsWithWorkersCover() {
        var document = SpecDocument(title: "T", status: .approved, workers: workers)
        #expect(SpecApproval.covers(document))
        document.status = .inProgress
        #expect(SpecApproval.covers(document))
        document.status = .draft
        #expect(!SpecApproval.covers(document))
        #expect(!SpecApproval.covers(SpecDocument(title: "T", status: .approved)))
    }
}

@Suite struct SpecApproveTargetTests {
    @Test func theApproveControlOrABareApproveNoteIsAnApproval() {
        #expect(SpecFeedback.isApproval(LavishPrompt(prompt: "approve", selector: "#spec-approve")))
        #expect(SpecFeedback.isApproval(LavishPrompt(prompt: "", selector: "section#section-plan-approvals > div > button#spec-approve")))
        #expect(SpecFeedback.isApproval(LavishPrompt(prompt: "  Approve \n", selector: "main")))
        #expect(!SpecFeedback.isApproval(LavishPrompt(prompt: "approve once criterion 2 is fixed", selector: "main")))
        let (approvals, notes) = SpecFeedback.split([LavishPrompt(prompt: "approve"), LavishPrompt(prompt: "Shorter", selector: "section#section-summary")])
        #expect(approvals.count == 1 && notes.map(\.prompt) == ["Shorter"])
        let target = SpecFeedback.target(of: LavishPrompt(prompt: "Why 3?", selector: "section#section-plan-approvals > p"), in: SpecDocument(title: "T"))
        #expect(target == .section("Plan & approvals"))
    }
}

@MainActor
final class ApprovalLog {
    var approved: [Int64] = []
    var delivered: [String] = []
}

@MainActor
@Suite(.serialized) struct SpecPageApproveTests {
    typealias Setup = WorkflowDriverTests.Setup

    func approvePoll(note: String? = nil) -> String {
        let extra = note.map { #",{"uid":"2","prompt":"\#($0)","selector":"section#section-summary > p","tag":"p","text":"Add two text files."}"# } ?? ""
        return ##"{"session":{"status":"feedback"},"prompts":[{"uid":"1","prompt":"approve","selector":"#spec-approve","tag":"button","text":"Approve & start"}\##(extra)]}"##
    }

    func drafted() async throws -> (Setup, ChatSession, SpecReviews, FakeLavish, Chat) {
        let (setup, chat, reviews, fake) = try await SpecReviewTests().make()
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { SpecReviewTests().messages(setup, task).contains { $0.kind == .agent } }
        let owner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        _ = try await setup.driver.receive(.draftSpec(SpecReviewTests().request), from: owner.id!)
        try await waitUntil { fake.commands("poll").count == 1 }
        return (setup, chat, reviews, fake, task)
    }

    @Test func anApprovePromptApprovesAndRepliesWithoutReachingThePilot() async throws {
        let (setup, _, reviews, fake, task) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let log = ApprovalLog()
        reviews.approve = { log.approved.append($0.taskId) }
        reviews.deliver = { _, message in log.delivered.append(message) }

        fake.queuePoll(approvePoll(note: "Shorter please"))
        try await waitUntil { !fake.commands("reply").isEmpty }
        #expect(log.approved == [task.id!])
        #expect(fake.commands("reply").last?.last == "Approved, run started.")
        #expect(log.delivered.count == 1)
        #expect(log.delivered[0].contains("On Summary: Shorter please"))
        #expect(!log.delivered[0].contains("approve"))
    }

    @Test func anApprovalReportsFeedbackSentOnceEvenWithNotes() async throws {
        let (setup, _, reviews, _, task) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let log = ApprovalLog()
        let sent = DraftLog()
        reviews.approve = { log.approved.append($0.taskId) }
        reviews.deliver = { _, message in log.delivered.append(message) }
        reviews.feedbackSent = { sent.ids.append($0) }

        await reviews.received([LavishPrompt(prompt: "approve", selector: "#spec-approve")], taskId: task.id!)
        #expect(log.approved == [task.id!] && sent.ids == [task.id!])
        await reviews.received([LavishPrompt(prompt: "approve", selector: "#spec-approve"), LavishPrompt(prompt: "Shorter", selector: "main")], taskId: task.id!)
        #expect(log.delivered.count == 1 && sent.ids == [task.id!, task.id!])
    }

    @Test func aFailedApprovalDoesNotReportFeedbackSentButANoteStillDoes() async throws {
        let (setup, _, reviews, fake, task) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let sent = DraftLog()
        reviews.approve = { _ in throw ChatSessionError.runInProgress }
        reviews.deliver = { _, _ in }
        reviews.feedbackSent = { sent.ids.append($0) }

        await reviews.received([LavishPrompt(prompt: "approve", selector: "#spec-approve")], taskId: task.id!)
        #expect(sent.ids.isEmpty)
        #expect(fake.commands("reply").last?.last?.hasPrefix("Not started: ") == true)
        await reviews.received([LavishPrompt(prompt: "approve", selector: "#spec-approve"), LavishPrompt(prompt: "Shorter", selector: "main")], taskId: task.id!)
        #expect(sent.ids == [task.id!])
    }

    @Test func aFailedApprovalRepliesWithTheReasonAndDeliversNothing() async throws {
        let (setup, _, reviews, fake, _) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let log = ApprovalLog()
        reviews.approve = { _ in throw ChatSessionError.runInProgress }
        reviews.deliver = { _, message in log.delivered.append(message) }

        fake.queuePoll(approvePoll())
        try await waitUntil { !fake.commands("reply").isEmpty }
        #expect(fake.commands("reply").last?.last == "Not started: " + (ChatSessionError.runInProgress.errorDescription ?? ""))
        #expect(log.delivered.isEmpty)
        #expect(fake.commands("end").isEmpty)
    }

    @Test func approvingFromThePageStartsTheRunAndRepliesBeforeTheSessionEnds() async throws {
        let (setup, chat, reviews, fake, task) = try await drafted()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        reviews.approve = { key in _ = try await chat.approveSpec(taskId: key.taskId, in: setup.project) }

        fake.queuePoll(approvePoll())
        try await waitUntil { fake.commands("end").count == 1 }
        let commands = fake.invocations.compactMap { $0.arguments.dropFirst(2).first }
        let reply = try #require(commands.firstIndex(of: "reply"))
        #expect(reply < (commands.firstIndex(of: "end") ?? -1))
        #expect(fake.commands("reply").last?.last == "Approved, run started.")
        #expect(try setup.harness.database.runs(taskId: task.id!).contains(where: \.isActive))
        #expect(reviews.session(taskId: task.id!) == nil)

        let run = try #require(try setup.harness.database.runs(taskId: task.id!).first)
        try await setup.engine.cancel(run)
    }

    @Test func aTaskChatPlanWithinTheApprovedSpecBuildsWithoutAHold() async throws {
        let (setup, chat, reviews, _) = try await SpecReviewTests().make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { SpecReviewTests().messages(setup, task).contains { $0.kind == .agent } }
        let owner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        var request = SpecReviewTests().request
        request.workers = [SpecWorker(role: "builder", name: "Alpha", model: "sonnet"), SpecWorker(role: "builder", name: "Beta", model: "sonnet")]
        _ = try await setup.driver.receive(.draftSpec(request), from: owner.id!)

        let run = try await chat.approveSpec(taskId: task.id!, in: setup.project)
        try await WorkflowDriverTests().waitForStep(setup, run: run, "build")
        #expect(setup.engine.holds[run.id!] == nil)
        #expect(try setup.harness.database.chatRequests(runId: run.id!).isEmpty)
        try await setup.engine.cancel(try #require(try setup.harness.database.run(id: run.id!)))
    }
}

@MainActor
@Suite struct RetiredPlanApprovalTests {
    @Test func anOldPlanApprovalHoldReadsAsResolved() throws {
        let json = #"{"cursor":{"stepId":"plan","iteration":1,"attempt":1,"start":{"fresh":{}}},"hold":{"reason":"plan_approval","stepId":"plan","runStepId":4,"requestId":9,"message":"Approve the plan"},"loopCounts":{}}"#
        let state = try JSONDecoder().decode(RunEngineState.self, from: Data(json.utf8))
        #expect(state.hold == nil)
        #expect(state.cursor?.stepId == "plan")
        let approval = #"{"hold":{"reason":"approval","stepId":"approve","message":"Ship it"}}"#
        #expect(try JSONDecoder().decode(RunEngineState.self, from: Data(approval.utf8)).hold?.reason == .approval)
    }

    @Test func anOldPlanApprovalRequestReadsAsResolved() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/retired-\(UUID().uuidString)"))
        let task = try database.insert(Chat(projectId: try #require(project.id), title: "Old", body: "", source: .chat, status: .waitingOnYou, createdAt: .now, updatedAt: .now))
        try database.writer.write { db in
            try db.execute(
                sql: "INSERT INTO chatRequest (projectId, taskId, kind, title, body, status, createdAt) VALUES (?, ?, 'plan_approval', 'Approve the plan', '', 'open', ?)",
                arguments: [project.id, task.id, Date()]
            )
            try ChatRequestKind.resolveRetired(db)
        }
        #expect(try database.openChatRequests(projectId: try #require(project.id)).isEmpty)
        let stored = try #require(try database.writer.read { db in try ChatRequest.fetchOne(db) })
        #expect(stored.status == .dismissed && stored.kind == .notice && stored.resolvedAt != nil)
    }

    @Test func anOldApprovePlansSettingIsIgnored() throws {
        let preferences = try YAMLDecoder().decode(ProjectPreferences.self, from: "base_branch: develop\napprove_plans: false\n")
        #expect(preferences == ProjectPreferences(baseBranch: "develop"))
        #expect(!(try YAMLEncoder().encode(preferences)).contains("approve_plans"))
    }
}
