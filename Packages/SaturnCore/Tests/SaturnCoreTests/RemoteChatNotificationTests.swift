import Foundation
import Synchronization
import Testing
@testable import SaturnCore

final class DaemonRelay: Sendable {
    private struct Link {
        var client: LineChannel
        var daemon: LineChannel
    }

    private struct State {
        var holdsChanges = false
        var isDown = false
        var held: [Data] = []
        var link: Link?
    }

    private let socket: URL
    private let state = Mutex(State())

    init(socket: URL) {
        self.socket = socket
    }

    var transport: DaemonTransport {
        .custom { [self] in try open() }
    }

    func holdChanges() {
        state.withLock { $0.holdsChanges = true }
    }

    func releaseChanges() {
        state.withLock { state in
            state.holdsChanges = false
            for line in state.held { try? state.link?.client.sendRaw(line) }
            state.held = []
        }
    }

    func goDown() {
        let link = state.withLock { state in
            defer { state.link = nil; state.held = []; state.isDown = true }
            return state.link
        }
        link?.daemon.close()
        link?.client.close()
    }

    func comeBack() {
        state.withLock { $0.isDown = false }
    }

    private func open() throws -> LineChannel {
        guard !state.withLock({ $0.isDown }) else { throw ChannelError.closed }
        var descriptors: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw ChannelError.closed }
        let app = LineChannel(socket: descriptors[0])
        let client = LineChannel(socket: descriptors[1])
        let daemon = LineChannel(socket: try UnixSocket.connect(path: socket.path))
        client.whenClosed { daemon.close() }
        daemon.whenClosed { client.close() }
        state.withLock { $0.link = Link(client: client, daemon: daemon) }
        Task.detached {
            for await line in client.lines { try? daemon.sendRaw(Self.terminated(line)) }
        }
        Task.detached { [self] in
            for await line in daemon.lines { forward(Self.terminated(line), to: client) }
        }
        return app
    }

    private func forward(_ line: Data, to client: LineChannel) {
        state.withLock { state in
            if state.holdsChanges, Self.isChangeBatch(line) {
                state.held.append(line)
            } else {
                try? client.sendRaw(line)
            }
        }
    }

    private static func terminated(_ line: Data) -> Data {
        var data = line
        data.append(0x0A)
        return data
    }

    private static func isChangeBatch(_ line: Data) -> Bool {
        guard let message = try? ProtocolMessage.decode(line), case .changes = message else { return false }
        return true
    }
}

@MainActor
final class RemoteChatFixture {
    final class Inbox { var notifications: [ChatNotification] = []; var requests: [ChatRequest] = []; var turnEnds = 0 }

    let h: DaemonHarness
    let relay: DaemonRelay
    let client: DaemonClient
    let project: Project
    let chat: Chat
    let inbox = Inbox()
    var clockSkew: TimeInterval = 0
    var gate = NotificationGate()

    init(h: DaemonHarness) throws {
        self.h = h
        relay = DaemonRelay(socket: h.paths.daemonSocket)
        client = DaemonClient(transport: relay.transport, replicasDirectory: h.clientRoot.appending(path: "remote/replicas", directoryHint: .isDirectory))
        client.backoff = [.milliseconds(50)]
        project = try h.host.database.openProject(at: h.repo.root)
        chat = try Self.insertChat("Remote chat", into: h.host.database, projectId: project.id!)
    }

    static func insertChat(_ title: String, into database: AppDatabase, projectId: Int64) throws -> Chat {
        let now = Date()
        return try database.insert(Chat(projectId: projectId, title: title, body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now))
    }

    func addChat(_ title: String) throws -> Chat {
        try Self.insertChat(title, into: h.host.database, projectId: project.id!)
    }

    static func run(_ body: (RemoteChatFixture) async throws -> Void) async throws {
        let h = try await DaemonHarness.make()
        let fixture = try RemoteChatFixture(h: h)
        do {
            try await body(fixture)
        } catch {
            fixture.client.stop()
            await h.cleanUp()
            throw error
        }
        fixture.client.stop()
        await h.cleanUp()
    }

    var replica: AppDatabase { client.database! }
    var notified: [ChatNotification] { inbox.notifications }
    var requested: [ChatRequest] { inbox.requests }
    var remoteNow: Date { Date().addingTimeInterval(clockSkew) }

    func connect() async throws {
        client.start()
        try await client.waitUntilConnected()
    }

    func route(to feed: ChatNotificationFeed) {
        let inbox = inbox
        feed.onNew = { inbox.notifications += $0 }
        client.onEvent = { event in
            guard case .chatTurnEnded(let taskId) = event else { return }
            inbox.turnEnds += 1
            feed.chatTurnEnded(taskId: taskId)
        }
    }

    func route(_ requests: ChatRequestFeed) {
        let inbox = inbox
        requests.onNewItems = { inbox.requests += $0 }
    }

    func followConnection(_ feed: ChatNotificationFeed, _ requests: ChatRequestFeed) {
        guard let step = gate.update(connected: client.state.isConnected) else { return }
        feed.follow(step)
        requests.follow(step)
    }

    @discardableResult
    func ask(_ title: String) throws -> ChatRequest {
        try h.host.database.createChatRequest(ChatRequest(projectId: project.id!, taskId: chat.id!, kind: .question, title: title, createdAt: remoteNow))
    }

    @discardableResult
    func add(_ kind: ChatMessageKind, _ text: String, title: String? = nil, in target: Chat? = nil) throws -> ChatMessage {
        try h.host.database.insert(ChatMessage(
            projectId: project.id!, taskId: (target ?? chat).id!, kind: kind, text: text, title: title,
            status: kind == .proposal ? .open : nil, createdAt: remoteNow
        ))
    }

    func startRun(_ title: String) async throws -> Run {
        let run = Run(projectId: project.id!, taskId: chat.id!, workflow: "feature-delivery", status: .running, startedAt: remoteNow, title: title)
        return try await h.host.database.writer.write { db in try run.inserted(db) }
    }

    func finish(_ run: Run, _ status: RunStatus) async throws {
        var finished = run
        finished.status = status
        finished.endedAt = remoteNow
        let row = finished
        try await h.host.database.writer.write { db in try row.update(db) }
    }

    func endTurn(in target: Chat? = nil) async throws {
        let before = inbox.turnEnds
        h.host.changeLog.waitUntilFlushed()
        h.host.server?.broadcast(.event(.chatTurnEnded(taskId: (target ?? chat).id!)))
        try await waitUntil { self.inbox.turnEnds > before }
    }

    func replicated(_ message: ChatMessage) -> Bool {
        ((try? replica.chatMessage(id: message.id!)) ?? nil) != nil
    }

    func settle(timeout: Duration = .seconds(3), until condition: () -> Bool) async {
        try? await waitUntil(timeout: timeout, condition)
    }
}

@MainActor
@Suite(.serialized) struct RemoteChatNotificationTests {
    @Test func aTurnEndThatArrivesBeforeTheReplyStillNotifiesOnce() async throws {
        try await RemoteChatFixture.run { f in
            try f.add(.user, "Ship it?")
            let earlier = try f.add(.agent, "Earlier reply")
            try await f.connect()
            try await waitUntil { f.replicated(earlier) }
            let feed = ChatNotificationFeed(database: f.replica)
            f.route(to: feed)
            feed.start()

            f.relay.holdChanges()
            try f.add(.user, "And now?")
            let reply = try f.add(.agent, "Fresh reply")
            try await f.endTurn()
            #expect(!f.replicated(reply))
            f.relay.releaseChanges()
            try await waitUntil { f.replicated(reply) }
            await f.settle { !f.notified.isEmpty }
            #expect(f.notified.map(\.body) == ["Fresh reply"])

            try await f.endTurn()
            try await Task.sleep(for: .milliseconds(300))
            #expect(f.notified.map(\.body) == ["Fresh reply"])
            feed.stop()
        }
    }

    @Test func aRemoteClockTenMinutesBehindStillNotifies() async throws {
        try await RemoteChatFixture.run { f in
            f.clockSkew = -600
            let failing = try await f.startRun("Deliver refunds")
            try await f.connect()
            try await waitUntil { ((try? f.replica.run(id: failing.id!)) ?? nil) != nil }
            let feed = ChatNotificationFeed(database: f.replica)
            f.route(to: feed)
            feed.start()

            try f.add(.permission, "git push origin main", title: "Builder 2")
            try f.add(.proposal, "Build the feed", title: "Notify remotely")
            try await f.finish(failing, .failed)
            try await f.finish(try await f.startRun("Ship docs"), .succeeded)
            await f.settle { f.notified.count >= 4 }
            #expect(f.notified.map(\.event) == [.permissionCard, .runProposal, .runFinished, .runFinished])
            #expect(f.notified.filter { $0.event == .runFinished }.map(\.body) == ["Run failed", "Run succeeded"])

            try f.add(.user, "Anything else?")
            let reply = try f.add(.agent, "All done")
            f.h.host.changeLog.waitUntilFlushed()
            try await waitUntil { f.replicated(reply) }
            try await f.endTurn()
            await f.settle { f.notified.count >= 5 }
            #expect(f.notified.last?.event == .chatReply)
            #expect(f.notified.last?.body == "All done")
            feed.stop()
        }
    }

    @Test func aReconnectAnnouncesTheLatestMissedItemPerChatAndNothingSeenBefore() async throws {
        try await RemoteChatFixture.run { f in
            f.clockSkew = -600
            let second = try f.addChat("Second chat")
            try await f.connect()
            let feed = ChatNotificationFeed(database: f.replica)
            let requests = ChatRequestFeed(database: f.replica)
            f.route(to: feed)
            f.route(requests)
            feed.start()
            requests.start()
            f.followConnection(feed, requests)

            try f.add(.proposal, "Seen plan", title: "Seen")
            try f.ask("Seen question")
            await f.settle { f.notified.count == 1 && f.requested.count == 1 }
            #expect(f.notified.map(\.title) == ["Run proposed: Seen"])

            f.relay.goDown()
            try await waitUntil { !f.client.state.isConnected }
            f.followConnection(feed, requests)
            try f.add(.proposal, "Missed plan", title: "Missed")
            try await f.finish(try await f.startRun("Missed run"), .failed)
            try f.add(.user, "Hi", in: second)
            try f.add(.agent, "Missed reply", in: second)
            try f.ask("Missed question 1")
            try f.ask("Missed question 2")
            f.h.host.changeLog.waitUntilFlushed()
            f.relay.comeBack()
            try await waitUntil { f.client.state.isConnected }
            f.followConnection(feed, requests)

            #expect(f.notified.dropFirst().map(\.body) == ["Run failed", "Missed reply"])
            #expect(f.requested.map(\.title) == ["Seen question", "Missed question 2"])

            try await f.endTurn(in: second)
            try await Task.sleep(for: .milliseconds(300))
            #expect(f.notified.count == 3)
            #expect(f.requested.count == 2)

            try f.add(.permission, "git push", title: "Builder 1")
            try f.ask("After reconnect")
            await f.settle { f.notified.count == 4 && f.requested.count == 3 }
            #expect(f.notified.last?.event == .permissionCard)
            #expect(f.requested.last?.title == "After reconnect")
            feed.stop()
            requests.stop()
        }
    }

    @Test func theGatePausesOnDisconnectAndAnnouncesOnlyAfterAReconnect() {
        var gate = NotificationGate()
        #expect(gate.update(connected: false) == .pause)
        #expect(gate.update(connected: true) == .resume(announcing: false))
        #expect(gate.update(connected: true) == nil)
        #expect(gate.update(connected: false) == .pause)
        #expect(gate.update(connected: false) == nil)
        #expect(gate.update(connected: true) == .resume(announcing: true))
    }

    @Test func remoteNotificationsNameTheMachineAndRouteToTheirDaemon() {
        let reply = ChatNotification(event: .chatReply, projectId: 3, taskId: 9, title: "New reply", body: "Hi", dedupeKey: "chat-message-1")
        #expect(reply.subtitle(projectLabel: ChatNotification.projectLabel("saturn", machine: "studio")) == "saturn · studio · Chat reply")
        #expect(reply.subtitle(projectLabel: ChatNotification.projectLabel("saturn", machine: nil)) == "saturn · Chat reply")
        #expect(reply.subtitle(projectLabel: nil) == "Chat reply")

        let daemon = UUID()
        let info = NotificationTarget.chat(projectId: 3, taskId: 9).userInfo(on: daemon)
        #expect(NotificationTarget.daemon(in: info) == daemon)
        #expect(NotificationTarget(userInfo: info) == .chat(projectId: 3, taskId: 9))
        #expect(NotificationTarget.daemon(in: NotificationTarget.chatRequest(id: 4).userInfo) == nil)
    }

    @Test func aRemoteDaemonOverAttachNotifiesATurnEndAndARunFailure() async throws {
        let remote = try await DaemonHarness.make(mode: "normal")
        let local = try await DaemonHarness.make()
        let remoteClient = DaemonClient(
            transport: .process(executable: DaemonTestPaths.saturndExecutable, arguments: ["attach", "--data-dir", remote.data.path]),
            replicasDirectory: local.clientRoot.appending(path: "studio/replicas", directoryHint: .isDirectory)
        )
        let localClient = local.client("local")
        func cleanUp() async {
            remoteClient.stop()
            localClient.stop()
            await remote.cleanUp()
            await local.cleanUp()
        }
        do {
            try await attachAndNotify(remote: remote, remoteClient: remoteClient, localClient: localClient)
        } catch {
            await cleanUp()
            throw error
        }
        await cleanUp()
    }

    private func attachAndNotify(remote: DaemonHarness, remoteClient: DaemonClient, localClient: DaemonClient) async throws {
        final class Inbox { var remote: [ChatNotification] = []; var local: [ChatNotification] = [] }
        let inbox = Inbox()
        remoteClient.start()
        localClient.start()
        try await remoteClient.waitUntilConnected()
        try await localClient.waitUntilConnected()
        let remoteFeed = ChatNotificationFeed(database: try #require(remoteClient.database))
        let localFeed = ChatNotificationFeed(database: try #require(localClient.database))
        remoteFeed.onNew = { inbox.remote += $0 }
        localFeed.onNew = { inbox.local += $0 }
        remoteClient.onEvent = { if case .chatTurnEnded(let taskId) = $0 { remoteFeed.chatTurnEnded(taskId: taskId) } }
        localClient.onEvent = { if case .chatTurnEnded(let taskId) = $0 { localFeed.chatTurnEnded(taskId: taskId) } }
        remoteFeed.start()
        localFeed.start()

        let project = try remote.host.database.openProject(at: remote.repo.root)
        let chat = try remote.host.database.ensureMainChat(projectId: try #require(project.id))
        try await remote.host.perform(ChatCommands.Send(chatID: try #require(chat.id), text: "hello from the app"))
        try await waitUntil(timeout: .seconds(30)) { inbox.remote.contains { $0.event == .chatReply } }

        let run = Run(projectId: project.id!, taskId: chat.id!, workflow: "feature-delivery", status: .running, startedAt: .now.addingTimeInterval(-600), title: "Remote delivery")
        var started = try await remote.host.database.writer.write { db in try run.inserted(db) }
        started.status = .failed
        started.endedAt = .now.addingTimeInterval(-600)
        let failed = started
        try await remote.host.database.writer.write { db in try failed.update(db) }
        try await waitUntil(timeout: .seconds(10)) { inbox.remote.contains { $0.event == .runFinished } }
        try await Task.sleep(for: .milliseconds(300))

        #expect(inbox.remote.map(\.event) == [.chatReply, .runFinished])
        #expect(inbox.remote.allSatisfy { $0.projectId == project.id && $0.taskId == chat.id })
        #expect(inbox.remote.last?.body == "Run failed")
        #expect(inbox.local.isEmpty)

        let remoteID = try #require(remoteClient.identity?.id)
        #expect(remoteID != localClient.identity?.id)
        let reply = try #require(inbox.remote.first)
        let info = NotificationTarget.chat(projectId: reply.projectId, taskId: reply.taskId).userInfo(on: remoteID)
        #expect(NotificationTarget.daemon(in: info) == remoteID)
        #expect(NotificationTarget(userInfo: info) == .chat(projectId: project.id!, taskId: chat.id!))
        #expect(reply.subtitle(projectLabel: ChatNotification.projectLabel(project.name, machine: "studio")) == "\(project.name) · studio · Chat reply")
        remoteFeed.stop()
        localFeed.stop()
    }
}
