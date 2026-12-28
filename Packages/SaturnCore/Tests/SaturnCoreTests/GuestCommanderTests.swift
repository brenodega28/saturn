import Foundation
import Testing
@testable import SaturnCore

@MainActor
final class FakeFleetRouter: FleetRouting {
    let sender: DaemonID
    var hosts: [DaemonID: SaturnHost] = [:]
    var offline: Set<DaemonID> = []
    var sent: [String] = []

    init(sender: DaemonID) { self.sender = sender }

    func send<C: DaemonCommand>(_ command: C, to daemon: DaemonID) async throws -> C.Response {
        sent.append(C.name)
        guard !offline.contains(daemon), let host = hosts[daemon], !host.isStopped else {
            throw CommandFailure(code: .failed, message: "daemon \(daemon.uuidString.lowercased()) is offline")
        }
        return try await CommandCaller.$clientID.withValue(sender) { try await host.perform(command) }
    }
}

@MainActor
final class FakeMachineDirectory: ProjectMachineDirectory {
    var projects: [Int64: [ProjectMachine]] = [:]
    var homes: [Int64: (daemon: DaemonID, projectID: Int64)] = [:]
    let url: URL

    init(url: URL) { self.url = url }

    func machines(projectID: Int64) -> [ProjectMachine] { projects[projectID] ?? [] }

    func home(ofLocalProject projectID: Int64) -> (daemon: DaemonID, projectID: Int64)? { homes[projectID] }

    func chatMachine(chatID: Int64) -> DaemonID? {
        stored()[String(chatID)].flatMap(UUID.init(uuidString:))
    }

    func setChatMachine(chatID: Int64, daemon: DaemonID?) throws {
        var chats = stored()
        chats[String(chatID)] = daemon?.uuidString
        try JSONEncoder().encode(chats).write(to: url)
    }

    private func stored() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))) ?? [:]
    }
}

enum GuestClaude {
    static let script = #"""
    case " $* " in
      *" --output-format text "*) echo "Guest title"; exit 0 ;;
    esac
    session=""
    permission=""
    mcpfile=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--session-id" ] || [ "$prev" = "--resume" ]; then session="$arg"; fi
      if [ "$prev" = "--mcp-config" ]; then mcpfile="$arg"; fi
      if [ "$prev" = "--permission-mode" ]; then permission="$arg"; fi
      prev="$arg"
    done
    call_tool() {
      url=$(sed -E 's/.*"url":"([^"]+)".*/\1/' "$mcpfile" | sed 's#\\/#/#g')
      printf '%s' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}" > "$FAKE_DIR/request-$$.json"
      curl -s -X POST -H 'Content-Type: application/json' --data-binary @"$FAKE_DIR/request-$$.json" "$url" >> "$FAKE_DIR/mcp.log"
      echo >> "$FAKE_DIR/mcp.log"
    }
    result() {
      printf '{"type":"result","subtype":"%s","is_error":%s,"result":"ok","total_cost_usd":0.01,"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":5},"permission_denials":[]}\n' "$1" "$2"
    }
    while IFS= read -r line; do
      case "$line" in
        *control_request*)
          printf '{"type":"control_response","response":{"subtype":"success"}}\n'
          result error_during_execution true
          ;;
        *'"type":"user"'*)
          printf '{"type":"system","subtype":"init","session_id":"%s","model":"claude-fake-1","cwd":"%s","claude_code_version":"9.9.9","apiKeySource":"none","permissionMode":"%s"}\n' "$session" "$PWD" "${permission:-default}"
          printf '%s\n' "$line" >> "$FAKE_DIR/guest-turns.log"
          printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"g1","name":"Bash","input":{"command":"ls -la"}}]}}\n'
          printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"g1","content":"ok","is_error":false}]}}\n'
          if printf '%s' "$line" | grep -q 'GUEST-TOOL'; then call_tool ask_human '{"question":"Ship on Friday?"}'; fi
          printf '{"type":"assistant","message":{"content":[{"type":"text","text":"cwd=%s"}]}}\n' "$PWD"
          result success false
          ;;
      esac
    done
    exit 0
    """#

    static func install(in bin: URL) throws {
        let url = bin.appending(path: "claude")
        try "#!/bin/sh\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}

@MainActor
struct GuestPair {
    var home: DaemonHarness
    let member: DaemonHarness
    let homeProject: Project
    let memberProject: Project
    let chat: Chat
    let homeRouter: FakeFleetRouter
    let memberRouter: FakeFleetRouter
    let homeDirectory: FakeMachineDirectory
    let memberDirectory: FakeMachineDirectory

    var homeID: DaemonID { home.host.identity.id }
    var memberID: DaemonID { member.host.identity.id }
    var chatID: Int64 { chat.id! }

    static func make() async throws -> GuestPair {
        let home = try await DaemonHarness.make(mode: "normal")
        let member = try await DaemonHarness.make(mode: "normal")
        try await member.installLegacyWorkflows()
        try GuestClaude.install(in: member.bin)
        let homeProject = try home.host.database.openProject(at: home.repo.root)
        let memberProject = try member.host.database.openProject(at: member.repo.root)
        let chat = try home.host.database.ensureMainChat(projectId: homeProject.id!)
        let machines = [
            ProjectMachine(
                daemonID: home.host.identity.id.uuidString, name: "Studio", path: home.repo.root.path, memberProjectID: homeProject.id!,
                isHome: true, isReachable: true
            ),
            ProjectMachine(
                daemonID: member.host.identity.id.uuidString, name: "Build Box", path: member.repo.root.path, memberProjectID: memberProject.id!,
                isHome: false, isReachable: true
            ),
        ]
        let homeDirectory = FakeMachineDirectory(url: home.data.appending(path: "fake-machines.json"))
        homeDirectory.projects[homeProject.id!] = machines
        let memberDirectory = FakeMachineDirectory(url: member.data.appending(path: "fake-machines.json"))
        memberDirectory.projects[memberProject.id!] = machines
        memberDirectory.homes[memberProject.id!] = (home.host.identity.id, homeProject.id!)
        let pair = GuestPair(
            home: home, member: member, homeProject: homeProject, memberProject: memberProject, chat: chat,
            homeRouter: FakeFleetRouter(sender: home.host.identity.id), memberRouter: FakeFleetRouter(sender: member.host.identity.id),
            homeDirectory: homeDirectory, memberDirectory: memberDirectory
        )
        pair.wire()
        return pair
    }

    func wire() {
        homeRouter.hosts = [memberID: member.host]
        memberRouter.hosts = [homeID: home.host]
        home.host.fleetServices.router = homeRouter
        home.host.fleetServices.machines = homeDirectory
        member.host.fleetServices.router = memberRouter
        member.host.fleetServices.machines = memberDirectory
    }

    mutating func restartHome() async throws {
        home = try await home.restarted()
        wire()
    }

    func messages() -> [ChatMessage] {
        (try? home.host.database.chatMessages(taskId: chatID)) ?? []
    }

    func replies() -> [String] {
        messages().filter { $0.kind == .agent }.map(\.text)
    }

    func guestTurns() -> [String] {
        ((try? String(contentsOf: member.bin.appending(path: "guest-turns.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    func homeTurns() -> [String] {
        ((try? String(contentsOf: home.bin.appending(path: "turns.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    func send(_ text: String) async throws {
        _ = try await home.host.perform(ChatCommands.Send(chatID: chatID, text: text))
    }

    func moveToMember() async throws {
        _ = try await home.host.perform(ChatCommands.SetMachine(chatID: chatID, daemonID: memberID))
    }

    func guestChat() throws -> Chat? {
        let id = member.host.chatSession.guest?.state.links.first?.guestChatID
        return try id.flatMap { try member.host.database.task(id: $0) }
    }

    func homeOwner() throws -> Agent {
        try home.host.chatSession.ownerSession(for: chat, in: homeProject).agent
    }

    func cleanUp() async {
        await home.cleanUp()
        await member.cleanUp()
    }
}

@MainActor
@Suite(.serialized) struct GuestCommanderTests {
    @Test func aGuestTurnRunsInTheMemberCheckoutAndReplaysTheHistoryOnce() async throws {
        let pair = try await GuestPair.make()
        try await pair.send("Hello at home")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains("Done") }

        try await pair.moveToMember()
        #expect(pair.homeDirectory.chatMachine(chatID: pair.chatID) == pair.memberID)
        #expect(pair.messages().contains { $0.kind == .note && $0.text == "The Commander now runs on Build Box." })

        try await pair.send("Run the build")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains { $0.hasPrefix("cwd=") } }
        let cwd = try #require(pair.replies().first { $0.hasPrefix("cwd=") })
        #expect(URL(fileURLWithPath: String(cwd.dropFirst(4))).resolvingSymlinksInPath() == pair.member.repo.root.resolvingSymlinksInPath())

        let first = try #require(pair.guestTurns().first)
        #expect(first.contains("this Commander chat just moved here from"))
        #expect(first.contains("Hello at home"))
        #expect(first.contains("Run the build"))
        #expect(!pair.homeTurns().contains { $0.contains("Run the build") })

        let guestChat = try #require(try pair.guestChat())
        #expect(guestChat.projectId == pair.memberProject.id && guestChat.isArchived)
        #expect(guestChat.planMode == pair.chat.planMode && guestChat.grillLevel == pair.chat.grillLevel)
        #expect(try pair.member.host.database.mainChat(projectId: pair.memberProject.id!)?.id != guestChat.id)

        try await waitUntil(timeout: .seconds(10)) { pair.member.host.chatSession.ownerSession(for: guestChat)?.isRunning == false }
        try await pair.send("Again please")
        try await waitUntil(timeout: .seconds(15)) { pair.guestTurns().count == 2 }
        #expect(pair.guestTurns()[1].contains("Again please"))
        #expect(!pair.guestTurns()[1].contains("just moved here"))
        #expect(pair.member.host.chatSession.guest?.state.links.count == 1)
        await pair.cleanUp()
    }

    @Test func streamedGuestEventsAreStoredOnHomeAndSwitchingBackReplaysThem() async throws {
        let pair = try await GuestPair.make()
        try await pair.moveToMember()
        try await pair.send("Check the logs")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains { $0.hasPrefix("cwd=") } }
        try await waitUntil(timeout: .seconds(10)) {
            pair.messages().contains { $0.kind == .note && $0.text == "Ran `ls -la`" && $0.title?.hasPrefix("guest-activity:") == true }
        }
        let user = try #require(pair.messages().first { $0.kind == .user })
        #expect(user.text == "Check the logs")
        #expect(pair.memberRouter.sent.contains(FleetOwnerCommands.Event.name))

        let guestChat = try #require(try pair.guestChat())
        try await waitUntil(timeout: .seconds(10)) { pair.member.host.chatSession.ownerSession(for: guestChat)?.isRunning == false }
        _ = try await pair.home.host.perform(ChatCommands.SetMachine(chatID: pair.chatID, daemonID: nil))
        #expect(pair.homeDirectory.chatMachine(chatID: pair.chatID) == nil)
        #expect(pair.homeRouter.sent.contains(FleetOwnerCommands.End.name))
        try await waitUntil(timeout: .seconds(10)) { pair.member.host.chatSession.guest?.state.links.isEmpty == true }

        try await pair.send("Back home")
        try await waitUntil(timeout: .seconds(15)) { pair.homeTurns().contains { $0.contains("Back home") } }
        let turn = try #require(pair.homeTurns().first { $0.contains("Back home") })
        #expect(turn.contains("just moved here"))
        #expect(turn.contains("Check the logs"))
        #expect(turn.contains("cwd="))
        await pair.cleanUp()
    }

    @Test func guestSaturnToolCallsRunAgainstTheHomeChat() async throws {
        let pair = try await GuestPair.make()
        try await pair.moveToMember()
        try await pair.send("GUEST-TOOL ask the user")
        try await waitUntil(timeout: .seconds(15)) {
            ((try? pair.home.host.database.chatRequests(taskId: pair.chatID)) ?? []).contains { $0.body.contains("Ship on Friday?") || $0.title.contains("Ship on Friday?") }
        }
        #expect(pair.memberRouter.sent.contains(FleetOwnerCommands.Tool.name))
        let guestChat = try #require(try pair.guestChat())
        #expect(try pair.member.host.database.chatRequests(taskId: guestChat.id!).isEmpty)
        let log = (try? String(contentsOf: pair.member.bin.appending(path: "mcp.log"), encoding: .utf8)) ?? ""
        #expect(log.contains("\"result\""))
        await pair.cleanUp()
    }

    @Test func guestPermissionRequestsAreAnsweredOnHome() async throws {
        let pair = try await GuestPair.make()
        try await pair.moveToMember()
        try await pair.send("Deploy it")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains { $0.hasPrefix("cwd=") } }
        let guestChat = try #require(try pair.guestChat())
        let guestAgent = try #require(try pair.member.host.database.chatOwner(taskId: guestChat.id!))

        let outcome = try pair.member.host.runtime.requestApproval(
            [PermissionNeed(capability: .runShell, rule: "run make", command: "make deploy")], request: "make deploy", agent: guestAgent, asker: "Commanders"
        )
        guard case .deny = outcome else { Issue.record("Expected the guest to wait for an answer"); return }
        try await waitUntil(timeout: .seconds(10)) { pair.messages().contains { $0.kind == .permission && $0.text == "make deploy" } }
        let card = try #require(pair.messages().first { $0.kind == .permission })
        let homeRequest = try #require(card.permissionRequestId)

        try pair.home.host.runtime.answerPermission(requestId: homeRequest, decision: .allow)
        let memberRequest = try #require(try pair.member.host.database.permissionRequests(taskId: guestChat.id!, agentId: guestAgent.id!).first)
        try await waitUntil(timeout: .seconds(10)) {
            (try? pair.member.host.database.permissionRequest(id: memberRequest.id!))??.status == .allowed
        }
        #expect(pair.homeRouter.sent.contains(FleetOwnerCommands.Permission.name))
        #expect(try pair.home.host.database.permissionRequest(id: homeRequest)?.status == .allowed)
        #expect(pair.home.host.chatSession.guest?.state.relays.isEmpty == true)
        await pair.cleanUp()
    }

    @Test func aTaskCreatedOnTheMemberReportsBackAndIsListedAndMessaged() async throws {
        let pair = try await GuestPair.make()
        try await pair.moveToMember()
        let owner = try pair.homeOwner()
        let driver = pair.home.host.driver
        let request = SpecDraftRequest(
            title: "Hello line", summary: "Add a hello line on the build box.", acceptanceCriteria: ["hello.txt exists"], verification: "cat hello.txt",
            workers: [SpecWorker(role: "builder", name: "Builder")], draftId: "hello"
        )
        _ = try await driver.receive(.draftSpec(request), from: owner.id!)
        _ = try await pair.home.host.perform(ChatCommands.ApproveSpec(chatID: pair.chatID, draftID: "hello"))

        let machineTask = try #require(pair.home.host.chatSession.guest?.state.machineTasks.first)
        let task = try #require(try pair.member.host.database.task(id: machineTask.taskID))
        #expect(task.title == "Hello line" && task.projectId == pair.memberProject.id && task.parentChatId == nil)
        let origin = try #require(try pair.member.host.database.taskOrigin(taskId: machineTask.taskID))
        #expect(origin.chatId == pair.chatID && origin.daemonId == pair.homeID.uuidString.lowercased())
        let link = "saturn://chat/\(machineTask.taskID)?daemon=\(pair.memberID.uuidString.lowercased())"
        #expect(pair.messages().contains { $0.text == "Created task “Hello line” in \(pair.homeProject.name) · Build Box — \(link)" })

        let listed = try await driver.receive(.listTasks, from: owner.id!)
        #expect(listed.contains("task \(machineTask.taskID) “Hello line” in \(pair.homeProject.name) · Build Box, daemon \(pair.memberID.uuidString.lowercased())"))

        let sent = try await driver.receive(.messageTask(taskID: machineTask.taskID, message: "Use blue", daemon: nil), from: owner.id!)
        #expect(sent.contains("Sent to the Pilot of task \(machineTask.taskID)"))
        try await waitUntil(timeout: .seconds(10)) {
            ((try? pair.member.host.database.chatMessages(taskId: machineTask.taskID)) ?? []).contains { $0.text.contains("Use blue") }
        }

        let read = try await driver.receive(.readChat(ChatReadRequest(requestID: machineTask.taskID, daemon: pair.memberID)), from: owner.id!)
        #expect(read.contains("Hello line"))

        let prefix = "task-report:remote:\(pair.memberID.uuidString.lowercased()):\(machineTask.taskID):"
        try pair.member.host.database.createChatRequest(ChatRequest(
            projectId: pair.memberProject.id!, taskId: machineTask.taskID, kind: .question, title: "Pilot asks", body: "Blue or green?", createdAt: .now
        ))
        await pair.home.host.chatSession.guest?.syncMachineTasks()
        let report = try #require(pair.messages().first { $0.title?.hasPrefix(prefix) == true })
        #expect(report.text.hasSuffix(link))
        await pair.home.host.chatSession.guest?.syncMachineTasks()
        #expect(pair.messages().filter { $0.title?.hasPrefix(prefix) == true }.count == 1)
        await pair.cleanUp()
    }

    @Test func tasksOnARemovedMachineStayListedReadOnly() async throws {
        let pair = try await GuestPair.make()
        try await pair.moveToMember()
        let owner = try pair.homeOwner()
        let driver = pair.home.host.driver
        let request = SpecDraftRequest(
            title: "Hello line", summary: "Add a hello line.", acceptanceCriteria: ["hello.txt exists"],
            workers: [SpecWorker(role: "builder", name: "Builder")], draftId: "hello"
        )
        _ = try await driver.receive(.draftSpec(request), from: owner.id!)
        _ = try await pair.home.host.perform(ChatCommands.ApproveSpec(chatID: pair.chatID, draftID: "hello"))
        let machineTask = try #require(pair.home.host.chatSession.guest?.state.machineTasks.first)

        pair.homeDirectory.projects[pair.homeProject.id!]?[1].removedAt = .now

        let listed = try await driver.receive(.listTasks, from: owner.id!)
        #expect(listed.contains("task \(machineTask.taskID) “Hello line”"))
        #expect(listed.contains("Build Box was removed from this project, so this task is read-only"))

        await #expect(throws: HandoffError.self) {
            _ = try await driver.receive(.messageTask(taskID: machineTask.taskID, message: "Use red", daemon: pair.memberID), from: owner.id!)
        }
        #expect(try pair.member.host.database.chatMessages(taskId: machineTask.taskID).allSatisfy { !$0.text.contains("Use red") })

        let again = SpecDraftRequest(
            title: "Second line", summary: "Add another line.", acceptanceCriteria: ["second.txt exists"],
            workers: [SpecWorker(role: "builder", name: "Builder")], draftId: "second"
        )
        _ = try await driver.receive(.draftSpec(again), from: owner.id!)
        await #expect(throws: (any Error).self) {
            _ = try await pair.home.host.perform(ChatCommands.ApproveSpec(chatID: pair.chatID, draftID: "second"))
        }
        #expect(pair.home.host.chatSession.guest?.state.machineTasks.count == 1)

        await #expect(throws: (any Error).self) { try await pair.send("Still there?") }
        #expect(pair.messages().contains { $0.text.contains("Build Box was removed from this project") })
        await pair.cleanUp()
    }

    @Test func theChatMachineSurvivesARestartAndStillReplaysOnce() async throws {
        var pair = try await GuestPair.make()
        try await pair.send("Hello at home")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains("Done") }
        try await pair.moveToMember()

        try await pair.restartHome()
        #expect(pair.home.host.chatSession.guest?.isRemote(pair.chat) == true)
        try await pair.send("After restart")
        try await waitUntil(timeout: .seconds(15)) { pair.guestTurns().count == 1 }
        #expect(pair.guestTurns()[0].contains("Hello at home"))
        #expect(pair.guestTurns()[0].contains("After restart"))
        #expect(!pair.homeTurns().contains { $0.contains("After restart") })
        await pair.cleanUp()
    }

    @Test func setMachineNeedsTwoMachinesAndAMainChat() async throws {
        let pair = try await GuestPair.make()
        pair.homeDirectory.projects[pair.homeProject.id!] = Array(pair.homeDirectory.projects[pair.homeProject.id!]!.prefix(1))
        await #expect(throws: (any Error).self) { try await pair.moveToMember() }
        #expect(pair.homeDirectory.chatMachine(chatID: pair.chatID) == nil)

        pair.home.host.fleetServices.machines = nil
        await #expect(throws: (any Error).self) { try await pair.moveToMember() }

        try await pair.send("Plain turn")
        try await waitUntil(timeout: .seconds(15)) { pair.replies().contains("Done") }
        #expect(pair.homeTurns().contains { $0.contains("Plain turn") && !$0.contains("just moved here") })
        #expect(pair.homeRouter.sent.isEmpty)
        await pair.cleanUp()
    }

    @Test func onlyTheHomeMachineCanRunAGuestTurn() async throws {
        let pair = try await GuestPair.make()
        let turn = FleetOwnerCommands.Turn(
            homeDaemon: pair.homeID, homeChatID: pair.chatID, memberProjectID: pair.memberProject.id!, text: "Sneaky", attachments: [], history: []
        )
        do {
            _ = try await CommandCaller.$clientID.withValue(UUID()) { try await pair.member.host.perform(turn) }
            Issue.record("Expected a stranger to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.code == .forbidden)
        }
        do {
            _ = try await CommandCaller.$clientID.withValue(pair.memberID) {
                try await pair.home.host.perform(FleetOwnerCommands.Event(homeChatID: pair.chatID, event: GuestEvent(kind: .reply, text: "Forged")))
            }
            Issue.record("Expected an event for a home chat to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.code == .forbidden)
        }
        #expect(!pair.replies().contains("Forged"))
        #expect(pair.guestTurns().isEmpty)
        await pair.cleanUp()
    }
}
