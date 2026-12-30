import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct EnvToolsTests {
    static let secret = "tool-secret-8f3a91c2"

    @MainActor struct Fixture {
        let h: DaemonHarness
        let project: Project
        let mainChat: Chat
        let commander: Agent

        var driver: AgentRunDriver { h.host.driver }
        var database: AppDatabase { h.host.database }

        func insertAgent(role: String, name: String, projectId: Int64? = nil, runId: Int64? = nil, taskId: Int64? = nil) throws -> Agent {
            try database.insert(Agent(
                projectId: projectId ?? project.id!, runId: runId, role: role, name: name, status: .idle, taskId: taskId,
                createdAt: .now, updatedAt: .now
            ))
        }

        func notes() throws -> [String] {
            try database.chatMessages(taskId: mainChat.id!).filter { $0.kind == .note }.map(\.text)
        }
    }

    func withFixture(_ body: (Fixture) async throws -> Void) async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        do {
            let project = try h.host.database.openProject(at: h.repo.root)
            try h.host.projectEnvironment.store.set(Self.secret, name: "STRIPE_KEY", projectId: project.id!)
            let mainChat = try h.host.database.ensureMainChat(projectId: project.id!)
            let commander = try h.host.database.insert(Agent(
                projectId: project.id!, role: AgentKind.commander.id, name: "Commander", status: .idle, taskId: mainChat.id,
                createdAt: .now, updatedAt: .now
            ))
            try await body(Fixture(h: h, project: project, mainChat: mainChat, commander: commander))
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    @Test func toolArgumentsDecode() throws {
        #expect(try HandoffTool.listEnvVars.decode(.object([:])) == .envTool(.list))
        #expect(try HandoffTool.requestEnvVar.decode(.object(["name": .string("API_TOKEN"), "reason": .string("Calls the API")]))
            == .envTool(.request(name: "API_TOKEN", reason: "Calls the API")))
        #expect(throws: HandoffError.self) { try HandoffTool.requestEnvVar.decode(.object(["name": .string("API_TOKEN")])) }
        #expect(throws: HandoffError.self) { try HandoffTool.requestEnvVar.decode(.object(["name": .string("1BAD-NAME"), "reason": .string("x")])) }
        #expect(throws: HandoffError.self) { try HandoffTool.requestEnvVar.decode(.object(["reason": .string("x")])) }
        #expect(HandoffTool.envTools == [.listEnvVars, .requestEnvVar])
    }

    @Test func listEnvVarsGivesNamesAndStatesButNeverValues() async throws {
        try await withFixture { f in
            _ = try f.h.host.projectEnvironment.request(projectId: f.project.id!, name: "API_TOKEN", reason: "Calls the API", requestedBy: "Builder 1")
            let reply = try await f.driver.receive(.envTool(.list), from: f.commander.id!)
            #expect(reply == "API_TOKEN: no value, requested\nSTRIPE_KEY: has a value")
            #expect(!reply.contains(Self.secret))
        }
    }

    @Test func requestEnvVarPostsTheCommanderNoteAndTellsClients() async throws {
        try await withFixture { f in
            let client = try await f.h.connectedClient()
            defer { client.stop() }
            var heard: [[EnvVariable]] = []
            client.onEvent = { event in
                if case .envChanged(let projectId, let variables) = event, projectId == f.project.id { heard.append(variables) }
            }
            let pilotChat = try f.database.insert(Chat(projectId: f.project.id!, title: "Task", body: "", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now))
            let pilot = try f.insertAgent(role: AgentKind.pilot.id, name: "Pilot 7", taskId: pilotChat.id)

            let reply = try await f.driver.receive(.envTool(.request(name: "API_TOKEN", reason: "The checks call the staging API")), from: pilot.id!)
            #expect(reply.contains("API_TOKEN"))
            let notes = try f.notes()
            #expect(notes.contains("Needs a value: API_TOKEN — The checks call the staging API (requested by Pilot 7)"), "\(notes)")
            let variable = try #require(try f.h.host.projectEnvironment.list(projectId: f.project.id!).first { $0.name == "API_TOKEN" })
            #expect(variable.requested && !variable.hasValue && variable.requestedBy == "Pilot 7")
            try await waitUntil(timeout: .seconds(10)) { heard.last?.contains { $0.name == "API_TOKEN" && $0.requested } == true }

            let again = try await f.driver.receive(.envTool(.request(name: "STRIPE_KEY", reason: "Rotate it")), from: f.commander.id!)
            #expect(again.contains("already has a value"))
            #expect(!again.contains(Self.secret))
            await #expect(throws: (any Error).self) {
                try await f.driver.receive(.envTool(.request(name: "API_TOKEN", reason: "   ")), from: f.commander.id!)
            }
        }
    }

    @Test func onlyProjectCommandersPilotsAndCrewGetTheTools() async throws {
        try await withFixture { f in
            let pilotChat = try f.database.insert(Chat(projectId: f.project.id!, title: "Task", body: "", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now))
            let pilot = try f.insertAgent(role: AgentKind.pilot.id, name: "Pilot", taskId: pilotChat.id)
            let crew = Agent(projectId: f.project.id!, runId: 42, role: AgentKind.builder.id, name: "Builder", status: .idle, createdAt: .now, updatedAt: .now)
            let checker = Agent(projectId: f.project.id!, runId: 42, role: AgentKind.checker.id, name: "Checker", status: .idle, readOnly: true, createdAt: .now, updatedAt: .now)
            for agent in [f.commander, pilot, crew, checker] {
                #expect(f.driver.tools(for: agent).isSuperset(of: HandoffTool.envTools), "\(agent.name)")
            }

            let global = try f.database.globalProject(home: f.h.repo.root)
            let globalChat = try f.database.ensureMainChat(projectId: global.id!)
            let general = try f.insertAgent(role: AgentKind.general.id, name: "General", projectId: global.id!, taskId: globalChat.id)
            let merger = try f.insertAgent(role: AgentKind.merger.id, name: "Merger")
            let loose = try f.insertAgent(role: AgentKind.builder.id, name: "Loose")
            for agent in [general, merger, loose] {
                #expect(f.driver.tools(for: agent).isDisjoint(with: HandoffTool.envTools), "\(agent.name)")
            }
            await #expect(throws: HandoffError.notAllowed(AgentRunDriver.envToolsRefusal)) {
                try await f.driver.receive(.envTool(.list), from: general.id!)
            }
        }
    }

    @Test func toolResultsReturnedToAgentsAreRedacted() async throws {
        try await withFixture { f in
            try f.database.insert(ChatMessage(projectId: f.project.id!, taskId: f.mainChat.id!, kind: .user, text: "the key is \(Self.secret)", createdAt: .now))
            let reply = try await f.driver.receive(.readChat(ChatReadRequest(requestID: f.mainChat.id!, section: .messages)), from: f.commander.id!)
            #expect(reply.contains("the key is"))
            #expect(!reply.contains(Self.secret))
            #expect(reply.contains("[redacted:STRIPE_KEY]"))
        }
    }
}
