import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct RerunOnboardingTests {
    func withHarness(_ body: (DaemonHarness) async throws -> Void) async throws {
        let h = try await DaemonHarness.make()
        do {
            try await body(h)
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    func makeChat(_ h: DaemonHarness, in project: Project? = nil) throws -> (Project, Chat) {
        let project = try project ?? h.host.database.openProject(at: h.repo.root)
        let now = Date()
        let chat = try h.host.database.insert(Chat(
            projectId: project.id!, title: "Normal chat", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        return (project, chat)
    }

    func snapshot(_ root: URL) -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            let path = String(url.path.dropFirst(root.path.count))
            guard !path.hasPrefix("/.git/"), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            files[path] = try? Data(contentsOf: url)
        }
        return files
    }

    func onboardingPrompt(_ h: DaemonHarness, owner: Agent) throws -> Bool {
        try h.host.runtime.turnSetup(for: owner).systemPrompt.contains("# Onboarding this project")
    }

    @Test func rerunningOnboardingRunsTheSetupFlipsTheChatAndRestartsThePilot() async throws {
        try await withHarness { h in
            let (project, chat) = try makeChat(h)
            let settings = ProjectSettings(maxConcurrentAgents: 9)
            try h.host.database.updateSettings(settings, forProject: project.id!)
            try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "hello"))
            let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
            #expect(!h.host.chatSession.driver.tools(for: owner).contains(.proposeSetup))
            #expect(try !onboardingPrompt(h, owner: owner))

            let onboarding = try await h.host.perform(ChatCommands.RerunOnboarding(chatID: chat.id!))

            #expect(onboarding.id == chat.id && onboarding.isOnboarding)
            #expect(try h.host.database.task(id: chat.id!)?.isOnboarding == true)
            let saturn = ProjectConfig.directory(in: h.repo.root)
            #expect(!FileManager.default.fileExists(atPath: saturn.appending(path: "workflows").path))
            #expect(FileManager.default.fileExists(atPath: PermissionsConfig.file(in: h.repo.root).path))
            #expect(FileManager.default.fileExists(atPath: saturn.appending(path: ".gitignore").path))
            #expect(FileManager.default.fileExists(atPath: h.repo.root.appending(path: "AGENTS.md").path))
            #expect(try h.host.database.project(id: project.id!)?.settings.maxConcurrentAgents == 4)

            let messages = try h.host.database.chatMessages(taskId: chat.id!)
            let note = try #require(messages.last { $0.kind == .note })
            #expect(note.text.hasPrefix("Onboarding restarted"))
            #expect(note.text.contains("Saturn's scan of this project"))
            #expect(messages.filter { $0.kind == .user }.map(\.text) == ["hello"])

            let current = try #require(try h.host.database.chatOwner(taskId: chat.id!))
            #expect(h.host.chatSession.driver.tools(for: current).contains(.proposeSetup))
            #expect(try onboardingPrompt(h, owner: current))
            let transcript = h.host.runtime.paths.transcript(current.id!)
            try await waitUntil(timeout: .seconds(20)) {
                ((try? String(contentsOf: transcript, encoding: .utf8)) ?? "").contains("the user restarted onboarding with /onboarding")
            }
            #expect(current.id == owner.id)
            let resumed = try h.host.database.agent(id: owner.id!)?.sessionId
            #expect(resumed != nil && resumed == owner.sessionId)
        }
    }

    @Test func aProjectAlreadyAtTheBundledOnboardingVersionStillReruns() async throws {
        try await withHarness { h in
            let (_, chat) = try makeChat(h)
            try FileManager.default.createDirectory(at: ProjectConfig.directory(in: h.repo.root), withIntermediateDirectories: true)
            try "version: \(OnboardingDefinition.bundled.version)\ncompleted_at: 2026-11-01T10:00:00Z\n"
                .write(to: OnboardingRecord.file(in: h.repo.root), atomically: true, encoding: .utf8)
            #expect(!OnboardingDefinition.bundled.needsOnboarding(repository: h.repo.root))

            let onboarding = try await h.host.perform(ChatCommands.RerunOnboarding(chatID: chat.id!))

            #expect(onboarding.isOnboarding)
            let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
            #expect(h.host.chatSession.driver.tools(for: owner).contains(.proposeSetup))
        }
    }

    @Test func aRemoteProjectIsRefusedWithoutChanges() async throws {
        try await withHarness { h in
            let remote = try h.host.database.openRemoteProject(path: h.repo.root.path, host: "build-box")
            let (_, chat) = try makeChat(h, in: remote)
            let before = snapshot(h.repo.root)

            await #expect(throws: (any Error).self) { try await h.host.perform(ChatCommands.RerunOnboarding(chatID: chat.id!)) }

            #expect(snapshot(h.repo.root) == before)
            #expect(try h.host.database.task(id: chat.id!)?.isOnboarding == false)
            #expect(try h.host.database.chatMessages(taskId: chat.id!).isEmpty)
            #expect(try h.host.database.chatOwner(taskId: chat.id!) == nil)
        }
    }

    @Test func theGlobalProjectRefusesOnboardingAndRerunWithoutCreatingChats() async throws {
        try await withHarness { h in
            let global = try h.host.database.globalProject()
            let general = try h.host.database.generalChat()
            let chatsBefore = try await h.host.database.writer.read { try Chat.fetchCount($0) }

            for call in [
                { _ = try await h.host.perform(ChatCommands.OpenOnboarding(projectID: global.id!)) },
                { _ = try await h.host.perform(ChatCommands.RerunOnboarding(chatID: general.id!)) },
            ] {
                do {
                    try await call()
                    Issue.record("Onboarding the global project should fail")
                } catch {
                    #expect(error.localizedDescription.contains(ChatSessionError.globalOnboarding.errorDescription!))
                }
            }

            let chatsAfter = try await h.host.database.writer.read { try Chat.fetchCount($0) }
            #expect(chatsAfter == chatsBefore)
            #expect(try h.host.database.task(id: general.id!)?.isOnboarding == false)
            #expect(try h.host.database.chatMessages(taskId: general.id!).isEmpty)
        }
    }

    @Test func aFlaggedGlobalChatGetsNoOnboardingInstructionsOrProposeSetup() async throws {
        try await withHarness { h in
            let general = try h.host.database.generalChat()
            try await h.host.database.writer.write { db in
                try db.execute(sql: "UPDATE task SET isOnboarding = 1 WHERE id = ?", arguments: [general.id!])
            }
            try await h.host.perform(ChatCommands.Send(chatID: general.id!, text: "hello"))
            let owner = try #require(try h.host.database.chatOwner(taskId: general.id!))

            #expect(try h.host.database.task(id: general.id!)?.isOnboarding == true)
            #expect(!h.host.chatSession.driver.tools(for: owner).contains(.proposeSetup))
            #expect(try !onboardingPrompt(h, owner: owner))
        }
    }

    @Test func startingUpClearsAStaleOnboardingFlagOnTheGlobalChat() throws {
        let database = try AppDatabase.inMemory()
        let general = try database.generalChat()
        let global = try database.globalProject()
        try database.writer.write { db in
            try db.execute(sql: "UPDATE task SET isOnboarding = 1, title = ? WHERE id = ?", arguments: ["Set up \(global.name)", general.id!])
        }

        try database.globalProject()

        let cleared = try #require(try database.task(id: general.id!))
        #expect(!cleared.isOnboarding)
        #expect(cleared.title == AgentKind.general.name)
    }

    @Test func aChatWithAnActiveRunIsRefusedWithoutChanges() async throws {
        try await withHarness { h in
            let (project, chat) = try makeChat(h)
            try await h.host.database.writer.write { db in
                var run = Run(projectId: project.id!, taskId: chat.id!, workflow: "feature-delivery", status: .running, startedAt: .now)
                try run.insert(db)
            }
            let settings = try #require(try h.host.database.project(id: project.id!)?.settings)
            let before = snapshot(h.repo.root)

            do {
                _ = try await h.host.perform(ChatCommands.RerunOnboarding(chatID: chat.id!))
                Issue.record("Rerunning onboarding during a run should fail")
            } catch {
                #expect(error.localizedDescription.contains(ChatSessionError.onboardingDuringRun.errorDescription!))
            }

            #expect(snapshot(h.repo.root) == before)
            #expect(try h.host.database.project(id: project.id!)?.settings == settings)
            #expect(try h.host.database.task(id: chat.id!)?.isOnboarding == false)
            #expect(try h.host.database.chatMessages(taskId: chat.id!).isEmpty)
        }
    }

    @Test func theSharedSetupWritesTheConfigAndReturnsTheSettingsWithoutSavingThem() async throws {
        try await withHarness { h in
            let project = try h.host.database.openProject(at: h.repo.root)
            #expect(!ProjectConfigLoader.hasConfig(repository: h.repo.root))

            let (scan, settings) = try await ProjectSetup.run(for: project, git: h.repo.git)

            #expect(ProjectConfigLoader.hasConfig(repository: h.repo.root))
            #expect(!FileManager.default.fileExists(atPath: ProjectConfig.directory(in: h.repo.root).appending(path: "workflows").path))
            #expect(scan.baseBranch != nil)
            #expect(settings.maxConcurrentAgents == 4)
            #expect(try h.host.database.project(id: project.id!)?.settings == project.settings)
        }
    }
}
