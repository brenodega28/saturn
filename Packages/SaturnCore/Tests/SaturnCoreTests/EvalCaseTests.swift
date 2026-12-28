import Foundation
import Testing
@testable import SaturnCore

enum EvalRepo {
    static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }
}

@Suite struct EvalCaseTests {
    static let replay = """
    id: sample-replay
    kind: replay
    title: Sample
    repoCommit: 5d2dc346b8416a5b3d1c0d72a4bab533a95904ac
    request: Do the thing.
    answers:
      - match: "tier"
        answer: Gold.
    hiddenTests: hidden.patch
    checks:
      - "true"
    timeoutMinutes: 10
    baselineCostUSD: 1.5
    """

    func field(_ text: String) -> String? {
        do {
            _ = try EvalCaseLoader.parseCase(text, file: "case.yaml")
            return nil
        } catch let EvalSuiteError.invalidField(_, field, _) {
            return field
        } catch {
            return "other: \(error)"
        }
    }

    @Test func aValidReplayCaseParses() throws {
        let parsed = try EvalCaseLoader.parseCase(Self.replay, file: "case.yaml")
        #expect(parsed.id == "sample-replay")
        #expect(parsed.kind == .replay)
        #expect(parsed.answers == [EvalAnswer(match: "tier", answer: "Gold.")])
        #expect(parsed.checks == ["true"])
        #expect(parsed.timeoutMinutes == 10)
        #expect(parsed.baselineCostUSD == 1.5)
        #expect(parsed.answer(for: "Which tier name?") == "Gold.")
        #expect(parsed.answer(for: "Which colour?") == nil)
    }

    @Test func validationNamesTheBadField() {
        #expect(field(Self.replay.replacingOccurrences(of: "kind: replay", with: "kind: replays")) == "kind")
        #expect(field(Self.replay.replacingOccurrences(of: "hiddenTests: hidden.patch\n", with: "")) == "hiddenTests")
        #expect(field(Self.replay.replacingOccurrences(of: "match: \"tier\"", with: "match: \"(tier\"")) == "answers[0].match")
        #expect(field(Self.replay.replacingOccurrences(of: "repoCommit: 5d2dc346b8416a5b3d1c0d72a4bab533a95904ac", with: "repoCommit: main")) == "repoCommit")
        #expect(field(Self.replay.replacingOccurrences(of: "timeoutMinutes: 10", with: "timeoutMinutes: 0")) == "timeoutMinutes")
        #expect(field(Self.replay.replacingOccurrences(of: "title: Sample\n", with: "")) == "title")
        #expect(field(Self.replay.replacingOccurrences(of: "id: sample-replay", with: "id: Sample Replay")) == "id")
    }

    @Test func plantedBugPinsNeedAValidRange() {
        let planted = """
        id: planted
        kind: plantedBug
        title: Planted
        repoCommit: 5d2dc346
        request: Review it.
        plantedPatch: planted.patch
        expectedPins:
          - file: a.swift
            lines: [9, 3]
        checks: []
        timeoutMinutes: 5
        baselineCostUSD: 1
        """
        #expect(field(planted) == "expectedPins[0].lines")
        #expect(field(planted.replacingOccurrences(of: "[9, 3]", with: "[3, 9]")) == nil)
        #expect(field(planted.replacingOccurrences(of: "[9, 3]", with: "[3, 9]").replacingOccurrences(of: "plantedPatch: planted.patch\n", with: "")) == "plantedPatch")
    }

    @Test func labelScoresMustFitTheirCriterion() throws {
        let rubric = try EvalCaseLoader.parseRubric("""
        id: r
        target: spec
        criteria:
          - name: scope
            scale: 0-2
            guidance: Stays in scope.
          - name: leak
            scale: pass/fail
            guidance: No code.
        """, file: "rubrics/r.yaml")
        #expect(rubric.criteria.map(\.scale) == [.zeroToTwo, .passFail])
        let label = "id: l\nrubric: r\nsample: A spec.\nscores:\n  - name: scope\n    score: 2\n  - name: leak\n    score: 1\n"
        #expect(try EvalCaseLoader.parseLabel(label, file: "l.yaml", rubrics: ["r": rubric]).scores.count == 2)
        #expect(throws: EvalSuiteError.invalidField(file: "l.yaml", field: "scores[1].score", reason: "must be 0 (fail) or 1 (pass)")) {
            try EvalCaseLoader.parseLabel(label.replacingOccurrences(of: "score: 1", with: "score: 2"), file: "l.yaml", rubrics: ["r": rubric])
        }
        #expect(throws: EvalSuiteError.self) {
            try EvalCaseLoader.parseRubric("id: r\ntarget: code\ncriteria: []\n", file: "r.yaml")
        }
    }

    @Test func aCaseMustMatchItsFolderAndHaveItsPatch() throws {
        let repository = FileManager.default.temporaryDirectory.appending(path: "eval-case-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repository) }
        let folder = repository.appending(path: "evals/cases/other-name")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repository.appending(path: "evals/rubrics"), withIntermediateDirectories: true)
        try Self.replay.write(to: folder.appending(path: "case.yaml"), atomically: true, encoding: .utf8)
        #expect(throws: EvalSuiteError.invalidField(file: "evals/cases/other-name/case.yaml", field: "id", reason: "must match its folder name other-name")) {
            try EvalCaseLoader.load(repository: repository)
        }
        try FileManager.default.moveItem(at: folder, to: repository.appending(path: "evals/cases/sample-replay"))
        #expect(throws: EvalSuiteError.invalidField(file: "evals/cases/sample-replay/case.yaml", field: "hiddenTests", reason: "points at hidden.patch, which doesn’t exist")) {
            try EvalCaseLoader.load(repository: repository)
        }
        try "".write(to: repository.appending(path: "evals/cases/sample-replay/hidden.patch"), atomically: true, encoding: .utf8)
        let suite = try EvalCaseLoader.load(repository: repository)
        #expect(suite.cases.map(\.id) == ["sample-replay"])
        #expect(throws: EvalSuiteError.unknownCase("missing")) { try suite.cases(["missing"]) }
    }

    @Test func theRepositorySuiteHasEveryKindOfCase() throws {
        let suite = try EvalCaseLoader.load(repository: EvalRepo.root)
        let kinds = Dictionary(grouping: suite.cases, by: \.kind).mapValues(\.count)
        #expect((kinds[.replay] ?? 0) >= 8)
        #expect((kinds[.rubric] ?? 0) >= 4)
        #expect((kinds[.plantedBug] ?? 0) >= 8)
        #expect(Set(suite.rubrics.values.map(\.target)) == [.spec, .commanderQuestions])
        #expect(Set(suite.labels.map(\.rubric)) == Set(suite.rubrics.keys))
        for label in suite.labels {
            #expect(Set(label.scores.map(\.name)) == Set(suite.rubrics[label.rubric]?.criteria.map(\.name) ?? []), "\(label.id)")
        }
    }

    @Test func everyRepositoryCaseIsPinnedToARealCommitAndItsPatchesApply() async throws {
        let suite = try EvalCaseLoader.load(repository: EvalRepo.root)
        let git = try await TestRepository.sharedGit()
        let index = FileManager.default.temporaryDirectory.appending(path: "eval-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_INDEX_FILE"] = index.path
        let scratchIndexGit = GitClient(executable: try #require(ToolLocator().locate("git")), runner: CommandRunner(environment: environment))
        for item in suite.cases {
            let exists = try await git.execute(["cat-file", "-e", "\(item.repoCommit)^{commit}"], in: EvalRepo.root)
            #expect(exists.succeeded, "\(item.id) is pinned to \(item.repoCommit), which isn’t in the repository")
            for patch in [item.hiddenTests, item.plantedPatch].compactMap(\.self) {
                let read = try await scratchIndexGit.execute(["read-tree", item.repoCommit], in: EvalRepo.root)
                let check = try await scratchIndexGit.execute(["apply", "--cached", "--check", suite.file(patch, inCase: item.id).path], in: EvalRepo.root)
                #expect(read.succeeded && check.succeeded, "\(item.id)/\(patch) doesn’t apply: \(check.standardError)")
            }
        }
    }

    @MainActor
    @Test func suiteListReadsTheRepositoryEvals() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        let list = try await h.host.perform(EvalCommands.SuiteList(repoPath: EvalRepo.root.path))
        let suite = try EvalCaseLoader.load(repository: EvalRepo.root)
        #expect(list.cases == suite.cases.map(\.summary))
        #expect(list.cases.count >= 20)
        let estimate = try await h.host.perform(EvalCommands.SuiteEstimate(caseIDs: ["replay-task-duration"], repeats: 2, repoPath: EvalRepo.root.path))
        #expect(estimate.estimatedUSD == 2.4)
        #expect(estimate.estimatedMinutes == 90)
        await #expect(throws: CommandFailure.self) {
            try await h.host.perform(EvalCommands.SuiteEstimate(caseIDs: ["nope"], repeats: 1, repoPath: EvalRepo.root.path))
        }
    }
}
