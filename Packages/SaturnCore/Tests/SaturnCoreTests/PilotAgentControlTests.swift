import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct PilotAgentControlTests {
    typealias Setup = WorkflowDriverTests.Setup

    func makeOwner() async throws -> (Setup, AgentSession) {
        let setup = try await WorkflowDriverTests().makeSetup()
        let owner = try #require(try await setup.harness.runtime.spawn(in: setup.project, kind: .pilot, count: 1, git: setup.harness.repo.git).first)
        return (setup, owner)
    }

    func agents(_ setup: Setup) throws -> [Agent] {
        try setup.harness.database.agents(inProject: setup.project.id!)
    }

    @Test func pilotsGetAgentControlAndAWorktreeOnDemandWhileBuildersDoNot() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        let builder = try #require(try await setup.harness.runtime.spawn(in: setup.project, kind: .builder, count: 1, git: setup.harness.repo.git).first)

        #expect(setup.driver.tools(for: owner.agent) == HandoffTool.chatOwnerTools.union([.openWorktree, .readChat]))
        #expect(setup.driver.tools(for: builder.agent).isDisjoint(with: HandoffTool.chatOwnerTools.union([.openWorktree])))
        await #expect(throws: HandoffError.notAllowed("Only a Commander or Pilot can manage agents.")) {
            try await setup.driver.receive(.listAgents, from: builder.id)
        }
    }

    @Test func aPilotSpawnsListsMessagesStopsAndDeletesAgents() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }

        let reply = try await setup.driver.receive(.spawnAgent(AgentSpawnRequest(agent: .builder, task: "Add alpha", name: "Helper", count: 2)), from: owner.id)
        let helpers = try agents(setup).filter { $0.kind == .builder }
        #expect(helpers.map(\.name) == ["Helper 1", "Helper 2"])
        #expect(helpers.allSatisfy { !$0.readOnly && $0.branch != nil && $0.worktreeURL.map { FileManager.default.fileExists(atPath: $0.path) } == true })
        #expect(reply == "Started Helper 1, Helper 2. Each agent’s report arrives as your next message when it finishes its turn. End your turn now.")

        let listing = try await setup.driver.receive(.listAgents, from: owner.id)
        #expect(listing.contains("- \(owner.agent.name) (you): pilot"))
        #expect(listing.contains("- Helper 1: builder"))
        #expect(listing.contains("task: Add alpha"))

        let first = try #require(helpers.first)
        let firstSession = try #require(setup.harness.runtime.session(for: first))
        try await waitUntil { !firstSession.isRunning }
        let launchesBefore = setup.harness.launches().count
        #expect(try await setup.driver.receive(.agentMessage(agent: "helper 1", message: "Also add beta"), from: owner.id) == "Sent to Helper 1.")
        try await waitUntil { setup.harness.launches().count > launchesBefore }
        let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(first.id!), encoding: .utf8)
        #expect(transcript.contains("Message from \(owner.agent.name):\\n\\nAlso add beta"))

        try await waitUntil { !firstSession.isRunning }
        #expect(try await setup.driver.receive(.stopAgent("Helper 1"), from: owner.id) == "Stopping Helper 1.")
        #expect(firstSession.agent.status == .stopped)

        let worktree = try #require(first.worktreeURL)
        let branch = try #require(first.branch)
        #expect(try await setup.driver.receive(.deleteAgent("Helper 1", deleteBranch: true), from: owner.id) == "Deleted Helper 1 and its branch.")
        #expect(try agents(setup).map(\.name).contains("Helper 1") == false)
        #expect(!FileManager.default.fileExists(atPath: worktree.path))
        let branches = try await setup.harness.repo.git.run(["branch", "--list", branch], in: setup.harness.repo.root)
        #expect(branches.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        await #expect(throws: HandoffError.self) {
            try await setup.driver.receive(.deleteAgent(owner.agent.name, deleteBranch: false), from: owner.id)
        }
        await #expect(throws: HandoffError.self) {
            try await setup.driver.receive(.stopAgent("Nobody"), from: owner.id)
        }
    }

    @Test func aPilotSpawnsAgentsWithInstalledSkillsAndUnknownSkillsAreRejected() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        let skill = setup.harness.repo.root.appending(path: ".claude/skills/qa-review")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try "---\nname: qa-review\ndescription: Review like QA\n---\n\nCheck everything.".write(to: skill.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)

        let reply = try await setup.driver.receive(.spawnAgent(AgentSpawnRequest(agent: .checker, task: "CHAT look around", name: "Reviewer", skills: ["qa-review"])), from: owner.id)
        #expect(reply.hasPrefix("Started Reviewer with qa-review."))
        let reviewer = try #require(try agents(setup).first { $0.name == "Reviewer" })
        #expect(reviewer.kind == .checker)
        #expect(reviewer.readOnly && reviewer.worktreePath == nil)
        #expect(reviewer.skills == ["qa-review"])
        #expect(try setup.harness.database.agent(id: reviewer.id!)?.skills == ["qa-review"])
        let prompt = try setup.harness.runtime.turnSetup(for: reviewer).systemPrompt
        #expect(prompt.contains("# Role: Checker"))
        #expect(prompt.contains("# Skills\n\nYour Pilot chose these skills"))
        #expect(prompt.contains("- qa-review"))
        #expect(try setup.harness.runtime.turnSetup(for: owner.agent).systemPrompt.contains("- `qa-review` (project): Review like QA"))

        await #expect(throws: AgentError.unknownSkills(["no-such-skill-zz"])) {
            try await setup.driver.receive(.spawnAgent(AgentSpawnRequest(agent: .builder, task: "x", name: "Ghost", skills: ["no-such-skill-zz"])), from: owner.id)
        }
        #expect(try agents(setup).contains { $0.name == "Ghost" } == false)
        await #expect(throws: AgentError.unknownSkills(["no-such-skill-zz"])) {
            try await setup.driver.receive(.plan(Plan(summary: "s", tasks: [PlanTask(title: "t", skills: ["no-such-skill-zz"])])), from: owner.id)
        }
        await #expect(throws: HandoffError.self) {
            try await setup.driver.receive(.plan(Plan(summary: "s", tasks: [PlanTask(title: "t", agent: .checker)])), from: owner.id)
        }
        #expect(try await setup.driver.receive(.plan(Plan(summary: "s", tasks: [PlanTask(title: "t", skills: ["qa-review"])])), from: owner.id).hasPrefix("Plan received"))
    }

    func userMessages(_ session: AgentSession) -> [String] {
        session.transcript.entries.compactMap { entry -> String? in
            if case .user(let text) = entry.content { return text }
            return nil
        }
    }

    func spawnRunner(_ setup: Setup, from owner: AgentSession, task: String = "CHAT look around") async throws -> AgentSession {
        _ = try await setup.driver.receive(.spawnAgent(AgentSpawnRequest(agent: .builder, task: task, name: "Runner")), from: owner.id)
        let runner = try #require(try agents(setup).first { $0.name == "Runner" })
        return try #require(setup.harness.runtime.session(for: runner))
    }

    @Test func aSpawnedAgentsReportReachesThePilotThatStartedIt() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }

        let runner = try await spawnRunner(setup, from: owner)
        #expect(runner.agent.spawnedById == owner.id)
        #expect(runner.agent.taskId == nil)
        try await waitUntil { userMessages(owner).contains("Report from Runner:\n\nThe repo only has a README.") }
        try await waitUntil { !runner.isRunning && !owner.isRunning }

        let launchesBefore = setup.harness.launches().count
        #expect(try await setup.driver.receive(.result("Ran the suite: 12 passed"), from: runner.id) == "Result recorded. End your turn now.")
        runner.send("CHAT run them again")
        try await waitUntil { userMessages(owner).contains("Report from Runner:\n\nRan the suite: 12 passed") }
        #expect(setup.harness.launches().count > launchesBefore)
    }

    @Test func aReportGoesToTheInboxWhenTheSpawnerIsGone() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }

        let runner = try await spawnRunner(setup, from: owner)
        try await waitUntil { userMessages(owner).contains { $0.hasPrefix("Report from Runner") } }
        try await waitUntil { !runner.isRunning && !owner.isRunning }
        try await setup.harness.runtime.delete(owner, in: setup.project, git: setup.harness.repo.git, deleteBranch: false)

        runner.send("CHAT anything else?")
        let projectId = try #require(setup.project.id)
        try await waitUntil { (try? setup.harness.database.openChatRequests(projectId: projectId))?.contains { $0.agentId == runner.id } == true }
        let item = try #require(try setup.harness.database.openChatRequests(projectId: projectId).first { $0.agentId == runner.id })
        #expect(item.kind == .notice)
        #expect(item.title == "Report from Runner")
        #expect(item.body == "The repo only has a README.")
    }

    @Test func aFailedSpawnedAgentReportsItsFailure() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        try setup.harness.setMode("crash")

        _ = try await spawnRunner(setup, from: owner)
        try await waitUntil { userMessages(owner).contains("Report from Runner:\n\nRunner failed: boom: invalid api key") }
    }

    @Test func aSpawnedAgentCanMessageAndAskOnlyItsSpawner() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        _ = try await setup.harness.runtime.spawn(in: setup.project, kind: .builder, count: 1, git: setup.harness.repo.git, name: "Bystander")

        let runner = try await spawnRunner(setup, from: owner)
        let tools = setup.driver.tools(for: runner.agent)
        #expect(tools.isSuperset(of: [.messageAgent, .askHuman, .submitResult, .readChat]))
        #expect(tools.isDisjoint(with: [.proposeRun, .listAgents, .spawnAgent, .stopAgent, .deleteAgent]))
        try await setup.driver.ensureServer()
        let turn = try setup.harness.runtime.turnSetup(for: runner.agent)
        #expect(turn.systemPrompt.contains("# Reporting back\n\(owner.agent.name) started you."))
        try await waitUntil { userMessages(owner).contains { $0.hasPrefix("Report from Runner") } }
        try await waitUntil { !runner.isRunning && !owner.isRunning }

        #expect(try await setup.driver.receive(.agentMessage(agent: owner.agent.name.lowercased(), message: "Which suite?"), from: runner.id) == "Sent to \(owner.agent.name).")
        try await waitUntil { userMessages(owner).contains("Message from Runner, an agent you started:\n\nWhich suite?") }
        await #expect(throws: HandoffError.notAllowed("You can only message \(owner.agent.name), the agent that started you.")) {
            try await setup.driver.receive(.agentMessage(agent: "Bystander", message: "Hi"), from: runner.id)
        }
        try await waitUntil { !owner.isRunning }

        let reply = try await setup.driver.receive(.question("Should I run the slow tests?"), from: runner.id)
        #expect(reply.hasPrefix("Your question was sent to \(owner.agent.name)"))
        try await waitUntil { userMessages(owner).contains { $0.hasPrefix("A question from Runner") && $0.contains("Should I run the slow tests?") } }
        try await waitUntil { !owner.isRunning }
        let projectId = try #require(setup.project.id)
        #expect(try setup.harness.database.openChatRequests(projectId: projectId).isEmpty)

        let reportsBefore = userMessages(owner).filter { $0.hasPrefix("Report from Runner") }.count
        setup.driver.reportToSpawner(runner)
        #expect(!owner.isRunning && !owner.isQueued && owner.queuedMessages.isEmpty)
        #expect(userMessages(owner).filter { $0.hasPrefix("Report from Runner") }.count == reportsBefore)

        #expect(try await setup.driver.receive(.agentMessage(agent: "Runner", message: "Yes, run them"), from: owner.id) == "Sent to Runner.")
        try await waitUntil { userMessages(runner).contains("Message from \(owner.agent.name):\n\nYes, run them") }
    }

    @Test func readChatListsAgentsTheRequestsPilotSpawned() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let now = Date()
        let task = try setup.harness.database.insert(Chat(
            projectId: setup.project.id!, title: "Run the tests", body: "Please.", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let taskId = try #require(task.id)
        let owner = try setup.harness.runtime.createChatOwner(in: setup.project, taskId: taskId)

        let runner = try await spawnRunner(setup, from: owner)
        #expect(runner.agent.taskId == nil)
        #expect(try setup.harness.database.chatOwner(taskId: taskId)?.id == owner.id)
        #expect(!setup.driver.tools(for: runner.agent).contains(.proposeRun))
        await #expect(throws: HandoffError.notAllowed("Only a chat’s Commander or Pilot can propose runs.")) {
            try await setup.driver.receive(.proposal(RunProposal(workflow: "feature-delivery", title: "x", brief: "y")), from: runner.id)
        }
        try await waitUntil { userMessages(owner).contains { $0.hasPrefix("Report from Runner") } }

        let reader = ChatReader(database: setup.harness.database, paths: setup.harness.runtime.paths)
        let overview = try reader.read(ChatReadRequest(requestID: taskId))
        #expect(overview.contains("Commander: \(ChatReader.describe(owner.agent))"))
        #expect(overview.contains("Spawned agents: \(ChatReader.describe(runner.agent)), spawned by \(owner.agent.name)"))

        let transcript = try reader.read(ChatReadRequest(requestID: taskId, section: .transcript, agent: "runner"))
        #expect(transcript.hasPrefix("Transcript of \(ChatReader.describe(runner.agent)) in request \(taskId), spawned by \(owner.agent.name)"))
        #expect(transcript.contains("The repo only has a README."))
    }

    @Test func workingSessionsAreEveryRunningAgentOnTheRequestExceptTheChatOwner() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        let database = setup.harness.database
        let runtime = setup.harness.runtime
        let now = Date()
        let task = try database.insert(Chat(
            projectId: setup.project.id!, title: "Run the tests", body: "Please.", source: .chat, status: .incoming, createdAt: now, updatedAt: now
        ))
        let owner = try runtime.createChatOwner(in: setup.project, taskId: task.id!)
        let chat = ChatSession(runtime: runtime, engine: setup.engine, driver: setup.driver)
        try setup.harness.setMode("slow")
        #expect(chat.workingSessions(for: task).isEmpty)

        let runner = try await spawnRunner(setup, from: owner)
        let bystander = try #require(try await runtime.spawn(in: setup.project, kind: .builder, count: 1, git: setup.harness.repo.git, name: "Bystander").first)
        bystander.send("CHAT look around")
        owner.send("CHAT keep going")
        try await waitUntil { runner.isRunning && bystander.isRunning && (owner.isRunning || owner.isQueued) }
        #expect(chat.workingSessions(for: task).map(\.id) == [runner.id])

        let run = try database.insert(Run(projectId: setup.project.id!, taskId: task.id!, workflow: "feature-delivery", status: .running, startedAt: now), state: RunEngineState())
        runner.attach(toRun: try #require(run.id))
        #expect(chat.workingSessions(for: task).map(\.id) == [runner.id])

        let builder = try #require(try await runtime.spawn(in: setup.project, kind: .builder, count: 1, git: setup.harness.repo.git, name: "Run Builder").first)
        builder.attach(toRun: try #require(run.id))
        #expect(chat.workingSessions(for: task).map(\.id) == [runner.id])
        builder.send("CHAT build it")
        try await waitUntil { builder.isRunning || builder.isQueued }
        #expect(chat.workingSessions(for: task).map(\.id) == [runner.id, builder.id].sorted())

        runner.stop()
        builder.stop()
        bystander.stop()
        try await waitUntil { !runner.isRunning && !runner.isQueued && !builder.isRunning && !builder.isQueued }
        #expect(chat.workingSessions(for: task).isEmpty)
    }

    @Test func theSpawnedAgentsMigrationAddsTheSpawnerColumn() throws {
        let database = try AppDatabase.inMemory()
        let columns = try database.writer.read { db in try db.columns(in: "agent").map(\.name) }
        #expect(columns.contains("spawnedById"))
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/repo"))
        let owner = try database.insert(Agent(projectId: project.id!, role: "tech-lead", name: "Lead", status: .idle, createdAt: .now, updatedAt: .now))
        let spawned = try database.insert(Agent(projectId: project.id!, role: "claude-code", name: "Runner", status: .idle, spawnedById: owner.id, createdAt: .now, updatedAt: .now))
        #expect(try database.agent(id: spawned.id!)?.spawnedById == owner.id)
    }

    @Test func aPilotOpensItsOwnWorktreeAndContinuesThereWithWriteAccess() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        #expect(owner.agent.readOnly && owner.agent.worktreePath == nil)

        let launchesBefore = setup.harness.launches().count
        let reply = try await setup.driver.receive(.openWorktree, from: owner.id)
        let worktree = try #require(owner.agent.worktreeURL)
        #expect(!owner.agent.readOnly)
        #expect(owner.agent.branch != nil)
        #expect(FileManager.default.fileExists(atPath: worktree.path))
        #expect(reply.hasPrefix("Worktree ready at \(worktree.path)"))
        #expect(!setup.driver.tools(for: owner.agent).contains(.openWorktree))
        #expect(setup.driver.tools(for: owner.agent).isSuperset(of: HandoffTool.chatOwnerTools))

        try await waitUntil { setup.harness.launches().count > launchesBefore }
        let turn = try setup.harness.runtime.turnSetup(for: owner.agent)
        #expect(!turn.readOnly)
        #expect(realPath(of: turn.directory) == realPath(of: worktree))
        await #expect(throws: HandoffError.self) {
            try await setup.driver.receive(.openWorktree, from: owner.id)
        }
    }

    func makeNumberedOwners(_ count: Int) async throws -> (Setup, [AgentSession]) {
        let setup = try await WorkflowDriverTests().makeSetup()
        let owners = try await setup.harness.runtime.spawn(in: setup.project, kind: .pilot, count: count, git: setup.harness.repo.git)
        return (setup, owners)
    }

    @Test func numberedPilotsAreToldTheirKindNameWhileBuildersKeepTheirNumbers() async throws {
        let (setup, owners) = try await makeNumberedOwners(2)
        defer { setup.harness.cleanUp() }
        let owner = try #require(owners.first)
        #expect(owner.agent.name == "Pilot 1")
        let builders = try await setup.harness.runtime.spawn(in: setup.project, kind: .builder, count: 2, git: setup.harness.repo.git)
        let builder = try #require(builders.first)
        #expect(builder.agent.name == "Builder 1")

        let chatOwnerPrompt = try setup.harness.runtime.turnSetup(for: owner.agent).systemPrompt
        #expect(chatOwnerPrompt.contains("You are Pilot, "))
        #expect(!chatOwnerPrompt.contains("Pilot 1"))
        #expect(try setup.harness.runtime.turnSetup(for: builder.agent).systemPrompt.contains("You are Builder 1, "))
    }

    @Test func messagesAndReportsUseThePilotsKindName() async throws {
        let (setup, owners) = try await makeNumberedOwners(2)
        defer { setup.harness.cleanUp() }
        let owner = try #require(owners.first)

        let runner = try await spawnRunner(setup, from: owner)
        try await waitUntil { userMessages(owner).contains("Report from Runner:\n\nThe repo only has a README.") }
        try await waitUntil { !runner.isRunning && !owner.isRunning }
        #expect(try await setup.driver.receive(.agentMessage(agent: "Pilot 1", message: "Which suite?"), from: runner.id) == "Sent to Pilot.")
        try await waitUntil { userMessages(owner).contains("Message from Runner, an agent you started:\n\nWhich suite?") }
        #expect(try await setup.driver.receive(.agentMessage(agent: "Runner", message: "The fast one"), from: owner.id) == "Sent to Runner.")
        try await waitUntil { userMessages(runner).contains("Message from Pilot:\n\nThe fast one") }
    }

    @Test func messageAgentFindsAPilotByKindNameAndRejectsAnAmbiguousOne() async throws {
        let (setup, owners) = try await makeNumberedOwners(3)
        defer { setup.harness.cleanUp() }
        let caller = try #require(owners.first)
        let other = try #require(owners.last)

        await #expect(throws: HandoffError.notAllowed("Several agents are called “Pilot”: Pilot 2, Pilot 3. Use one of those exact names.")) {
            try await setup.driver.receive(.agentMessage(agent: "pilot", message: "Hi"), from: caller.id)
        }
        let listing = try await setup.driver.receive(.listAgents, from: caller.id)
        #expect(listing.contains("- Pilot (Pilot 1) (you): pilot"))
        #expect(listing.contains("- Pilot (Pilot 2): pilot"))
        #expect(listing.contains("- Pilot (Pilot 3): pilot"))

        #expect(try await setup.driver.receive(.agentMessage(agent: "Pilot 3", message: "Hi"), from: caller.id) == "Sent to Pilot.")
        try await waitUntil { userMessages(other).contains("Message from Pilot:\n\nHi") }
        try await waitUntil { !other.isRunning }

        let middle = try #require(setup.harness.runtime.session(for: owners[1].agent))
        try await setup.harness.runtime.delete(middle, in: setup.project, git: setup.harness.repo.git, deleteBranch: false)
        #expect(try await setup.driver.receive(.agentMessage(agent: "Pilot", message: "Again"), from: caller.id) == "Sent to Pilot.")
        try await waitUntil { userMessages(other).contains("Message from Pilot:\n\nAgain") }
    }

    @Test func aReadOnlyPilotIsToldItCanOpenAWorktree() {
        let directory = URL(fileURLWithPath: "/tmp/repo")
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Pilot", directory: directory, canOpenWorktree: true).contains(HandoffTool.openWorktree.qualifiedName))
        #expect(!ClaudeLaunch.readOnlySystemPrompt(agentName: "Reviewer", directory: directory).contains(HandoffTool.openWorktree.qualifiedName))
    }

    @Test func everyBasePromptTellsTheAgentToServeItself() {
        let directory = URL(fileURLWithPath: "/tmp/repo")
        #expect(ClaudeLaunch.systemPrompt(agentName: "Builder", worktree: directory, branch: "crew/builder").contains(ClaudeLaunch.selfServiceRule))
        #expect(ClaudeLaunch.systemPrompt(agentName: "Builder", worktree: directory, branch: nil).contains(ClaudeLaunch.selfServiceRule))
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Pilot", directory: directory, canOpenWorktree: true).contains(ClaudeLaunch.selfServiceRule))
        #expect(ClaudeLaunch.readOnlySystemPrompt(agentName: "Reviewer", directory: directory).contains(ClaudeLaunch.selfServiceRule))
    }

    @Test func buildersCheckersAndPilotsAreToldToServeThemselves() async throws {
        let (setup, owner) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        let builder = try #require(try await setup.harness.runtime.spawn(in: setup.project, kind: .builder, count: 1, git: setup.harness.repo.git).first)
        let checker = try #require(try await setup.harness.runtime.spawn(in: setup.project, kind: .checker, count: 1, git: setup.harness.repo.git).first)
        for agent in [builder.agent, checker.agent, owner.agent] {
            #expect(try setup.harness.runtime.turnSetup(for: agent).systemPrompt.contains(ClaudeLaunch.selfServiceRule), "\(agent.name)")
        }
    }

    @Test func newToolsDecodeTheirArguments() throws {
        #expect(try HandoffTool.listAgents.decode(.object([:])) == .listAgents)
        #expect(try HandoffTool.openWorktree.decode(.object([:])) == .openWorktree)
        #expect(try HandoffTool.stopAgent.decode(.object(["agent": .string("Ada")])) == .stopAgent("Ada"))
        #expect(try HandoffTool.deleteAgent.decode(.object(["agent": .string("Ada")])) == .deleteAgent("Ada", deleteBranch: false))
        #expect(try HandoffTool.deleteAgent.decode(.object(["agent": .string("Ada"), "delete_branch": .bool(true)])) == .deleteAgent("Ada", deleteBranch: true))
        #expect(try HandoffTool.spawnAgent.decode(.object(["agent": .string("builder"), "task": .string("Build it"), "count": .number(0)]))
            == .spawnAgent(AgentSpawnRequest(agent: .builder, task: "Build it", count: 1)))
        #expect(try HandoffTool.spawnAgent.decode(.object(["agent": .string("checker"), "task": .string("Review it"), "skills": .array([.string("qa-review"), .string(" ")])]))
            == .spawnAgent(AgentSpawnRequest(agent: .checker, task: "Review it", skills: ["qa-review"])))
        #expect(throws: HandoffError.missing("task")) {
            try HandoffTool.spawnAgent.decode(.object(["agent": .string("builder"), "task": .string(" ")]))
        }
        #expect(throws: HandoffError.missing("agent")) {
            try HandoffTool.spawnAgent.decode(.object(["role": .string("claude-code"), "task": .string("Build it")]))
        }
        #expect(throws: HandoffError.self) {
            try HandoffTool.spawnAgent.decode(.object(["agent": .string("lead"), "task": .string("Build it")]))
        }
        #expect(throws: HandoffError.missing("agent")) { try HandoffTool.stopAgent.decode(.object([:])) }
    }

    func pilotInRun(withSpecWorkers workers: [SpecWorker]?, workflowSnapshot: String = "") async throws -> (Setup, Int64) {
        let (setup, owner) = try await makeOwner()
        let projectId = try #require(setup.project.id)
        let task = try setup.harness.database.insert(Chat(projectId: projectId, title: "Receipt", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
        let run = try setup.harness.database.insert(Run(projectId: projectId, taskId: try #require(task.id), workflow: "feature-delivery", status: .running, startedAt: .now, workflowSnapshot: workflowSnapshot, baseBranch: "main"), state: RunEngineState())
        let runId = try #require(run.id)
        var agent = owner.agent
        agent.runId = runId
        try setup.harness.database.save(agent)
        if let workers {
            let store = SpecStore(paths: setup.harness.runtime.paths)
            let spec = SpecDocument(title: "Receipt", status: .approved, workers: workers, linkedRuns: [runId])
            try store.write(spec, to: store.draftURL(projectId: projectId, taskId: task.id!))
            try store.save(RunSpecLink(projectId: projectId, taskId: task.id!, path: "spec/receipt.md", branch: RunSpecLink.branch(runId: runId)), runId: runId)
        }
        return (setup, owner.id)
    }

    let twoBuilders = Plan(summary: "s", tasks: [PlanTask(title: "a"), PlanTask(title: "b")])

    @Test func aPlanWithinTheApprovedSpecSaysTheBuildStartsNow() async throws {
        let (setup, owner) = try await pilotInRun(withSpecWorkers: [SpecWorker(role: "builder", name: "Dev 1"), SpecWorker(role: "builder", name: "Dev 2")])
        defer { setup.harness.cleanUp() }
        let reply = try await setup.driver.receive(.plan(twoBuilders), from: owner)
        #expect(reply.hasPrefix("Plan received with 2 tasks. The build starts now."))
        #expect(!reply.contains("reviews"))
    }

    @Test func aPlanBeyondTheApprovedSpecWaitsAndNamesTheExcess() async throws {
        let (setup, owner) = try await pilotInRun(withSpecWorkers: [SpecWorker(role: "builder", name: "Dev 1")])
        defer { setup.harness.cleanUp() }
        let reply = try await setup.driver.receive(.plan(twoBuilders), from: owner)
        #expect(reply.contains("Exceeds the approved spec: 2 builders planned, 1 approved"))
        #expect(reply.contains("waits for the user’s approval"))
    }

    @Test func withoutASpecTheReceiptFollowsApprovePlans() async throws {
        let (setup, owner) = try await pilotInRun(withSpecWorkers: nil)
        defer { setup.harness.cleanUp() }
        #expect(try await setup.driver.receive(.plan(twoBuilders), from: owner).contains("the user reviews it before anyone builds"))
        try ProjectConfigLoader.write(ProjectPreferences(approvePlans: false), repository: setup.project.filesRoot)
        let reply = try await setup.driver.receive(.plan(twoBuilders), from: owner)
        #expect(reply.contains("The build starts now"))
        #expect(!reply.contains("reviews"))
    }

    static let buildCappedAtFour = """
        name: Capped
        steps:
          - id: plan
            type: agent
            agent: lead
            next: build
          - id: build
            type: spawn
            agent: builder
            max_agents: 4
        """

    let sixTasks = Plan(summary: "s", tasks: (1...6).map { PlanTask(id: "t\($0)", title: "Task \($0)") })

    @Test func aPlanWithMoreTasksThanMaxAgentsIsSentBackWhole() async throws {
        let (setup, owner) = try await pilotInRun(withSpecWorkers: nil, workflowSnapshot: Self.buildCappedAtFour)
        defer { setup.harness.cleanUp() }
        do {
            _ = try await setup.driver.receive(.plan(sixTasks), from: owner)
            Issue.record("A 6-task plan under max_agents 4 was accepted")
        } catch let HandoffError.notAllowed(message) {
            #expect(message.contains("6 tasks"))
            #expect(message.contains("at most 4 builders"))
            #expect(message.contains("Merge tasks"))
        }
        let four = Plan(summary: "s", tasks: Array(sixTasks.tasks.prefix(4)))
        #expect(try await setup.driver.receive(.plan(four), from: owner).hasPrefix("Plan received with 4 tasks."))
    }

    @Test func aSpawnStepNeverDropsTasksPastMaxAgents() async throws {
        let (setup, _) = try await makeOwner()
        defer { setup.harness.cleanUp() }
        let now = Date()
        let step = StepContext(
            run: Run(id: 999, projectId: setup.project.id!, taskId: 1, workflow: "w", status: .running, startedAt: now),
            task: Chat(projectId: setup.project.id!, title: "t", body: "", source: .chat, status: .running, createdAt: now, updatedAt: now),
            project: setup.project,
            step: WorkflowStep(id: "build", type: .spawn, agent: .builder, maxAgents: 4),
            kind: .builder, iteration: 1, attempt: 1, runStepID: 1, start: .fresh, inputs: StepInputs(taskTitle: "t", taskBody: "")
        )
        await #expect(throws: WorkflowDriverError.tooManyTasks(tasks: 6, maxAgents: 4)) {
            try await setup.driver.runSpawnStep(SpawnContext(step: step, plan: sixTasks, maxAgents: 4))
        }
        #expect(try agents(setup).filter { $0.planTaskId != nil }.isEmpty)
    }
}
