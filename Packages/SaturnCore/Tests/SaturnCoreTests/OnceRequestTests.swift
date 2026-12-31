import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct OnceRequestTests {
    final class Hosts: AppToolHost, ProjectManagementHost {
        var calls: [String] = []
        var failure: HandoffError?

        func record(_ call: String) throws {
            calls.append(call)
            if let failure { throw failure }
        }

        func instance(_ projectId: Int64, _ name: String, _ state: AppInstanceState) -> AppInstance {
            AppInstance(projectId: projectId, name: name, command: "serve", directory: "/tmp/api", state: state, startedAt: .now)
        }

        func listApps(projectId: Int64) -> [AppInstance] { [] }

        func appLogs(projectId: Int64, name: String, limit: Int?) throws -> [AppLogLine] { [] }

        func startApp(projectId: Int64, name: String, command: String?, directory: String?, port: Int?) async throws -> AppInstance {
            try record("start \(name) \(command ?? "-") \(directory ?? "-") \(port.map(String.init) ?? "-")")
            return instance(projectId, name, .running)
        }

        func stopApp(projectId: Int64, name: String) async throws -> AppInstance {
            try record("stop \(name)")
            return instance(projectId, name, .stopped)
        }

        func performProjectAction(_ action: ProjectAction, on project: Project?) async throws -> String {
            try record("\(project?.name ?? "no project")")
            return "Did it."
        }
    }

    struct AskingChat {
        let harness: DaemonHarness
        let hosts: Hosts
        let agent: Agent
        let project: Project

        @MainActor var driver: AgentRunDriver { harness.host.driver }
        @MainActor var sent: [String] { AppToolsTests().sent(harness, to: agent.id!) }

        @MainActor func ask(_ call: HandoffMessage) async throws -> PermissionRequest {
            let reply = try await driver.receive(call, from: agent.id!)
            let request = try #require(try requests().last)
            #expect(reply == "Saturn asked the user: \(request.request) Nothing happens until they answer. End your turn now; Saturn messages you with the result or the denial.")
            return request
        }

        @MainActor func requests() throws -> [PermissionRequest] {
            try harness.host.database.writer.read { db in try PermissionRequest.order(Column("id")).fetchAll(db) }
        }

        @MainActor func answer(_ request: PermissionRequest, _ decision: PermissionDecision, expecting reply: String) async throws {
            let calls = hosts.calls
            try harness.host.runtime.answerPermission(requestId: request.id!, decision: decision)
            #expect(hosts.calls == calls)
            try await waitUntil(timeout: .seconds(20)) { sent.contains(reply) }
            #expect(sent.filter { $0 == reply }.count == 1)
        }
    }

    enum Owner { case general, commander }

    func withChat(_ owner: Owner, _ body: (AskingChat) async throws -> Void) async throws {
        try await AppToolsTests().withHarness { h in
            let project = try h.host.database.openProject(at: h.repo.root)
            let agent = switch owner {
            case .general: try await ProjectManagementToolsTests().general(h)
            case .commander: try await ProjectManagementToolsTests().commander(h).0
            }
            let hosts = Hosts()
            h.host.driver.appHost = hosts
            h.host.driver.projectHost = hosts
            try await body(AskingChat(harness: h, hosts: hosts, agent: agent, project: project))
        }
    }

    let start = HandoffMessage.appTool(.start(name: "web", command: "serve", directory: "site", port: 4000, project: nil))
    let stop = HandoffMessage.appTool(.stop(name: "web", project: nil))
    let rename = HandoffMessage.manageProject(.rename(project: nil, name: "renamed"))

    @Test func anAllowedCallRunsOnceAndRepliesInItsOwnWords() async throws {
        try await withChat(.commander) { chat in
            try await chat.answer(try await chat.ask(start), .allow, expecting: "The user allowed it. “web” is running: `serve` in /tmp/api. Check it with list_apps or app_logs.")
            #expect(chat.hosts.calls == ["start web serve site 4000"])
            try await chat.answer(try await chat.ask(stop), .allow, expecting: "The user allowed it. “web” is stopped: `serve` in /tmp/api.")
            #expect(chat.hosts.calls == ["start web serve site 4000", "stop web"])

            let request = try await chat.ask(rename)
            try await chat.answer(request, .allow, expecting: "Did it.")
            #expect(chat.hosts.calls.dropFirst(2) == [chat.project.name])

            try chat.harness.host.runtime.answerPermission(requestId: request.id!, decision: .allow)
            chat.driver.onceAnswered(request, decision: .allow)
            try await waitUntil(timeout: .seconds(20)) { chat.sent.contains(restarted(request)) }
            #expect(chat.hosts.calls.count == 3)
        }
    }

    @Test func aDeniedCallRunsNothing() async throws {
        try await withChat(.commander) { chat in
            let app = try await chat.ask(start)
            try await chat.answer(app, .deny, expecting: deniedApp(app))
            let project = try await chat.ask(rename)
            try await chat.answer(project, .deny, expecting: deniedProject(project))
            #expect(chat.hosts.calls.isEmpty)
        }
    }

    @Test func aRestartBetweenAskingAndAnsweringLosesTheCall() async throws {
        try await withChat(.commander) { chat in
            let runtime = chat.harness.host.runtime
            for decision in [PermissionDecision.allow, .deny] {
                let app = try runtime.requestOnce(.runApps, text: "Start \(decision).", agent: chat.agent)
                try await chat.answer(app, decision, expecting: decision == .allow ? restarted(app) : deniedApp(app))
                let project = try runtime.requestOnce(.manageProjects, text: "Rename \(decision).", agent: chat.agent)
                try await chat.answer(project, decision, expecting: decision == .allow ? restarted(project) : deniedProject(project))
            }
            #expect(chat.hosts.calls.isEmpty)
        }
    }

    @Test func aFailureIsReportedWithItsReason() async throws {
        try await withChat(.commander) { chat in
            for (call, reason) in [(start, "The port is taken."), (rename, "The name is taken.")] {
                chat.hosts.failure = .notAllowed(reason)
                try await chat.answer(try await chat.ask(call), .allow, expecting: "The user allowed it, but it failed: \(reason) Nothing else changed.")
            }
            #expect(chat.hosts.calls.count == 2)
        }
    }

    @Test func aHostThatIsGoneIsNotReportedAsAFailure() async throws {
        try await withChat(.commander) { chat in
            let app = try await chat.ask(start)
            let project = try await chat.ask(rename)
            chat.driver.appHost = nil
            chat.driver.projectHost = nil
            try await chat.answer(app, .allow, expecting: "The user allowed it, but Saturn can’t run apps here. Nothing changed.")
            try await chat.answer(project, .allow, expecting: "The user allowed it, but Saturn can’t manage projects here. Nothing changed.")
        }
    }

    @Test func theProjectIsReadAgainWhenTheUserAnswers() async throws {
        try await withChat(.general) { chat in
            let database = chat.harness.host.database
            let forget = HandoffMessage.manageProject(.forget(project: chat.project.name))
            let first = try await chat.ask(forget)
            try await database.writer.write { db in
                var project = try #require(try Project.fetchOne(db, key: chat.project.id!))
                project.name = "new name"
                try project.update(db)
            }
            try await chat.answer(first, .allow, expecting: "Did it.")
            #expect(chat.hosts.calls == ["new name"])

            let second = try await chat.ask(.manageProject(.forget(project: String(chat.project.id!))))
            _ = try await database.writer.write { db in try Project.deleteOne(db, key: chat.project.id!) }
            try await chat.answer(second, .allow, expecting: "The user allowed it, but it failed: That project no longer exists in Saturn. Nothing else changed.")
            #expect(chat.hosts.calls == ["new name"])
        }
    }

    @Test func otherCapabilitiesAreIgnored() async throws {
        try await withChat(.commander) { chat in
            var request = try chat.harness.host.runtime.requestOnce(.runApps, text: "Start it.", agent: chat.agent)
            let before = chat.sent
            for capability in PermissionCapability.configurable {
                request.capability = capability
                chat.driver.onceAnswered(request, decision: .allow)
                chat.driver.onceAnswered(request, decision: .deny)
            }
            #expect(chat.sent == before)
            #expect(chat.hosts.calls.isEmpty)
        }
    }

    func restarted(_ request: PermissionRequest) -> String {
        "The user allowed “\(request.request)”, but Saturn restarted since you asked and no longer has the request. Nothing changed; call the tool again if it’s still needed."
    }

    func deniedApp(_ request: PermissionRequest) -> String {
        "The user said no to: \(request.request) Nothing was started or stopped. Don’t retry it unless the user asks."
    }

    func deniedProject(_ request: PermissionRequest) -> String {
        "The user said no to: \(request.request) Nothing changed. Don’t retry it unless the user asks."
    }
}
