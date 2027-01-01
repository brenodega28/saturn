import Foundation
import Testing
@testable import SaturnCore

@MainActor @Suite struct RemoteEvidenceTests {
    struct Setup {
        let harness: AgentHarness
        let host: FakeSSHHost
        let destination: String
        let agent: Agent
        let runID: Int64
        let worktree: URL

        @MainActor static func make() async throws -> Setup {
            let harness = try await AgentHarness.make()
            let host = try FakeSSHHost()
            let destination = "evidence-\(UUID().uuidString.lowercased())"
            SSHClient.executableOverrides.withLock { $0[destination] = host.executable }
            let worktree = host.home.appending(path: "shop/.crew/bo")
            try FileManager.default.createDirectory(at: worktree.appending(path: "shots"), withIntermediateDirectories: true)
            try "proof".write(to: worktree.appending(path: "shots/a.log"), atomically: true, encoding: .utf8)
            try "secret".write(to: host.home.appending(path: "private.txt"), atomically: true, encoding: .utf8)
            let project = try harness.database.openRemoteProject(path: host.home.appending(path: "shop").path, host: destination)
            let projectID = try #require(project.id)
            let agent = try harness.database.insert(Agent(
                projectId: projectID, role: "builder", name: "Bo", worktreePath: worktree.path, status: .idle,
                model: "opus", task: "", createdAt: .now, updatedAt: .now
            ))
            let task = try harness.database.insert(Chat(
                projectId: projectID, title: "Evidence", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now
            ))
            let run = try harness.database.insert(Run(
                projectId: projectID, taskId: #require(task.id), status: .running, startedAt: .now, title: task.title
            ), state: RunEngineState())
            return Setup(harness: harness, host: host, destination: destination, agent: agent, runID: try #require(run.id), worktree: worktree)
        }

        func link(_ path: String, to target: String) throws {
            try FileManager.default.createSymbolicLink(atPath: worktree.appending(path: path).path, withDestinationPath: target)
        }

        @MainActor func attach(_ file: String) async throws -> String {
            let draft = EvidenceDraft(kind: .log, file: file, title: "Log")
            return try await AgentRunDriver(runtime: harness.runtime).attachEvidence(draft, runId: runID, agent: agent)
        }

        @MainActor var attached: [String] {
            get throws { try harness.database.evidence(runId: runID).map { try String(contentsOfFile: $0.file, encoding: .utf8) } }
        }

        @MainActor func remove() {
            SSHClient.executableOverrides.withLock { $0[destination] = nil }
            host.remove()
            harness.cleanUp()
        }
    }

    @Test func attachesFilesAndLinksThatStayInside() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        try setup.link("latest.log", to: "shots/a.log")
        for file in ["shots/a.log", "latest.log", "shots/../shots/a.log", setup.worktree.path + "/shots/a.log"] { _ = try await setup.attach(file) }
        #expect(try setup.attached == ["proof", "proof", "proof", "proof"])
    }

    @Test func refusesLinksThatLeaveTheWorktree() async throws {
        let setup = try await Setup.make()
        defer { setup.remove() }
        let home = setup.host.home.path
        try setup.link("direct.txt", to: home + "/private.txt")
        try setup.link("relative.txt", to: "../../../private.txt")
        try setup.link("chained.txt", to: "direct.txt")
        try setup.link("folder", to: home)
        try setup.link("loop", to: "loop")
        try FileManager.default.createDirectory(at: setup.worktree.appending(path: "odd\n"), withIntermediateDirectories: true)
        try setup.link("odd", to: home)
        try setup.link("via", to: "odd\n")
        try "inside".write(to: setup.worktree.appending(path: "odd\n/private.txt"), atomically: true, encoding: .utf8)
        for file in ["direct.txt", "direct.txt/", "relative.txt", "chained.txt", "folder/private.txt", "folder/../private.txt", "odd/private.txt", "odd\n/private.txt", "../../../private.txt", home + "/private.txt", "loop", "missing.txt", "nowhere/a.txt"] {
            await #expect(throws: HandoffError.self, "\(file)") { try await setup.attach(file) }
        }
        #expect(try setup.attached.isEmpty)
        _ = try await setup.attach("via/private.txt")
        #expect(try setup.attached == ["inside"])
    }
}
