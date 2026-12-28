import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
final class EvalRecorder {
    var progress: [EvalProgress] = []
    var prompts: [String] = []
    var reply: String? = #"{"criteria":[{"name":"scope","score":2,"rationale":"Tight."},{"name":"leak","score":1}]}"#
}

@MainActor
struct EvalFixture {
    let h: DaemonHarness
    let runner: EvalSuiteRunner
    let recorder: EvalRecorder
    let head: String

    static let hiddenTest = """
    diff --git a/hidden/alpha_test.sh b/hidden/alpha_test.sh
    new file mode 100644
    --- /dev/null
    +++ b/hidden/alpha_test.sh
    @@ -0,0 +1 @@
    +test -s alpha.txt

    """

    static let planted = """
    diff --git a/planted.txt b/planted.txt
    new file mode 100644
    --- /dev/null
    +++ b/planted.txt
    @@ -0,0 +1 @@
    +off by one

    """

    static func make() async throws -> EvalFixture {
        let h = try await DaemonHarness.make()
        let recorder = EvalRecorder()
        let git = h.repo.git
        let runner = EvalSuiteRunner(
            database: h.host.database, chatSession: h.host.chatSession, engine: h.host.engine, runtime: h.host.runtime, paths: h.paths,
            timing: EvalRunnerTiming(pollInterval: .milliseconds(40), idleGrace: .milliseconds(300)),
            git: { git },
            judge: { prompt, _ in recorder.prompts.append(prompt); return recorder.reply },
            onProgress: { recorder.progress.append($0) }
        )
        let head = try await git.run(["rev-parse", "HEAD"], in: h.repo.root).trimmingCharacters(in: .whitespacesAndNewlines)
        let fixture = EvalFixture(h: h, runner: runner, recorder: recorder, head: head)
        try fixture.writeFile("evals/rubrics/r.yaml", """
        id: r
        target: spec
        criteria:
          - name: scope
            scale: 0-2
            guidance: Stays in scope.
          - name: leak
            scale: pass/fail
            guidance: No code.
        """)
        try fixture.writeFile("evals/rubrics/q.yaml", """
        id: q
        target: commanderQuestions
        criteria:
          - name: scope
            scale: 0-2
            guidance: Asks what matters.
          - name: leak
            scale: pass/fail
            guidance: Nothing the repo answers.
        """)
        try fixture.writeFile("evals/rubrics/labels/good.yaml", """
        id: good
        rubric: r
        sample: A tight spec.
        scores:
          - name: scope
            score: 2
          - name: leak
            score: 0
        """)
        return fixture
    }

    func writeFile(_ path: String, _ text: String) throws {
        let url = h.repo.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func addCase(_ id: String, kind: EvalCaseKind, request: String, timeoutMinutes: Double = 5, extra: String = "") throws {
        try writeFile("evals/cases/\(id)/case.yaml", """
        id: \(id)
        kind: \(kind.rawValue)
        title: Case \(id)
        repoCommit: \(head)
        request: \(request)
        timeoutMinutes: \(timeoutMinutes)
        baselineCostUSD: 0.5
        \(extra)
        """)
    }

    func addReplay(
        _ id: String, request: String = "Add alpha and beta", checks: [String], answers: String = "", timeoutMinutes: Double = 5
    ) throws {
        try writeFile("evals/cases/\(id)/hidden.patch", Self.hiddenTest)
        try addCase(id, kind: .replay, request: request, timeoutMinutes: timeoutMinutes, extra: """
        hiddenTests: hidden.patch
        expectedPaths: [alpha.txt, beta.txt, hidden/]
        checks:
        \(checks.map { "  - \"\($0)\"" }.joined(separator: "\n"))
        \(answers)
        """)
    }

    func suite() throws -> EvalSuite { try EvalCaseLoader.load(repository: h.repo.root) }

    func start(_ ids: [String], repeats: Int = 1) throws -> String {
        try runner.start(suite: suite(), caseIDs: ids, repeats: repeats, models: [:], judgeModel: nil)
    }

    func finish(_ runID: String) async throws -> EvalSuiteRun {
        await runner.wait(runID: runID)
        return try #require(try h.host.database.evalRun(id: runID))
    }

    func attempt(_ run: EvalSuiteRun, _ caseID: String, _ number: Int = 1) throws -> EvalAttempt {
        try #require(run.cases.first { $0.caseID == caseID }?.attempts.first { $0.attempt == number })
    }

    func evalProjects() throws -> [Project] {
        try h.host.database.writer.read { db in
            try Project.filter(Project.Columns.kind == ProjectKind.eval.rawValue).fetchAll(db)
        }
    }

    func cleanUp() async {
        await h.cleanUp()
    }
}

@MainActor
final class EvalVisibilityProbe {
    var sampled = 0
    var leaks: [String] = []
    var remotes: [String] = []
    var sawEvalProject = false
    var sawMergeQueueRow = false

    func watch(_ fixture: EvalFixture, runID: String, caseID: String) -> Task<Void, Never> {
        Task { @MainActor in
            let database = fixture.h.host.database
            let directory = fixture.h.paths.evalAttemptDirectory(runID: runID, caseID: caseID, attempt: 1)
            while fixture.runner.isActive(runID) {
                let evals = (try? fixture.evalProjects()) ?? []
                let ids = Set(evals.compactMap(\.id))
                if !ids.isEmpty {
                    sawEvalProject = true
                    sampled += 1
                    let open = ((try? database.openProjects()) ?? []).compactMap(\.id)
                    let recent = ((try? database.recentProjects(limit: 100)) ?? []).compactMap(\.id)
                    if !ids.isDisjoint(with: open) { leaks.append("openProjects") }
                    if !ids.isDisjoint(with: recent) { leaks.append("recentProjects") }
                    if fixture.h.host.mergeQueue.entries.contains(where: { ids.contains($0.projectId) }) { leaks.append("mergeQueue") }
                    let rows = (try? await database.writer.read { db in
                        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM mergeQueue WHERE projectId IN (\(ids.map(String.init).joined(separator: ",")))")
                    }) ?? 0
                    if (rows ?? 0) > 0 { sawMergeQueueRow = true }
                    if let remote = try? await fixture.h.repo.git.run(["remote"], in: directory),
                       !remote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        remotes.append(remote)
                    }
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5))) struct EvalRunnerTests {
    @Test func aReplayPassesItsHiddenTestsAndAFailingOneIsGradedFailed() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try f.addReplay("good", checks: ["sh hidden/alpha_test.sh", "test -s beta.txt"])
        try f.addReplay("bad", checks: ["sh hidden/alpha_test.sh", "false"])
        let runID = try f.start(["good", "bad"])
        let probe = EvalVisibilityProbe()
        let watching = probe.watch(f, runID: runID, caseID: "good")
        let run = try await f.finish(runID)
        await watching.value

        let good = try f.attempt(run, "good")
        #expect(good.status == .passed, "\(good.detail ?? "")")
        #expect(good.passed)
        #expect(good.failure == nil)
        let bad = try f.attempt(run, "bad")
        #expect(bad.status == .failed)
        #expect(bad.failure == .hiddenTestsFailed)
        #expect(bad.detail?.contains("false exited 1") == true)
        #expect(run.state == .finished)
        #expect(run.endedAt != nil)
        #expect(run.totals.passRate == 0.5)

        #expect(probe.sawEvalProject)
        #expect(probe.sampled > 0)
        #expect(probe.leaks.isEmpty, "\(probe.leaks)")
        #expect(probe.remotes.isEmpty)
        #expect(try f.evalProjects().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.h.paths.evalRunDirectory(runID).path))
        #expect(try f.h.host.database.evalRuns().map(\.runID) == [runID])

        let statuses = f.recorder.progress.filter { $0.caseID == "good" }.map(\.status)
        #expect(statuses.first == .running)
        #expect(statuses.last == .passed)
        #expect(f.recorder.progress.allSatisfy { $0.runID == runID })
        let branches = try await f.h.repo.branches()
        #expect(branches == ["main"] || branches.allSatisfy { !$0.hasPrefix("crew/") })
    }

    @Test func questionsAreAnsweredByRegexAndAnUnmatchedOneStopsTheAttempt() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try f.addCase("answered", kind: .rubric, request: "SPEC-ASK Add alpha and beta", timeoutMinutes: 1, extra: """
        rubric: r
        answers:
          - match: "(?i)tier"
            answer: Gold
        """)
        try f.addCase("unanswered", kind: .rubric, request: "SPEC-ASK Add alpha and beta", timeoutMinutes: 1, extra: """
        rubric: r
        answers:
          - match: "colour"
            answer: Blue
        """)
        let run = try await f.finish(try f.start(["unanswered", "answered"]))

        let unanswered = try f.attempt(run, "unanswered")
        #expect(unanswered.status == .failed)
        #expect(unanswered.failure == .unansweredQuestion)
        #expect(unanswered.detail == "Which tier name?")
        let answered = try f.attempt(run, "answered")
        #expect(answered.failure != .unansweredQuestion, "\(answered.detail ?? "")")
        #expect(answered.status == .passed, "\(answered.detail ?? "")")
    }

    @Test func aStalledRunTimesOut() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try "".write(to: f.h.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        try f.addReplay("stall", checks: ["true"], timeoutMinutes: 0.1)
        let run = try await f.finish(try f.start(["stall"]))
        let attempt = try f.attempt(run, "stall")
        #expect(attempt.status == .failed)
        #expect(attempt.failure == .timeout)
        #expect(run.state == .finished)
        #expect(try f.evalProjects().isEmpty)
    }

    @Test func cancellingStopsTheAttemptAndTheRestOfTheRun() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try "".write(to: f.h.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        try f.addReplay("stall", checks: ["true"])
        let runID = try f.start(["stall"], repeats: 2)
        try await waitUntil(timeout: .seconds(60)) { ((try? f.evalProjects()) ?? []).contains { $0.id != nil } }
        try await Task.sleep(for: .milliseconds(300))
        try f.runner.cancel(runID: runID)
        let run = try await f.finish(runID)
        #expect(run.state == .cancelled)
        #expect(try f.attempt(run, "stall", 1).status == .cancelled)
        #expect(try f.attempt(run, "stall", 1).failure == .cancelled)
        #expect(try f.attempt(run, "stall", 2).status == .cancelled)
        #expect(try f.evalProjects().isEmpty)
        #expect(throws: EvalSuiteError.unknownRun("nope")) { try f.runner.cancel(runID: "nope") }
    }

    @Test func aPlantedBugIsGradedByPinRecallAndPrecision() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try f.writeFile("evals/cases/planted/planted.patch", EvalFixture.planted)
        try f.addCase("planted", kind: .plantedBug, request: "Review the planted change", timeoutMinutes: 1, extra: """
        plantedPatch: planted.patch
        expectedPins:
          - file: alpha.txt
            lines: [1, 1]
          - file: planted.txt
            lines: [1, 1]
        """)
        let run = try await f.finish(try f.start(["planted"]))
        let attempt = try f.attempt(run, "planted")
        #expect(attempt.recall == 0.5, "\(attempt.detail ?? "")")
        #expect(attempt.precision == 0.5)
        #expect(attempt.passed)
        #expect(run.totals.pinRecall == 0.5)
        #expect(run.totals.pinPrecision == 0.5)
    }

    @Test func rubricCasesAreJudgedAndTheJudgeIsCheckedAgainstLabels() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try f.addCase("spec", kind: .rubric, request: "SPEC-CLOSE Add alpha and beta", extra: "rubric: r")
        try f.addCase("questions", kind: .rubric, request: "SPEC-ASK Add alpha and beta", extra: "rubric: q")
        let run = try await f.finish(try f.start(["spec", "questions"]))

        let spec = try f.attempt(run, "spec")
        #expect(spec.status == .passed, "\(spec.detail ?? "")")
        #expect(spec.score == 1)
        #expect(spec.criteria.map(\.name) == ["scope", "leak"])
        #expect(spec.costUSD >= EvalSuiteRunner.judgeCallCostUSD)
        let questions = try f.attempt(run, "questions")
        #expect(questions.status == .passed, "\(questions.detail ?? "")")
        #expect(f.recorder.prompts.contains { $0.contains("Which tier name?") && $0.contains("the questions a Commander asked") })
        #expect(f.recorder.prompts.contains { $0.contains("Alpha and beta files") })
        #expect(run.totals.judgeAgreement == 0.5)
        #expect(run.totals.meanRubricScore == 1)
        #expect(run.judgeModel == EvalSuiteRunner.defaultJudgeModel)
    }

    @Test func aJudgeThatDoesNotAnswerFailsTheAttempt() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        f.recorder.reply = "I can’t grade this."
        try f.addCase("spec", kind: .rubric, request: "SPEC-CLOSE Add alpha and beta", extra: "rubric: r")
        let run = try await f.finish(try f.start(["spec"]))
        let attempt = try f.attempt(run, "spec")
        #expect(attempt.failure == .judgeFailed)
        #expect(attempt.detail == "I can’t grade this.")
    }

    @Test func theSuiteCommandsRunListAndCancelARun() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        try "".write(to: f.h.bin.appending(path: "plan-stall"), atomically: true, encoding: .utf8)
        try f.addReplay("stall", checks: ["true"])
        let repoPath = f.h.repo.root.path
        let list = try await f.h.host.perform(EvalCommands.SuiteList(repoPath: repoPath))
        #expect(list.cases.map(\.id) == ["stall"])
        let started = try await f.h.host.perform(EvalCommands.SuiteRun(caseIDs: ["stall"], repeats: 1, models: nil, judgeModel: "haiku", repoPath: repoPath))
        let live = try await f.h.host.perform(EvalCommands.SuiteResults(runID: started.runID))
        #expect(live.state == .running)
        #expect(live.judgeModel == "haiku")
        await #expect(throws: CommandFailure.self) {
            try await f.h.host.perform(EvalCommands.SuiteExport(runID: started.runID, repoPath: repoPath, version: "v1"))
        }
        #expect(try await f.h.host.perform(EvalCommands.SuiteRuns()).map(\.runID) == [started.runID])
        _ = try await f.h.host.perform(EvalCommands.SuiteCancel(runID: started.runID))
        try await waitUntil(timeout: .seconds(60)) { (try? f.h.host.database.evalRun(id: started.runID))?.state == .cancelled }
        let ended = try await f.h.host.perform(EvalCommands.SuiteResults(runID: started.runID))
        #expect(ended.state == .cancelled)
        await #expect(throws: CommandFailure.self) {
            try await f.h.host.perform(EvalCommands.SuiteRun(caseIDs: ["stall"], repeats: 0, models: nil, judgeModel: nil, repoPath: repoPath))
        }
        await #expect(throws: CommandFailure.self) { try await f.h.host.perform(EvalCommands.SuiteResults(runID: "nope")) }
        await #expect(throws: CommandFailure.self) { try await f.h.host.perform(EvalCommands.SuiteCancel(runID: "nope")) }

        let exported = try await f.h.host.perform(EvalCommands.SuiteExport(runID: started.runID, repoPath: repoPath, version: "v1"))
        #expect(exported.indexPath == f.h.repo.root.appending(path: "docs/evals/v1/index.html").path)
        #expect(FileManager.default.fileExists(atPath: exported.resultsPath))
        #expect(try await f.h.repo.status().contains("docs/"))
    }

    @Test func aRunLeftRunningByADaemonStopIsMarkedFailed() async throws {
        let f = try await EvalFixture.make()
        defer { Task { await f.cleanUp() } }
        let run = EvalSuiteRun(
            runID: "eval-old", state: .running, startedAt: .now, endedAt: nil, configTag: nil, judgeModel: "sonnet", repeats: 1,
            cases: [EvalCaseResult(caseID: "a", kind: .replay, title: "A", attempts: [
                EvalAttempt(attempt: 1, status: .passed, passed: true, costUSD: 1), EvalAttempt(attempt: 2, status: .running),
            ])],
            totals: EvalTotals()
        )
        try f.h.host.database.saveEvalRun(run, repoPath: "/tmp/repo")
        f.runner.recoverInterrupted()
        let stored = try #require(try f.h.host.database.evalRun(id: "eval-old"))
        #expect(stored.state == .failed)
        #expect(stored.endedAt != nil)
        #expect(try f.attempt(stored, "a", 1).status == .passed)
        #expect(try f.attempt(stored, "a", 2).status == .cancelled)
        #expect(stored.totals.costUSD == 1)
        #expect(try f.h.host.database.evalRunRepoPath(id: "eval-old") == "/tmp/repo")
    }
}
