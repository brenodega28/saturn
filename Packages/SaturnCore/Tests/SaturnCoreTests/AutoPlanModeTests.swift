import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct AutoPlanModeStorageTests {
    static let autoGuide = PlanGuide.draftOnlyWhenAsked + " Auto mode: once the user asked for work, decide per piece of it. Draft a spec with draft_spec (the user approves it) when the work spans more than one area (engine/app/web), changes a daemon protocol, migration or permissions, or touches about 10+ files. Otherwise call create_task with the work inline (title, brief, summary, acceptance_criteria, workers); it runs and merges without the user's approval. Work that splits into several dependent tasks goes in one roadmap spec with `tasks`, so independent tasks run in parallel. Do quick work and simple commands yourself. Before either, say in one line which path you took, e.g. \"Small change, running it in Vibe.\" or \"Medium/large change, drafting a spec.\""

    @Test func autoHasItsWireValueTitleAndPickerLabel() throws {
        #expect(PlanMode.allCases == [.spec, .vibe, .auto])
        #expect(PlanMode.allCases.map(\.rawValue) == ["spec", "vibe", "auto"])
        #expect(PlanMode.allCases.map(\.pickerLabel) == ["Development: Spec", "Development: Vibe", "Development: Auto"])
        let command = try JSONDecoder().decode(ChatCommands.SetPlanOptions.self, from: Data(#"{"chatID": 4, "planMode": "auto"}"#.utf8))
        #expect(command.planMode == .auto && command.grillLevel == nil)
        let json = String(data: try JSONEncoder().encode(command), encoding: .utf8) ?? ""
        #expect(json.contains(#""planMode":"auto""#))
    }

    @Test func theAutoGuideAndSwitchNoteCarryTheRulesAndTheAnnouncement() {
        #expect(PlanGuide.mode(.auto) == Self.autoGuide)
        let text = PlanOptionsNote(mode: .auto).text ?? ""
        #expect(text.hasPrefix("Saturn note (not written by the user): the user switched to Auto mode."))
        #expect(text.contains(Self.autoGuide))
        let chat = Chat(projectId: 1, title: "t", body: "", source: .chat, status: .incoming, planMode: .auto, createdAt: .now, updatedAt: .now)
        #expect(PlanGuide.section(for: chat).contains(Self.autoGuide))
    }

    @Test func aFirstCommanderChatStartsInAutoAndLaterChatsInherit() throws {
        let database = try AppDatabase(DatabaseQueue())
        let project = try database.openProject(at: URL(fileURLWithPath: "/srv/shop"))
        let first = try database.ensureMainChat(projectId: project.id!)
        #expect(first.planMode == .auto && first.effectivePlanMode == .auto)

        try database.setPlanOptions(mode: .spec, grill: nil, chatId: first.id!)
        let second = try database.startNewMainChat(projectId: project.id!)
        #expect(second.planMode == .spec)

        let fresh = try database.openProject(at: URL(fileURLWithPath: "/srv/blog"))
        #expect(try database.startNewMainChat(projectId: fresh.id!).planMode == .auto)
    }

    @Test func aChatAfterANilModeChatStaysOnSpec() throws {
        let database = try AppDatabase(DatabaseQueue())
        let project = try database.openProject(at: URL(fileURLWithPath: "/srv/shop"))
        let old = try database.insert(Chat(projectId: project.id!, title: "Old", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        #expect(old.planMode == nil && old.effectivePlanMode == .spec)

        let next = try database.startNewMainChat(projectId: project.id!)
        #expect(next.planMode == nil && next.effectivePlanMode == .spec)
    }

    @Test func aFirstGeneralChatStartsInAutoAndANewOneInherits() throws {
        let database = try AppDatabase(DatabaseQueue())
        _ = try database.globalProject(home: FileManager.default.temporaryDirectory.appending(path: "home-\(UUID().uuidString)"))
        let general = try database.generalChat()
        #expect(general.planMode == .auto)
        try database.setPlanOptions(mode: .vibe, grill: nil, chatId: general.id!)

        let next = try database.startNewMainChat(projectId: try database.globalProject().id!, reusingEmpty: false)
        #expect(next.id != general.id && next.planMode == .vibe)
    }

    @Test func theSSHRefusalPointsAutoAtDraftSpec() {
        #expect(AgentRunDriver.vibeOnSSHHost(.auto).contains("Auto mode can’t run inline tasks on SSH hosts yet"))
        #expect(AgentRunDriver.vibeOnSSHHost(.auto).contains(HandoffTool.draftSpec.qualifiedName))
        #expect(AgentRunDriver.vibeOnSSHHost(.vibe) == "Vibe mode can’t create tasks on SSH hosts yet. Switch this chat to Spec mode for that project.")
    }

    @Test func theTaskToolDescriptionsMentionAutoMode() {
        #expect(HandoffTool.createTask.description.contains("Auto mode: inline fields take the Vibe path"))
        #expect(HandoffTool.draftSpec.description.contains("In Auto mode, once asked, draft a spec when"))
    }

    @Test func theRuleGatesEveryCommanderGeneralAndModeText() {
        let rule = PlanGuide.draftOnlyWhenAsked
        #expect(rule.contains("Do you want me to create a spec?") && PlanGuide.askToCreateSpec == "Do you want me to create a spec?")
        for mode in PlanMode.allCases { #expect(PlanGuide.mode(mode).contains(rule)) }
        for prompt in [AgentKind.commanderRolePrompt, AgentKind.commanderPrompt, General.prompt, ClaudeLaunch.delegateRule] {
            #expect(prompt.contains(rule))
        }
        #expect(!HandoffTool.draftSpec.description.contains("for any non-trivial request"))
        #expect(!HandoffTool.createTask.description.contains("for any non-trivial request"))
        #expect(HandoffTool.draftSpec.description.contains("only when the user asked for work"))
        #expect(HandoffTool.createTask.description.contains("only when the user asked for work"))
    }

    @Test func thePilotPromptKeepsItsOriginalSpecLead() {
        let prompt = AgentKind.pilot.builtInRole.prompt
        #expect(prompt == AgentKind.chatOwnerPrompt)
        #expect(prompt.contains("For any request that takes more than one small change, draft a spec with draft_spec before you propose a run:"))
        #expect(!prompt.contains(PlanGuide.draftOnlyWhenAsked))
    }
}

@MainActor
@Suite(.serialized) struct AutoPlanModeChatTests {
    typealias Setup = RunDriverTests.Setup
    let base = MainChatTaskTests()
    let general = GeneralTests()

    func inline(_ title: String) -> SpecDraftRequest {
        var request = base.spec(title, draftId: nil)
        request.brief = "Adds two text files."
        return request
    }

    @Test func aFreshCommanderChatIsAutoAndItsLaunchCarriesTheAutoGuide() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await base.mainChat(setup, chat)

        #expect(try setup.harness.database.task(id: main.id!)?.planMode == .auto)
        let launch = try #require(setup.harness.launches().last)
        #expect(launch.contains("# Planning") && launch.contains(AutoPlanModeStorageTests.autoGuide))
    }

    @Test func switchingToAutoNotesTheOwnerWithTheAutoGuide() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        try chat.setPlanOptions(mode: .spec, grill: nil, for: main)
        try chat.setPlanOptions(mode: .auto, grill: nil, for: try #require(try setup.harness.database.task(id: main.id!)))

        try await chat.send("Go", to: try #require(try setup.harness.database.task(id: main.id!)), in: setup.project)
        try await waitUntil { base.sent(setup, to: owner).contains { $0.contains("Go") } }
        let prompt = try #require(base.sent(setup, to: owner).last { $0.contains("Go") })
        #expect(prompt.contains("the user switched to Auto mode.") && prompt.contains(AutoPlanModeStorageTests.autoGuide))
    }

    @Test func anInlineCreateTaskInAutoStartsAnAutoMergeTaskWithApprovedWorkers() async throws {
        let (setup, chat, reviews, lavish) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let database = setup.harness.database
        let lavishCalls = lavish.invocations.count

        let reply = try await setup.driver.receive(.createTask(draftId: nil, inline: inline("Auto alpha")), from: owner.id!)

        let task = try #require(try database.tasks(parentChatId: main.id!).first)
        #expect(reply.contains("Created task \(task.id!) “Auto alpha”"))
        #expect(task.autoMerge && task.isTask)
        let document = try #require(try SpecStore(paths: setup.harness.runtime.paths, database: database).draft(projectId: task.projectId, taskId: task.id!))
        #expect([.approved, .inProgress].contains(document.status) && document.workers.count == 2)
        #expect(try !database.chatMessages(taskId: main.id!).contains { $0.kind == .specDraft })
        #expect(lavish.invocations.count == lavishCalls)
        let run = try #require(try database.runs(taskId: task.id!).first)
        #expect(run.isActive)
        try await setup.engine.cancel(run)
    }

    @Test func aDraftedSpecInAutoNeedsApprovalAndCreatesANormalTask() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        let database = setup.harness.database

        _ = try await setup.driver.receive(.draftSpec(base.spec("Auto spec", draftId: "big")), from: owner.id!)
        #expect(try database.chatMessages(taskId: main.id!).contains { $0.kind == .specDraft })
        await #expect(throws: HandoffError.self) {
            _ = try await setup.driver.receive(.createTask(draftId: "big"), from: owner.id!)
        }
        #expect(try database.tasks(parentChatId: main.id!).isEmpty)

        let task = try await chat.approveMainChatSpec(chatId: main.id!, draftId: "big", in: setup.project)

        #expect(!task.autoMerge && task.title == "Auto spec")
        if let run = try database.runs(taskId: task.id!).first { try await setup.engine.cancel(run) }
    }

    @Test func vibeStillRefusesDraftSpecWhileSpecRefusesInlineTasks() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await base.mainChat(setup, chat)
        try chat.setPlanOptions(mode: .vibe, grill: nil, for: main)
        await #expect(throws: HandoffError.notAllowed(AgentRunDriver.draftInVibeMode)) {
            _ = try await setup.driver.receive(.draftSpec(base.spec("Drafted", draftId: "a")), from: owner.id!)
        }
        try chat.setPlanOptions(mode: .spec, grill: nil, for: try #require(try setup.harness.database.task(id: main.id!)))
        await #expect(throws: HandoffError.notAllowed(AgentRunDriver.inlineInSpecMode)) {
            _ = try await setup.driver.receive(.createTask(draftId: nil, inline: inline("Inline")), from: owner.id!)
        }
    }

    @Test func theGeneralInAutoPointsSSHProjectsAtDraftSpec() async throws {
        let (setup, chat, reviews, _) = try await base.make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner, _) = try await general.generalChat(setup, chat)
        #expect(try setup.harness.database.task(id: main.id!)?.planMode == .auto)
        let remote = FakeRemoteRouting()
        setup.driver.remoteTasks = remote
        var request = inline("Far work")
        request.project = "far@box"

        let refusal = await general.refusal(setup, .createTask(draftId: nil, inline: request), from: owner)

        #expect(refusal.contains(AgentRunDriver.vibeOnSSHHost(.auto)))
        #expect(try setup.harness.database.tasks(parentChatId: main.id!).isEmpty)
        _ = remote
    }
}

@MainActor
@Suite(.serialized) struct AutoPlanModeDaemonTests {
    @Test func daemonChatsStartInAutoInheritAndSaveAutoThroughSetPlanOptions() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        let project = try await h.host.perform(ProjectCommands.Open(path: h.repo.root.path))

        let main = try await h.host.perform(ChatCommands.MainChat(projectID: project.id!))
        let general = try await h.host.perform(ChatCommands.GeneralChat())
        #expect(main.planMode == .auto && general.planMode == .auto)

        _ = try await h.host.perform(ChatCommands.SetPlanOptions(chatID: main.id!, planMode: .vibe))
        try h.host.database.insert(ChatMessage(projectId: project.id!, taskId: main.id!, kind: .user, text: "hi", createdAt: .now))
        let next = try await h.host.perform(ChatCommands.NewMainChat(projectID: project.id!))
        #expect(next.id != main.id && next.planMode == .vibe)

        _ = try await h.host.perform(ChatCommands.SetPlanOptions(chatID: next.id!, planMode: .auto))
        #expect(try h.host.database.task(id: next.id!)?.planMode == .auto)
    }
}

@MainActor
final class FakeRemoteRouting: RemoteTaskRouting {
    let project = Project(id: 999, name: "far", path: "/srv/far", host: "box", isOpen: true, createdAt: .now, lastOpenedAt: .now)

    func remoteTaskLines(originChatId: Int64) async -> [String] { [] }
    func messageRemoteTask(_ taskId: Int64, daemon: DaemonID, originChatId: Int64, message: String) async throws -> String { "" }
    func remoteTarget(_ reference: String?, local: [Project]) throws -> Project? { reference == "far@box" ? project : nil }
    func remoteProjectListings() -> [ProjectListing] { [ProjectListing(project)] }
    func createTask(
        spec markdown: String, workers: [SpecWorker]?, projectId: Int64, projectName: String, destination: String, originChat: Chat
    ) async throws -> RemoteTaskRef {
        throw HandoffError.notAllowed("not used")
    }
}
