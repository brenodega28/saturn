import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct SpecLifecycleTests {
    typealias Setup = RunDriverTests.Setup

    let request = SpecDraftRequest(
        title: "Alpha and beta files", owner: "Sam", summary: "Add two text files.",
        interfaces: ["alpha.txt", "beta.txt"], outOfScope: ["A gamma file"],
        acceptanceCriteria: ["alpha.txt exists", "beta.txt exists"], verification: "ls the repository root"
    )

    func makeChat() async throws -> (Setup, ChatSession) {
        let setup = try await RunDriverTests().makeSetup()
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        return (setup, chat)
    }

    func messages(_ setup: Setup, _ task: Chat) -> [ChatMessage] {
        (try? setup.harness.database.chatMessages(taskId: task.id!)) ?? []
    }

    func draftURL(_ setup: Setup, _ task: Chat) -> URL {
        SpecStore(paths: setup.harness.runtime.paths).draftURL(projectId: setup.project.id!, taskId: task.id!)
    }

    func mainCheckoutStatus(_ setup: Setup) async throws -> String {
        try await setup.harness.repo.git.run(["status", "--porcelain"], in: setup.harness.repo.root).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func theRequestPilotDraftsAndReplacesTheSpecOutsideTheCheckout() async throws {
        let (setup, chat) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .agent } }
        let chatOwner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        #expect(setup.driver.tools(for: chatOwner).contains(.draftSpec))
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains("mcp__saturn__draft_spec"))

        let reply = try await setup.driver.receive(.draftSpec(request), from: chatOwner.id!)
        #expect(reply.contains("rendered its review page"))
        #expect(reply.contains("The Lavish review page did not open"))
        #expect(!reply.contains(HandoffTool.replySpec.qualifiedName))
        #expect(reply.contains("spec/alpha-and-beta-files.md"))
        let url = draftURL(setup, task)
        #expect(url.path.hasPrefix(setup.harness.data.path))
        let page = SpecPageRenderer.pageURL(for: url)
        #expect(page.lastPathComponent == "\(task.id!).html")
        let html = try String(contentsOf: page, encoding: .utf8)
        #expect(html.contains("Alpha and beta files") && html.components(separatedBy: "data-criterion=").count == 3)
        let first = try SpecDocument(markdown: String(contentsOf: url, encoding: .utf8))
        #expect(first.title == "Alpha and beta files" && first.status == .draft && first.owner == "Sam")
        #expect(first.version == 1 && first.workers.isEmpty)
        #expect(first.acceptanceCriteria.map(\.text) == ["alpha.txt exists", "beta.txt exists"])
        #expect(try await mainCheckoutStatus(setup).isEmpty)

        var revised = request
        revised.title = "Alpha, beta and gamma"
        revised.owner = nil
        revised.acceptanceCriteria.append("gamma.txt exists")
        revised.workers = [SpecWorker(role: "builder", name: "Claude Code 1")]
        _ = try await setup.driver.receive(.draftSpec(revised), from: chatOwner.id!)
        let second = try SpecDocument(markdown: String(contentsOf: url, encoding: .utf8))
        #expect(second.version == 2)
        #expect(second.workers == [SpecWorker(role: "builder", name: "Claude Code 1")])
        #expect(second.title == "Alpha, beta and gamma" && second.owner == "Sam" && second.created == first.created)
        #expect(second.acceptanceCriteria.count == 3)
        let drafts = SpecStore(paths: setup.harness.runtime.paths).drafts(projectId: setup.project.id!)
        #expect(drafts.map(\.url.lastPathComponent) == [url.lastPathComponent])
        #expect(drafts.map(\.taskId) == [task.id] && drafts.first?.document?.title == "Alpha, beta and gamma")

        #expect(try String(contentsOf: page, encoding: .utf8).contains("gamma.txt exists"))
        #expect(!FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("seen").path))

        revised.acceptanceCriteria[2] = "gamma.txt exists and says hello"
        let third = try await setup.driver.receive(.draftSpec(revised), from: chatOwner.id!)
        #expect(third.contains("re-rendered"))
        #expect(try SpecDocument(markdown: String(contentsOf: url, encoding: .utf8)).acceptanceCriteria.last?.text == "gamma.txt exists and says hello")
        #expect(try String(contentsOf: page, encoding: .utf8).contains("gamma.txt exists and says hello"))

        try await chat.send("CHAT what changed?", to: task, in: setup.project)
        try await waitUntil { messages(setup, task).filter { $0.kind == .agent }.count == 2 }
        let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(chatOwner.id!), encoding: .utf8)
        #expect(!transcript.contains("the user edited this request’s spec draft"))
        #expect(try await mainCheckoutStatus(setup).isEmpty)
    }

    @Test func rejectingASpecTellsThePilotAndTheNextDraftIsANewVersion() async throws {
        let (setup, chat) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .agent } }
        let chatOwner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        _ = try await setup.driver.receive(.draftSpec(request), from: chatOwner.id!)
        let proposal = try setup.harness.database.insert(ChatMessage(
            projectId: setup.project.id!, taskId: task.id!, kind: .proposal, text: "Brief", title: "Alpha", status: .open, createdAt: .now
        ))

        try chat.reject(proposal)

        let url = draftURL(setup, task)
        #expect(try SpecDocument(markdown: String(contentsOf: url, encoding: .utf8)).status == .rejected)
        #expect(messages(setup, task).first { $0.id == proposal.id }?.status == .dismissed)
        try await chat.send("CHAT not like this, use one file", to: task, in: setup.project)
        try await waitUntil { messages(setup, task).filter { $0.kind == .agent }.count == 2 }
        let sent = setup.harness.runtime.session(for: chatOwner)?.transcript.entries.compactMap { entry -> String? in
            if case .user(let text) = entry.content { return text }
            return nil
        } ?? []
        #expect(sent.last?.contains("the user rejected spec v1 “Alpha and beta files”") == true)

        _ = try await setup.driver.receive(.draftSpec(request), from: chatOwner.id!)
        let next = try SpecDocument(markdown: String(contentsOf: url, encoding: .utf8))
        #expect(next.status == .draft && next.version == 2)
    }

    @Test func draftsResolvesLatestCommittedPathPerTaskAcrossManyRuns() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "spec-drafts-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SpecStore(paths: AppPaths(root: root))

        for taskId in Int64(1)...10 {
            let url = store.draftURL(projectId: 1, taskId: taskId)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "---\ntitle: Draft \(taskId)\nstatus: draft\nversion: 1\n---\n# Draft \(taskId)\n".write(to: url, atomically: true, encoding: .utf8)
        }
        // Draft with explicit draftId should not receive committedPath
        let namedURL = store.draftURL(projectId: 1, taskId: 1, draftId: "variant")
        try "---\ntitle: Variant\nstatus: draft\nversion: 1\n---\n# Variant\n".write(to: namedURL, atomically: true, encoding: .utf8)

        // Multiple runs linking to task 3: highest runId (25) must win; other projectId must be ignored
        try store.save(RunSpecLink(projectId: 1, taskId: 3, path: "spec/old.md", branch: "b1"), runId: 5)
        try store.save(RunSpecLink(projectId: 1, taskId: 3, path: "spec/latest.md", branch: "b2"), runId: 25)
        try store.save(RunSpecLink(projectId: 1, taskId: 3, path: "spec/mid.md", branch: "b3"), runId: 15)
        try store.save(RunSpecLink(projectId: 2, taskId: 3, path: "spec/other-project.md", branch: "b4"), runId: 99)

        let drafts = store.drafts(projectId: 1)
        #expect(drafts.count == 11)
        let task3 = try #require(drafts.first { $0.taskId == 3 && $0.draftId == nil })
        #expect(task3.relativePath == "spec/latest.md")
        let variant = try #require(drafts.first { $0.taskId == 1 && $0.draftId == "variant" })
        #expect(variant.relativePath == nil)
        let task7 = try #require(drafts.first { $0.taskId == 7 && $0.draftId == nil })
        #expect(task7.relativePath == nil)
    }

    @Test func startingTheProposalCommitsTheSpecOnTheRunBranchAndSeedsThePlan() async throws {
        let (setup, chat) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT-PROPOSE alpha and beta", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .proposal } }
        let chatOwner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        _ = try await setup.driver.receive(.draftSpec(request), from: chatOwner.id!)

        let run = try await chat.start(try #require(messages(setup, task).first { $0.kind == .proposal }), in: setup.project)
        try await RunDriverTests().waitForStep(setup, run: run, "build")
        let runID = try #require(run.id)
        let git = setup.harness.repo.git
        let root = setup.harness.repo.root

        let branch = RunSpecLink.branch(runId: runID)
        let committed = try await git.run(["show", "\(branch):spec/alpha-and-beta-files.md"], in: root)
        let document = try SpecDocument(markdown: committed)
        #expect(document.status == .inProgress)
        #expect(document.linkedRuns == [runID])
        #expect(document.acceptanceCriteria.map(\.text) == ["alpha.txt exists", "beta.txt exists"])
        #expect(try await git.run(["log", "-1", "--format=%s", branch], in: root).trimmingCharacters(in: .whitespacesAndNewlines) == "Add spec: Alpha and beta files")
        #expect(try await mainCheckoutStatus(setup).isEmpty)
        #expect(try SpecDocument(markdown: String(contentsOf: draftURL(setup, task), encoding: .utf8)).status == .inProgress)

        let planStep = try #require(try setup.harness.database.runSteps(runId: runID).first { $0.stepId == "plan" })
        let plan = try #require(planStep.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.plan)
        #expect(plan.spec?.acceptanceCriteria == ["alpha.txt exists", "beta.txt exists"])
        #expect(plan.spec?.verification == "ls the repository root")
        let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(chatOwner.id!), encoding: .utf8)
        #expect(transcript.contains("The user’s spec"))

        let planner = Plan(summary: "x", tasks: plan.tasks, spec: PlanSpec(interfaces: ["gamma()"], acceptanceCriteria: ["Something else"], verification: "Other"), checkers: plan.checkers)
        _ = try await setup.driver.receive(.plan(planner), from: chatOwner.id!)
        try await setup.engine.cancel(try #require(setup.engine.runs[runID]))
    }

    @Test func plansKeepTheSpecFilesCriteria() {
        let file = PlanSpec(interfaces: ["alpha.txt"], acceptanceCriteria: ["alpha.txt exists"], verification: "")
        let merged = file.authoritative(over: PlanSpec(interfaces: ["alpha.txt", "gamma()"], outOfScope: ["delta"], acceptanceCriteria: ["Something else"], verification: "make test"))
        #expect(merged.acceptanceCriteria == ["alpha.txt exists"])
        #expect(merged.interfaces == ["alpha.txt", "gamma()"])
        #expect(merged.outOfScope == ["delta"])
        #expect(merged.verification == "make test")
        #expect(file.authoritative(over: nil) == file)
    }

    @Test func aFailedCriterionBlocksAndNotVerifiedOnlyWarns() {
        let criteria = ["alpha.txt exists", "beta.txt exists", "gamma.txt exists"]
        let review = Verdict(outcome: "approved", summary: "", criteria: [
            CriterionResult(criterion: "1. alpha.txt exists", status: .fail, evidence: "ls shows no alpha.txt"),
            CriterionResult(criterion: "beta.txt exists", status: .notVerified, evidence: "Couldn't run ls"),
        ])
        let findings = SpecCriteria.findings(criteria: criteria, verdicts: [review])
        #expect(findings.map(\.kind) == [.criteria, .criteria, .criteria])
        #expect(findings.map(\.severity) == [.blocking, .warning, .warning])
        #expect(findings[0].title == "Criterion 1 failed: alpha.txt exists")
        #expect(findings[0].detail == "ls shows no alpha.txt")
        #expect(findings[2].title == "Criterion 3 has no result: gamma.txt exists")
        #expect(!GateReport(findings: findings).passed)

        let qa = Verdict(outcome: "passed", summary: "", criteria: [
            CriterionResult(criterion: "1", status: .pass, evidence: "alpha.txt:1"),
            CriterionResult(criterion: "#2", status: .pass, evidence: "beta.txt:1"),
            CriterionResult(criterion: "Gamma.txt exists!", status: .pass, evidence: "gamma.txt:1"),
        ])
        #expect(SpecCriteria.findings(criteria: criteria, verdicts: [review, qa]).isEmpty)
        #expect(SpecCriteria.findings(criteria: criteria, verdicts: [qa, review]).map(\.severity) == [.blocking, .warning])
        #expect(SpecCriteria.findings(criteria: criteria, verdicts: []).isEmpty)
        #expect(SpecCriteria.report(criteria: criteria, verdicts: [review]).map(\.status) == [.fail, .notVerified, .notVerified])
    }

    @Test func verdictsDecodeCriterionResultsLeniently() throws {
        let arguments = JSONValue.parse(#"{"outcome":"approved","summary":"ok","criteria":[{"criterion":"1. alpha","status":"Passed","evidence":"a.txt"},{"criterion":2,"status":"not verified"},{"status":"fail"},"junk"]}"#)
        guard case .verdict(let verdict)? = try arguments.map(HandoffTool.submitVerdict.decode) else {
            Issue.record("Expected a verdict")
            return
        }
        #expect(verdict.criteria == [
            CriterionResult(criterion: "1. alpha", status: .pass, evidence: "a.txt"),
            CriterionResult(criterion: "2", status: .notVerified),
        ])
        let bare = JSONValue.parse(#"{"outcome":"approved","summary":"ok","criteria":"oops"}"#)
        guard case .verdict(let plain)? = try bare.map(HandoffTool.submitVerdict.decode) else {
            Issue.record("Expected a verdict")
            return
        }
        #expect(plain.criteria.isEmpty)
        let encoded = String(decoding: try JSONEncoder().encode(Verdict(outcome: "approved", summary: "ok")), as: UTF8.self)
        #expect(!encoded.contains("criteria"))
        let schema = HandoffTool.submitVerdict.inputSchema.compactJSON
        #expect(schema.contains("\"criteria\"") && schema.contains("not_verified"))
    }

    @Test func approvalTicksPassingCriteriaAndMarksTheSpecDone() async throws {
        let (setup, chat) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT-PROPOSE alpha and beta", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .proposal } }
        let chatOwner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        var crewed = request
        crewed.workers = [
            SpecWorker(role: "builder", name: "Dev 1"), SpecWorker(role: "builder", name: "Dev 2"),
            SpecWorker(role: "checker", name: "Reviewer"), SpecWorker(role: "checker", name: "QA"),
        ]
        _ = try await setup.driver.receive(.draftSpec(crewed), from: chatOwner.id!)
        let run = try await chat.start(try #require(messages(setup, task).first { $0.kind == .proposal }), in: setup.project)
        let runID = try #require(run.id)
        try await RunDriverTests().waitForHold(setup, run: run, .approval, timeout: .seconds(60))
        let steps = try setup.harness.database.runSteps(runId: runID).map(\.stepId)
        #expect(steps == ["plan", "build", "checks", "gates", "check:Reviewer", "check:QA", "approve"])

        let checkers = try setup.harness.database.agents(inProject: setup.project.id!).filter { $0.runId == runID && $0.kind == .checker }
        #expect(checkers.count == 2)
        for agent in checkers {
            let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(agent.id!), encoding: .utf8)
            #expect(transcript.contains(#"## Acceptance criteria to check\n1. alpha.txt exists\n2. beta.txt exists"#), "\(agent.role)")
        }

        let verdicts = [
            Verdict(outcome: "changes_requested", summary: "", criteria: [CriterionResult(criterion: "1", status: .fail), CriterionResult(criterion: "2", status: .pass)]),
            Verdict(outcome: "passed", summary: "", criteria: [CriterionResult(criterion: "alpha.txt exists", status: .pass)]),
            Verdict(outcome: "passed", summary: "", criteria: [CriterionResult(criterion: "beta.txt exists", status: .notVerified)]),
        ]
        let encoder = JSONEncoder()
        try await setup.harness.database.writer.write { db in
            for (index, verdict) in verdicts.enumerated() {
                var step = RunStep(
                    runId: runID, stepId: index == 0 ? "check:Reviewer" : "check:QA", iteration: 10 + index, status: .succeeded, outcome: verdict.outcome,
                    output: String(decoding: try encoder.encode(StepOutput(verdict: verdict)), as: UTF8.self), startedAt: .now, endedAt: .now
                )
                try step.insert(db)
            }
        }

        try setup.engine.resolveApproval(run, approved: true)
        try await waitUntil(timeout: .seconds(30)) { (try? setup.harness.database.run(id: runID))??.status == .succeeded }

        let git = setup.harness.repo.git
        let root = setup.harness.repo.root
        let merged = try SpecDocument(markdown: try await git.run(["show", "main:spec/alpha-and-beta-files.md"], in: root))
        #expect(merged.status == .done)
        #expect(merged.linkedRuns == [runID])
        #expect(merged.acceptanceCriteria == [SpecCriterion(text: "alpha.txt exists", checked: true), SpecCriterion(text: "beta.txt exists", checked: false)])
        let subjects = try await git.run(["log", "--format=%s", "main"], in: root)
        #expect(subjects.contains("Update spec: Alpha and beta files"))
        #expect(subjects.contains("Add spec: Alpha and beta files"))
        #expect(try SpecDocument(markdown: String(contentsOf: draftURL(setup, task), encoding: .utf8)).status == .done)
        #expect(!(try await git.run(["branch", "--list", RunSpecLink.branch(runId: runID)], in: root)).contains("spec-run"))
    }

    @Test func thePostReviewGateOnlyRaisesFindingsNotDecidedAtAnEarlierGate() {
        let size = GateFinding(kind: .size, severity: .blocking, title: "Large change: 900 lines in 3 files", detail: "Split it.", agentName: "Dev 1")
        let secret = GateFinding(kind: .secret, severity: .blocking, title: "Possible secret: a Stripe live key", detail: "Remove it.", file: "a.py", line: 3, agentName: "Dev 1")
        let newSecret = GateFinding(kind: .secret, severity: .blocking, title: "Possible secret: a private key", detail: "Remove it.", file: "b.pem", line: 1, agentName: "Dev 1")
        let criterion = GateFinding(kind: .criteria, severity: .blocking, title: "Criterion 1 failed: alpha.txt exists", detail: "missing")
        let earlier = PreviousOutput(stepId: "gates", iteration: 1, outcome: StepOutcome.passed, output: StepOutput(gates: GateReport(findings: [size, secret, criterion])))

        #expect(GateReport.undecided([size, secret, newSecret, criterion], after: [earlier], stepId: "criteria") == [newSecret, criterion])
        #expect(GateReport.undecided([size, secret], after: [earlier], stepId: "gates") == [size, secret])
        #expect(GateReport.undecided([size], after: [], stepId: "criteria") == [size])
    }

    @Test func requestsWithoutASpecStartExactlyAsBefore() async throws {
        let (setup, chat) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT-PROPOSE alpha and beta", in: setup.project, kind: .task)
        try await waitUntil { messages(setup, task).contains { $0.kind == .proposal } }
        let run = try await chat.start(try #require(messages(setup, task).first { $0.kind == .proposal }), in: setup.project)
        try await RunDriverTests().waitForStep(setup, run: run, "build")
        #expect(SpecStore(paths: setup.harness.runtime.paths).link(runId: run.id!) == nil)
        #expect(try await setup.harness.repo.git.run(["branch", "--list", "saturn/*"], in: setup.harness.repo.root).isEmpty)
        let plan = try #require(try setup.harness.database.runSteps(runId: run.id!).first { $0.stepId == "plan" }?.output
            .flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.plan)
        #expect(plan.spec == nil)
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }
}
