import Foundation

@MainActor
public protocol RemoteTaskRouting: AnyObject {
    func remoteTaskLines(originChatId: Int64) async -> [String]
    func messageRemoteTask(_ taskId: Int64, daemon: DaemonID, originChatId: Int64, message: String) async throws -> String
    func remoteTarget(_ reference: String?, local: [Project]) throws -> Project?
    func remoteProjectListings() -> [ProjectListing]
    func createTask(
        spec markdown: String, workers: [SpecWorker]?, projectId: Int64, projectName: String, destination: String, originChat: Chat
    ) async throws -> RemoteTaskRef
}

@MainActor
public final class RemoteTaskReports {
    let fleet: FleetBridge
    let database: AppDatabase
    let origin: DaemonIdentity
    let relay: any ChatRouting
    weak var chatSession: ChatSession?
    weak var guest: GuestCommander?
    private var syncing: Set<String> = []
    private var resync: Set<String> = []

    init(fleet: FleetBridge, database: AppDatabase, origin: DaemonIdentity, relay: any ChatRouting, chatSession: ChatSession) {
        self.fleet = fleet
        self.database = database
        self.origin = origin
        self.relay = relay
        self.chatSession = chatSession
    }

    public func createTask(
        spec markdown: String, workers: [SpecWorker]?, projectId: Int64, projectName: String, destination: String, originChat: Chat
    ) async throws -> RemoteTaskRef {
        guard let chatId = originChat.id else { throw CommandFailure.notFound("The Commander chat") }
        let command = ChatCommands.CreateTaskFromSpec(
            projectId: projectId, spec: markdown, workers: workers,
            origin: TaskOriginRef(daemon: origin.id, chatId: chatId, name: "\(originChat.title) on \(origin.name)")
        )
        let created = try await fleet.send(command, to: destination)
        let daemon = try fleet.connectedClient(destination: destination).identity?.id
        guard let daemon else { throw FleetUnreachable(host: SSHDestination.displayName(destination)) }
        let title = created.title ?? (try? SpecDocument(markdown: markdown).title) ?? "Task \(created.taskId)"
        let ref = try database.insert(RemoteTaskRef(
            destination: destination, daemonId: daemon.uuidString, remoteTaskId: created.taskId, remoteProjectId: projectId,
            projectName: projectName, title: title, originChatId: chatId
        ))
        try database.insert(ChatMessage(projectId: originChat.projectId, taskId: chatId, kind: .note, text: ref.crossDaemonTask.createdNote, createdAt: .now))
        return ref
    }

    func sync(_ destination: String) async {
        guard syncing.insert(destination).inserted else {
            resync.insert(destination)
            return
        }
        defer { syncing.remove(destination) }
        repeat {
            resync.remove(destination)
            await syncOnce(destination)
        } while resync.contains(destination)
    }

    private func syncOnce(_ destination: String) async {
        let refs = ((try? database.remoteTasks(destination: destination)) ?? []).filter { $0.createdAt > .now.addingTimeInterval(-30 * 86_400) }
        guard !refs.isEmpty,
              let summaries = try? await fleet.send(ChatCommands.TaskSummaries(taskIds: refs.map(\.remoteTaskId)), to: destination) else { return }
        let byTask = Dictionary(summaries.map { ($0.taskId, $0) }, uniquingKeysWith: { first, _ in first })
        for ref in refs {
            guard let refId = ref.id, let summary = byTask[ref.remoteTaskId],
                  let current = try? database.remoteTask(daemonId: DaemonID(uuidString: ref.daemonId) ?? origin.id, taskId: ref.remoteTaskId),
                  current.lastState != summary.report else { continue }
            if let state = summary.report.flatMap(TaskReportState.init(rawValue:)) {
                var retitled = current
                retitled.title = summary.title
                retitled.crossDaemonTask.report(state, database: database, chatSession: chatSession)
            }
            try? database.setRemoteTaskState(id: refId, state: summary.report)
        }
    }
}

extension RemoteTaskReports: RemoteTaskRouting {
    public func remoteTaskLines(originChatId: Int64) async -> [String] {
        let refs = (try? database.remoteTasks(originChatId: originChatId)) ?? []
        var lines = await guest?.taskLines(originChatId: originChatId) ?? []
        for destination in refs.map(\.destination).uniqued() {
            let hosted = refs.filter { $0.destination == destination }
            let summaries = try? await fleet.send(ChatCommands.TaskSummaries(taskIds: hosted.map(\.remoteTaskId)), to: destination)
            lines += hosted.map { $0.crossDaemonTask.line(from: summaries) }
        }
        return lines
    }

    public func messageRemoteTask(_ taskId: Int64, daemon: DaemonID, originChatId: Int64, message: String) async throws -> String {
        if let sent = try await guest?.messageTask(taskId, daemon: daemon, originChatId: originChatId, message: message) { return sent }
        guard let ref = try database.remoteTask(daemonId: daemon, taskId: taskId), ref.originChatId == originChatId else {
            throw HandoffError.notAllowed("Task \(taskId) on daemon \(daemon.uuidString.lowercased()) isn’t a task of this Commander chat. Use list_tasks to see yours.")
        }
        do {
            _ = try await fleet.send(ChatCommands.MessageTask(taskId: taskId, message: message), to: ref.destination)
        } catch let error as FleetUnreachable {
            throw HandoffError.notAllowed("\(error.host) is unreachable, so the message wasn’t sent. Try again once it reconnects.")
        }
        return "Sent to the Pilot of task \(taskId) “\(ref.title)” on \(ref.hostName)."
    }
}

extension RemoteTaskReports {
    func remoteProjects() -> [Project] {
        fleet.statuses.flatMap { status -> [Project] in
            guard let database = fleet.link(destination: status.destination)?.client.database else { return [] }
            return ((try? database.openProjects()) ?? []).filter { !$0.isRemote }.map { project in
                var project = project
                project.host = status.destination
                return project
            }
        }
    }

    public func remoteProjectListings() -> [ProjectListing] {
        remoteProjects().map { project in
            var listing = ProjectListing(project)
            listing.host = project.host.map(SSHDestination.displayName)
            return listing
        }
    }

    public func remoteTarget(_ reference: String?, local: [Project]) throws -> Project? {
        guard let reference = reference?.trimmingCharacters(in: .whitespacesAndNewlines), !reference.isEmpty else { return nil }
        let projects = remoteProjects()
        if let at = reference.firstIndex(of: "@") {
            let name = String(reference[..<at])
            let hostText = String(reference[reference.index(after: at)...])
            if let destination = fleet.statuses.map(\.destination).first(where: { Self.names($0, hostText) }) {
                let hosted = projects.filter { $0.host == destination }
                guard fleet.link(destination: destination)?.client.database != nil else {
                    throw HandoffError.notAllowed("\(SSHDestination.displayName(destination)) is unreachable — reconnect it and draft the spec again.")
                }
                if let match = hosted.first(where: { String($0.id ?? -1) == name || $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return match }
                throw HandoffError.notAllowed("There’s no open project “\(name)” on \(SSHDestination.displayName(destination)). " + Self.list(hosted))
            }
        }
        if local.contains(where: { String($0.id ?? -1) == reference || $0.name.caseInsensitiveCompare(reference) == .orderedSame }) { return nil }
        let named = projects.filter { $0.name.caseInsensitiveCompare(reference) == .orderedSame }
        guard named.count <= 1 else {
            throw HandoffError.notAllowed("“\(reference)” is open on several hosts. Pass one of: " + named.map(Self.reference).joined(separator: ", ") + ".")
        }
        return named.first
    }

    static func names(_ destination: String, _ text: String) -> Bool {
        destination.caseInsensitiveCompare(text) == .orderedSame || SSHDestination.displayName(destination).caseInsensitiveCompare(text) == .orderedSame
    }

    static func reference(_ project: Project) -> String {
        "\(project.name)@\(project.host.map(SSHDestination.displayName) ?? "")"
    }

    static func list(_ projects: [Project]) -> String {
        projects.isEmpty ? "No projects are open there." : "Open projects there: " + projects.map(reference).joined(separator: ", ") + "."
    }
}

extension RemoteTaskReports: ChatRouting {
    public func readChat(_ request: ChatReadRequest, on daemon: DaemonID) async throws -> String {
        if let text = try await guest?.readChat(request, on: daemon) { return text }
        guard let link = fleet.link(daemon: daemon) else { return try await relay.readChat(request, on: daemon) }
        var forwarded = request
        forwarded.daemon = nil
        return try await fleet.send(ChatCommands.Read(request: forwarded), to: link.destination)
    }
}

extension TaskSeed {
    static func originTitle(_ origin: TaskOrigin) -> String {
        origin.daemonName ?? "a Commander on daemon \(origin.daemonId.lowercased())"
    }

    static func note(origin: TaskOrigin, brief: String) -> String {
        let body = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Task started from “\(originTitle(origin))” — \(origin.link)" + (body.isEmpty ? "" : "\n\n\(body)")
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
