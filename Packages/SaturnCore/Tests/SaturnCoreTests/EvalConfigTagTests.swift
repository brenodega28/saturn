import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct EvalConfigTagTests {
    static let crew = PipelineCrew(checkers: [PipelineChecker(name: "Reviewer", role: "code-reviewer", model: "haiku")])

    func repository() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "eval-tag-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func tag(_ config: ProjectConfig = ProjectConfig(), crew: PipelineCrew = Self.crew, workers: [SpecWorker] = [], repository: URL) -> EvalConfigTag {
        EvalConfigTag.current(crew: crew, workers: workers, config: config, repository: repository, saturnVersion: "1.2.3 (abc1234)")
    }

    @Test func theSameConfigAlwaysGetsTheSameTag() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        let first = tag(repository: repo)
        #expect(first == tag(repository: repo))
        #expect(first.saturnVersion == "1.2.3 (abc1234)")
        #expect(first.promptHash.count == 64)
        #expect(first.promptHash.allSatisfy { $0.isHexDigit })
    }

    @Test func theHashFollowsTheGuidesTheRunReadsButNotTheOrderTheyAreListedIn() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "Use tabs.".write(to: repo.appending(path: "STYLE.md"), atomically: true, encoding: .utf8)
        let style = DocEntry(title: "Style", path: "STYLE.md")
        let tone = DocEntry(title: "Tone", prompt: "Be brief.")
        let base = tag(repository: repo)
        let withGuides = tag(ProjectConfig(docs: DocsIndex(docs: [style, tone])), repository: repo)
        #expect(withGuides.promptHash != base.promptHash)
        #expect(tag(ProjectConfig(docs: DocsIndex(docs: [tone, style])), repository: repo).promptHash == withGuides.promptHash)

        try "Use spaces.".write(to: repo.appending(path: "STYLE.md"), atomically: true, encoding: .utf8)
        #expect(tag(ProjectConfig(docs: DocsIndex(docs: [style, tone])), repository: repo).promptHash != withGuides.promptHash)

        let disabled = DocEntry(title: "Off", prompt: "Ignored.", enabled: false)
        #expect(tag(ProjectConfig(docs: DocsIndex(docs: [style, tone, disabled])), repository: repo).promptHash == tag(ProjectConfig(docs: DocsIndex(docs: [style, tone])), repository: repo).promptHash)
    }

    @Test func modelsNameEachRoleOrCheckerAndTheirModel() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        let config = ProjectConfig(preferences: ProjectPreferences(roleModels: ["builder": "opus"]))
        let models = tag(config, repository: repo).models
        #expect(models["builder"] == "opus")
        #expect(models["Reviewer"] == "haiku")
        #expect(models["pilot"] == config.role(for: .pilot).model)
        #expect(tag(config, repository: repo).promptHash == tag(repository: repo).promptHash, "Models are tagged on their own, so a model change keeps the prompt hash")
    }

    @Test func specWorkersAreTaggedByName() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        let workers = [SpecWorker(role: "builder", name: "Alpha", model: "sonnet"), SpecWorker(role: "builder", name: "Beta")]
        let models = tag(workers: workers, repository: repo).models
        #expect(models["Alpha"] == "sonnet")
        #expect(models["Beta"] == ProjectConfig().role(for: .builder).model)
        #expect(models["builder"] == nil)
    }

    @Test func aTagIsSetOnceAndNeverReplaced() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: FileManager.default.temporaryDirectory)
        let task = try database.insert(Chat(projectId: project.id!, title: "T", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        try database.writer.write { db in
            try db.execute(sql: "INSERT INTO run (id, projectId, taskId, workflow, status, startedAt, title, workflowSnapshot) VALUES (1, ?, ?, 'delivery', 'running', ?, 'T', '')", arguments: [project.id!, task.id!, Date()])
        }
        let first = EvalConfigTag(saturnVersion: "1", promptHash: "aaaa", models: ["builder": "opus"])
        try database.setConfigTag(first, runId: 1)
        try database.setConfigTag(EvalConfigTag(saturnVersion: "2", promptHash: "bbbb", models: [:]), runId: 1)
        #expect(try database.evalTags(runId: 1).configTag == first)
    }

    @Test func approvingASpecStartsARunTaggedWithTheRunningConfig() async throws {
        let (setup, chat, reviews, _) = try await SpecReviewTests().make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let task = try await chat.createRequest("CHAT hi", in: setup.project, kind: .task)
        try await waitUntil { SpecReviewTests().messages(setup, task).contains { $0.kind == .agent } }
        let owner = try #require(try setup.harness.database.chatOwner(taskId: task.id!))
        var request = SpecReviewTests().request
        request.workers = [SpecWorker(role: "builder", name: "Alpha", model: "sonnet"), SpecWorker(role: "builder", name: "Beta", model: "opus")]
        _ = try await setup.driver.receive(.draftSpec(request), from: owner.id!)

        let run = try await chat.approveSpec(taskId: task.id!, in: setup.project)
        let tag = try #require(try setup.harness.database.evalTags(runId: run.id!).configTag)
        #expect(tag.saturnVersion == EvalConfigTag.runningVersion)
        #expect(tag.models["Alpha"] == "sonnet")
        #expect(tag.models["Beta"] == "opus")
        #expect(tag.promptHash.count == 64)
        #expect(try setup.harness.database.evalTags(runId: run.id!).outcome == nil)
        try await setup.engine.cancel(try #require(try setup.harness.database.run(id: run.id!)))
        #expect(try setup.harness.database.evalTags(runId: run.id!).outcome == .closed)
        #expect(try setup.harness.database.evalTags(runId: run.id!).configTag == tag)
    }

    private func waitUntil(timeout: Duration = .seconds(10), _ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while try !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
