import Darwin
import Foundation
import Testing
@testable import SaturnCore

extension RunDriverTests {
    static let qaOnly = PipelineCrew(checkers: [WorkflowHarness.qa])

    private func verdictSessions(_ setup: Setup) -> [String] {
        ((try? String(contentsOf: setup.harness.bin.appending(path: "verdict-sessions"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private func qaSteps(_ setup: Setup, run: Run) throws -> [RunStep] {
        try setup.harness.database.runSteps(runId: run.id!).filter { $0.stepId == WorkflowHarness.test }
    }

    private func qaAgent(_ setup: Setup, run: Run) throws -> Agent {
        try #require(try setup.harness.database.agents(inProject: setup.project.id!).first { $0.role == "checker" && $0.runId == run.id })
    }

    @Test func aStaleQABranchWithoutAWorktreeIsRecreated() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        try "".write(to: setup.harness.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        let run = try startRun(setup)
        try await waitForStep(setup, run: run, "plan")
        let git = setup.harness.repo.git
        try await git.run(["branch", "crew/qa-run-\(run.id!)/add-alpha-and-beta"], in: setup.harness.repo.root)

        let qa = try await setup.driver.prepareIntegrationWorktree(for: run, project: setup.project, git: git, purpose: "qa")

        guard case .ready(let path, let branch) = qa else { Issue.record("QA worktree had a conflict"); return }
        #expect(branch == "crew/qa-run-\(run.id!)/add-alpha-and-beta")
        #expect(FileManager.default.fileExists(atPath: path.appending(path: "README.md").path))
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }

    @Test func aLiveProcessInTheQAWorktreeIsStoppedBeforeItIsRecreated() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        try "".write(to: setup.harness.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        let run = try startRun(setup)
        try await waitForStep(setup, run: run, "plan")
        let git = setup.harness.repo.git
        guard case .ready(let path, _) = try await setup.driver.prepareIntegrationWorktree(for: run, project: setup.project, git: git, purpose: "qa") else {
            Issue.record("QA worktree had a conflict"); return
        }
        try FileManager.default.createDirectory(at: path.appending(path: "node_modules/.cache"), withIntermediateDirectories: true)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/bin/sleep")
        holder.arguments = ["60"]
        holder.currentDirectoryURL = path.appending(path: "node_modules/.cache")
        try holder.run()
        defer { if holder.isRunning { kill(holder.processIdentifier, SIGKILL) } }

        let again = try await setup.driver.prepareIntegrationWorktree(for: run, project: setup.project, git: git, purpose: "qa")

        guard case .ready(let recreated, _) = again else { Issue.record("QA worktree had a conflict"); return }
        try await waitUntil(timeout: .seconds(5)) { !holder.isRunning }
        #expect(realPath(of: recreated) == realPath(of: path))
        #expect(!FileManager.default.fileExists(atPath: recreated.appending(path: "node_modules").path))
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }

    @Test func aCheckerWithoutAVerdictGetsAFreshSessionAndTheStepSucceeds() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        try "2".write(to: setup.harness.bin.appending(path: "qa-no-verdict"), atomically: true, encoding: .utf8)

        let run = try startRun(setup, crew: Self.qaOnly)
        try await waitForHold(setup, run: run, .approval, timeout: .seconds(60))

        let steps = try qaSteps(setup, run: run)
        #expect(steps.map(\.status) == [.failed, .succeeded])
        #expect(steps.first?.output?.contains(RunEngine.autoRetryNote(1)) == true)
        let sessions = verdictSessions(setup)
        #expect(sessions.count == 3)
        #expect(sessions[0] == sessions[1])
        #expect(sessions[2] != sessions[0])
        #expect(try setup.harness.database.chatRequests(runId: run.id!).map(\.kind) == [HoldReason.approval.requestKind])
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }

    @Test func aCheckerThatNeverGivesAVerdictStopsAfterTwoRetriesAndThePilotRetriesTheFailedRun() async throws {
        let setup = try await makeSetup()
        defer { setup.harness.cleanUp() }
        setup.driver.engine = setup.engine
        try "6".write(to: setup.harness.bin.appending(path: "qa-no-verdict"), atomically: true, encoding: .utf8)

        let run = try startRun(setup, crew: Self.qaOnly)
        try await waitForHold(setup, run: run, .stepFailed, timeout: .seconds(90))

        #expect(try qaSteps(setup, run: run).map(\.status) == [.failed, .failed, .failed])
        #expect(Set(verdictSessions(setup)).count == 3)
        let hold = try #require(setup.engine.holds[run.id!])
        #expect(hold.body?.contains("Saturn already retried this step 2 times.") == true)
        var owner = try #require(try setup.harness.database.agents(inProject: setup.project.id!).first { $0.role == "pilot" && $0.runId == run.id })
        owner.taskId = run.taskId
        try await setup.harness.database.writer.write { [owner] db in try owner.update(db) }
        let qa = try qaAgent(setup, run: run)
        await #expect(throws: HandoffError.self) {
            try await setup.driver.receive(.agentMessage(agent: qa.name, message: "Please submit your verdict"), from: owner.id!)
        }

        try setup.engine.resolveFailure(try #require(setup.engine.runs[run.id!]), retry: false)
        try await waitUntil(timeout: .seconds(10)) { (try? setup.harness.database.run(id: run.id!))??.status == .failed }
        let reply = try await setup.driver.receive(.resolveRunHold(runID: run.id!, action: .retry, note: nil), from: owner.id!)
        #expect(reply.contains("running the step again"))
        try await waitForHold(setup, run: run, .approval, timeout: .seconds(60))

        #expect(try qaSteps(setup, run: run).map(\.status) == [.failed, .failed, .failed, .succeeded])
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }
}
