import Foundation

public enum GuestCommanderError: Error, LocalizedError, Equatable {
    case notMainChat
    case noFleet
    case singleMachine
    case unknownMachine(String)
    case machineRemoved(String)
    case unreachable(String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .notMainChat: "Only a project’s Commander chat can run on another machine."
        case .noFleet: "This daemon isn’t part of a fleet, so the Commander can’t run on another machine."
        case .singleMachine: "This project is on one machine only. Add another machine to it first."
        case .unknownMachine(let id): "Machine \(id) isn’t one of this project’s machines."
        case .machineRemoved(let name): "\(name) was removed from this project. Switch the chat back to this machine to keep talking with the Commander."
        case .unreachable(let name, let reason): "Couldn’t reach the Commander on \(name): \(reason)"
        }
    }
}

@MainActor
public final class GuestCommander {
    static let activityMarker = "guest-activity"
    static let switchMarker = "guest-switch"
    static let historyLimit = 40
    static let historyEntryLimit = 4_000

    let services: FleetServices
    let identity: DaemonIdentity
    unowned let chatSession: ChatSession
    let store: GuestCommanderStore
    var state: GuestCommanderState {
        didSet { if state != oldValue { store.save(state) } }
    }
    var outbox: [Int64: Task<Void, Never>] = [:]

    var runtime: AgentRuntime { chatSession.runtime }
    var database: AppDatabase { chatSession.database }
    var directory: (any ProjectMachineDirectory)? { services.machines }

    init(services: FleetServices, identity: DaemonIdentity, chatSession: ChatSession, url: URL) {
        self.services = services
        self.identity = identity
        self.chatSession = chatSession
        self.store = GuestCommanderStore(url: url)
        self.state = store.load()
    }

    func install() {
        runtime.turnRouter = { [weak self] agent, text, images, messageId in
            guard let self else { return text }
            return routeTurn(text, images: images, messageId: messageId, for: agent)
        }
        runtime.relayedPermissionAnswer = { [weak self] request, decision in
            self?.relayAnswer(request, decision: decision) ?? false
        }
        runtime.observeReplies { [weak self] agent, reply in self?.guestReplied(agent, reply: reply) }
        runtime.observeToolCalls { [weak self] agent, call in self?.guestCalled(agent, call: call) }
        runtime.observeTurnEnds { [weak self] session in self?.turnEnded(session) }
        runtime.observePermissionCards { [weak self] request, agent in self?.guestAsked(request, by: agent) }
    }

    func router() throws -> any FleetRouting {
        guard let router = services.router else { throw GuestCommanderError.noFleet }
        return router
    }

    func machine(_ daemon: DaemonID, projectId: Int64) -> ProjectMachine? {
        directory?.machines(projectID: projectId).first { DaemonID(uuidString: $0.daemonID) == daemon }
    }

    func activeMachines(projectId: Int64) -> [ProjectMachine] {
        directory?.machines(projectID: projectId).filter { $0.removedAt == nil } ?? []
    }

    public func remoteDaemon(ofChat chatId: Int64) -> DaemonID? {
        guard let daemon = directory?.chatMachine(chatID: chatId), daemon != identity.id,
              let chat = try? database.task(id: chatId), chat.isMainChat else { return nil }
        if let machine = machine(daemon, projectId: chat.projectId), machine.isHome { return nil }
        return daemon
    }

    func machineName(_ daemon: DaemonID, projectId: Int64) -> String {
        machine(daemon, projectId: projectId)?.name ?? "daemon \(daemon.uuidString.lowercased())"
    }

    func note(_ text: String, title: String? = nil, in chat: Chat) {
        guard let chatId = chat.id else { return }
        _ = try? database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: text, title: title, createdAt: .now))
    }

    static func isGuestNote(_ title: String?) -> Bool {
        guard let title else { return false }
        return title.hasPrefix(activityMarker) || title.hasPrefix(switchMarker)
    }
}

extension GuestCommander {
    public func setMachine(chatID: Int64, daemon requested: DaemonID?) async throws {
        guard let chat = try database.task(id: chatID), chat.isMainChat else { throw GuestCommanderError.notMainChat }
        guard let directory else { throw GuestCommanderError.noFleet }
        let machines = activeMachines(projectId: chat.projectId)
        guard machines.count >= 2 else { throw GuestCommanderError.singleMachine }
        var target: ProjectMachine?
        if let requested, requested != identity.id {
            guard let match = machines.first(where: { DaemonID(uuidString: $0.daemonID) == requested }) else {
                throw GuestCommanderError.unknownMachine(requested.uuidString.lowercased())
            }
            target = match.isHome ? nil : match
        }
        let targetDaemon = target.flatMap { DaemonID(uuidString: $0.daemonID) }
        let previous = remoteDaemon(ofChat: chatID)
        guard previous != targetDaemon else { return }
        try directory.setChatMachine(chatID: chatID, daemon: targetDaemon)
        if let previous {
            let end = FleetOwnerCommands.End(homeDaemon: identity.id, homeChatID: chatID)
            if let router = services.router { _ = try? await router.send(end, to: previous) }
        } else {
            endHomeSession(of: chat)
        }
        state.replays.removeAll { $0.chatID == chatID }
        state.replays.append(.init(chatID: chatID, daemon: targetDaemon))
        let place = target?.name ?? identity.name
        note("The Commander now runs on \(place).", title: "\(Self.switchMarker):\((targetDaemon ?? identity.id).uuidString.lowercased())", in: chat)
    }

    func endHomeSession(of chat: Chat) {
        guard let session = chatSession.ownerSession(for: chat) else { return }
        if session.isRunning || session.isQueued {
            if let chatId = chat.id, !state.homeSessionEnds.contains(chatId) { state.homeSessionEnds.append(chatId) }
        } else {
            session.startNewSession()
        }
    }

    func history(chatId: Int64, excluding messageId: Int64?) -> [GuestHistoryEntry] {
        let messages = ((try? database.chatMessages(taskId: chatId)) ?? []).filter { message in
            (message.kind == .user || message.kind == .agent) && message.clearedAt == nil && message.id != messageId
        }
        return messages.suffix(Self.historyLimit).map { message in
            GuestHistoryEntry(kind: message.kind == .user ? .user : .agent, text: String(message.text.prefix(Self.historyEntryLimit)), createdAt: message.createdAt)
        }
    }

    static func replayPrompt(_ history: [GuestHistoryEntry], from place: String?) -> String {
        guard !history.isEmpty else { return "" }
        let turns = history.map { entry in
            let who = entry.kind == .user ? "User" : "Commander"
            return "[\(who) · \(entry.createdAt.formatted(.iso8601))]\n\(entry.text)"
        }
        let origin = place.map { " from \($0)" } ?? ""
        return """
        Saturn note (not written by the user): this Commander chat just moved here\(origin). Its earlier turns, oldest first, are your opening context. Don’t answer them; answer the message after the divider.

        \(turns.joined(separator: "\n\n"))

        ---

        """
    }

    func routeTurn(_ text: String, images: [ChatAttachment], messageId: Int64?, for agent: Agent) -> String? {
        guard agent.ownsChat, let chatId = agent.taskId else { return text }
        if remoteDaemon(ofChat: chatId) != nil {
            Task { [weak self] in
                guard let self, let chat = try? database.task(id: chatId) else { return }
                do {
                    try await sendTurn(text, attachments: images, chat: chat, excluding: messageId)
                } catch {
                    note(error.localizedDescription, in: chat)
                }
            }
            return nil
        }
        guard let index = state.replays.firstIndex(where: { $0.chatID == chatId && $0.daemon == nil }) else { return text }
        state.replays.remove(at: index)
        return Self.replayPrompt(history(chatId: chatId, excluding: messageId), from: nil) + text
    }

    public func isRemote(_ chat: Chat) -> Bool {
        chat.id.map { remoteDaemon(ofChat: $0) != nil } ?? false
    }

    func sendTurn(_ text: String, attachments: [ChatAttachment], chat: Chat, excluding messageId: Int64?) async throws {
        guard let chatId = chat.id, let daemon = remoteDaemon(ofChat: chatId) else { return }
        guard let machine = machine(daemon, projectId: chat.projectId) else { throw GuestCommanderError.unknownMachine(daemon.uuidString.lowercased()) }
        guard machine.removedAt == nil else { throw GuestCommanderError.machineRemoved(machine.name) }
        let router = try router()
        let replay = state.replays.firstIndex { $0.chatID == chatId && $0.daemon == daemon }.map { state.replays.remove(at: $0) }
        let turn = FleetOwnerCommands.Turn(
            homeDaemon: identity.id, homeChatID: chatId, memberProjectID: machine.memberProjectID, text: text, attachments: attachments,
            history: replay == nil ? [] : history(chatId: chatId, excluding: messageId), homeName: identity.name,
            chatTitle: chat.title, chatModel: chat.chatModel, planMode: chat.planMode, grillLevel: chat.grillLevel
        )
        do {
            _ = try await router.send(turn, to: daemon)
        } catch {
            if let replay { state.replays.append(replay) }
            throw GuestCommanderError.unreachable(machine.name, reason: error.localizedDescription)
        }
    }
}

extension GuestCommander {
    func requireChatOnCaller(_ chatId: Int64, caller: DaemonID?) throws -> Chat {
        guard let chat = try database.task(id: chatId), chat.isMainChat else { throw CommandFailure.notFound("The Commander chat") }
        guard let caller, remoteDaemon(ofChat: chatId) == caller else {
            throw CommandFailure(code: .forbidden, message: "This Commander chat doesn’t run on the calling machine.")
        }
        return chat
    }

    func receive(_ event: GuestEvent, homeChatID: Int64, caller: DaemonID?) throws {
        let chat = try requireChatOnCaller(homeChatID, caller: caller)
        switch event.kind {
        case .reply:
            try database.insert(ChatMessage(projectId: chat.projectId, taskId: homeChatID, kind: .agent, text: event.text, createdAt: event.createdAt))
        case .activity:
            let daemon = caller?.uuidString.lowercased() ?? ""
            try database.insert(ChatMessage(projectId: chat.projectId, taskId: homeChatID, kind: .note, text: event.text, title: "\(Self.activityMarker):\(daemon)", createdAt: event.createdAt))
        case .failed:
            try database.insert(ChatMessage(projectId: chat.projectId, taskId: homeChatID, kind: .note, text: event.text, createdAt: event.createdAt))
        case .permission:
            guard let caller, let requestID = event.requestID else { return }
            try relayPermission(event, requestID: requestID, from: caller, in: chat)
        case .turnEnded:
            break
        }
    }

    func homeOwner(of chat: Chat) throws -> Agent {
        guard let project = try database.project(id: chat.projectId) else { throw CommandFailure.notFound("The project") }
        let agent = try chatSession.ownerSession(for: chat, in: project, seeding: false).agent
        guard agent.id != nil else { throw CommandFailure.notFound("The Commander") }
        return agent
    }

    func relayPermission(_ event: GuestEvent, requestID: Int64, from daemon: DaemonID, in chat: Chat) throws {
        guard let chatId = chat.id else { return }
        if state.relays.contains(where: { $0.daemon == daemon && $0.remoteRequestID == requestID }) { return }
        let owner = try homeOwner(of: chat)
        let capability = event.capability ?? .runShell
        let record = try database.insert(PermissionRequest(
            projectId: chat.projectId, agentId: owner.id ?? 0, taskId: chatId, capability: capability,
            request: event.text, status: .pending, createdAt: event.createdAt
        ))
        try database.insert(ChatMessage(
            projectId: chat.projectId, taskId: chatId, kind: .permission, text: event.text, title: event.title, createdAt: event.createdAt,
            permissionRequestId: record.id, permissionStatus: .pending, capability: capability
        ))
        guard let localID = record.id else { return }
        state.relays.append(.init(localRequestID: localID, daemon: daemon, remoteRequestID: requestID, homeChatID: chatId))
    }

    func relayAnswer(_ request: PermissionRequest, decision: PermissionDecision) -> Bool {
        guard let id = request.id, let index = state.relays.firstIndex(where: { $0.localRequestID == id }) else { return false }
        let relay = state.relays.remove(at: index)
        let answer = FleetOwnerCommands.Permission(homeChatID: relay.homeChatID, requestID: relay.remoteRequestID, decision: decision)
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await router().send(answer, to: relay.daemon)
            } catch {
                if let chat = try? database.task(id: relay.homeChatID) {
                    note("Couldn’t send your answer to \(machineName(relay.daemon, projectId: chat.projectId)): \(error.localizedDescription)", in: chat)
                }
            }
        }
        return true
    }

    func runTool(_ name: String, arguments: JSONValue, homeChatID: Int64, caller: DaemonID?) async throws -> String {
        let chat = try requireChatOnCaller(homeChatID, caller: caller)
        guard let tool = HandoffTool(rawValue: name) else { throw CommandFailure(code: .invalidArguments, message: "Saturn has no tool “\(name)”.") }
        let message = try tool.decode(arguments)
        let owner = try homeOwner(of: chat)
        try await chatSession.driver.ensureServer()
        return try await chatSession.driver.receive(message, from: owner.id ?? 0)
    }
}
