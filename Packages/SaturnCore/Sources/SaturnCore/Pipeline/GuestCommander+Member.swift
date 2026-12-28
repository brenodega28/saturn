import Foundation

extension GuestCommander {
    func runTurn(_ turn: FleetOwnerCommands.Turn, caller: DaemonID?) async throws {
        guard let caller, caller == turn.homeDaemon, directory?.home(ofLocalProject: turn.memberProjectID)?.daemon == caller else {
            throw CommandFailure(code: .forbidden, message: "Only the home machine of this project can run its Commander here.")
        }
        guard let project = try database.project(id: turn.memberProjectID), project.isOpen, !project.isRemote, !project.isGlobal else {
            throw CommandFailure(code: .failed, message: "Project \(turn.memberProjectID) isn’t open on \(identity.name). Open it there first.")
        }
        try await chatSession.driver.ensureServer()
        installForwarder()
        let chat = try guestChat(for: turn, in: project)
        let session = try chatSession.ownerSession(for: chat, in: project, seeding: false)
        session.send(Self.replayPrompt(turn.history, from: turn.homeName) + turn.text, images: turn.attachments.filter(\.isImage))
    }

    func guestChat(for turn: FleetOwnerCommands.Turn, in project: Project) throws -> Chat {
        let live = state.links.first { $0.homeDaemon == turn.homeDaemon && $0.homeChatID == turn.homeChatID && !$0.ending }
        if let live, turn.history.isEmpty, var chat = try database.task(id: live.guestChatID) {
            if chat.planMode != turn.planMode || chat.grillLevel != turn.grillLevel {
                chat.planMode = turn.planMode
                chat.grillLevel = turn.grillLevel
                try database.save(chat)
            }
            return chat
        }
        if let live { endGuest(live) }
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        let now = Date()
        let chat = try database.insert(Chat(
            projectId: projectId, title: "\(turn.chatTitle ?? "Commander") · from \(turn.homeName ?? "another machine")", body: "",
            source: .chat, status: .incoming, closedAt: now, closeReason: .archived, chatModel: turn.chatModel,
            planMode: turn.planMode, grillLevel: turn.grillLevel, kind: .chat, createdAt: now, updatedAt: now
        ))
        guard let chatId = chat.id else { throw CommandFailure.notFound("The guest chat") }
        state.links.append(.init(homeDaemon: turn.homeDaemon, homeChatID: turn.homeChatID, guestChatID: chatId))
        return chat
    }

    func endGuest(_ link: GuestCommanderState.GuestLink) {
        let session = (try? database.chatOwner(taskId: link.guestChatID)).flatMap { $0 }.flatMap { runtime.session(for: $0) }
        guard let session, session.isRunning || session.isQueued else {
            session?.startNewSession()
            state.links.removeAll { $0.guestChatID == link.guestChatID }
            return
        }
        guard let index = state.links.firstIndex(where: { $0.guestChatID == link.guestChatID }) else { return }
        state.links[index].ending = true
    }

    func end(_ command: FleetOwnerCommands.End, caller: DaemonID?) throws {
        guard let caller, caller == command.homeDaemon else {
            throw CommandFailure(code: .forbidden, message: "Only the home machine can end its Commander here.")
        }
        for link in state.links where link.homeDaemon == caller && link.homeChatID == command.homeChatID {
            endGuest(link)
        }
    }

    func answer(_ command: FleetOwnerCommands.Permission, caller: DaemonID?) throws {
        guard let caller, let link = state.links.first(where: { $0.homeDaemon == caller && $0.homeChatID == command.homeChatID }),
              let request = try database.permissionRequest(id: command.requestID), request.taskId == link.guestChatID else {
            throw CommandFailure.notFound("The permission request")
        }
        try runtime.answerPermission(requestId: command.requestID, decision: command.decision)
    }

    public func isGuestChat(_ chatId: Int64) -> Bool {
        state.links.contains { $0.guestChatID == chatId }
    }

    func guestLink(of agent: Agent) -> GuestCommanderState.GuestLink? {
        guard agent.ownsChat, let chatId = agent.taskId else { return nil }
        return state.links.first { $0.guestChatID == chatId }
    }

    func emit(_ event: GuestEvent, for link: GuestCommanderState.GuestLink) {
        guard let router = services.router else { return }
        let previous = outbox[link.guestChatID]
        let command = FleetOwnerCommands.Event(homeChatID: link.homeChatID, event: event)
        outbox[link.guestChatID] = Task {
            await previous?.value
            _ = try? await router.send(command, to: link.homeDaemon)
        }
    }

    func guestReplied(_ agent: Agent, reply: String) {
        guard let link = guestLink(of: agent) else { return }
        emit(GuestEvent(kind: .reply, text: reply), for: link)
    }

    func guestCalled(_ agent: Agent, call: ToolCall) {
        guard let link = guestLink(of: agent), !call.name.hasPrefix("mcp__\(HandoffTool.serverName)__") else { return }
        emit(GuestEvent(kind: .activity, text: Self.activity(call)), for: link)
    }

    static func activity(_ call: ToolCall) -> String {
        let input = call.input
        if let command = input["command"]?.string { return "Ran `\(command.prefix(200))`" }
        if let path = input["file_path"]?.string ?? input["path"]?.string { return "\(call.name) \(path)" }
        if let pattern = input["pattern"]?.string { return "\(call.name) `\(pattern.prefix(200))`" }
        return "Used \(call.name)"
    }

    func guestAsked(_ request: PermissionRequest, by agent: Agent) {
        guard let link = guestLink(of: agent), let id = request.id else { return }
        emit(GuestEvent(
            kind: .permission, text: request.request, title: database.displayName(of: agent), requestID: id, capability: request.capability
        ), for: link)
    }

    func turnEnded(_ session: AgentSession) {
        let agent = session.agent
        if let link = guestLink(of: agent) {
            emit(GuestEvent(kind: .turnEnded), for: link)
            if link.ending {
                session.startNewSession()
                state.links.removeAll { $0.guestChatID == link.guestChatID }
            }
            return
        }
        guard agent.ownsChat, let chatId = agent.taskId, state.homeSessionEnds.contains(chatId) else { return }
        state.homeSessionEnds.removeAll { $0 == chatId }
        session.startNewSession()
    }

    func installForwarder() {
        runtime.mcpServer?.setToolForwarder { [weak self] agentID, tool, arguments in
            try await self?.forward(agentID: agentID, tool: tool, arguments: arguments)
        }
    }

    func forward(agentID: Int64, tool: HandoffTool, arguments: JSONValue) async throws -> String? {
        guard tool != .openWorktree, let agent = try? database.agent(id: agentID), let link = guestLink(of: agent) else { return nil }
        let command = FleetOwnerCommands.Tool(homeChatID: link.homeChatID, tool: tool.rawValue, arguments: arguments)
        return try await router().send(command, to: link.homeDaemon)
    }
}
