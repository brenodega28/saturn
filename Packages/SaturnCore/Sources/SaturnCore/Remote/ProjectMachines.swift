import Foundation

@MainActor
final class ProjectMachines: ProjectMachineDirectory {
    private unowned let host: SaturnHost

    init(host: SaturnHost) {
        self.host = host
    }

    private var router: FleetRouter? { host.fleetServices.router as? FleetRouter }

    func machines(projectID: Int64) -> [ProjectMachine] {
        let links = (try? host.database.activeMachineLinks(projectId: projectID)) ?? []
        guard !links.isEmpty, let project = try? host.database.project(id: projectID) else { return [] }
        return [homeMachine(of: project)] + links.map { machine(for: $0) }
    }

    func home(ofLocalProject projectID: Int64) -> (daemon: DaemonID, projectID: Int64)? {
        guard let link = try? host.database.activeHomeLink(projectId: projectID), let daemon = link.homeDaemon else { return nil }
        return (daemon, link.homeProjectId)
    }

    func chatMachine(chatID: Int64) -> DaemonID? {
        ((try? host.database.chatMachine(chatId: chatID)) ?? nil).flatMap(DaemonID.init(uuidString:))
    }

    func setChatMachine(chatID: Int64, daemon: DaemonID?) throws {
        guard let chat = try host.database.task(id: chatID) else { throw CommandFailure.notFound("The chat") }
        guard let daemon, daemon != host.identity.id else {
            try host.database.setChatMachine(chatId: chatID, daemonId: nil)
            return
        }
        guard try host.database.activeMachineLink(projectId: chat.projectId, daemon: daemon) != nil else {
            throw CommandFailure(code: .notFound, message: "That machine isn’t linked to this project.")
        }
        try host.database.setChatMachine(chatId: chatID, daemonId: daemon.uuidString.lowercased())
    }

    func taskMachine(of task: Chat) -> TaskMachine? {
        guard let taskID = task.id, let id = (try? host.database.chatMachine(chatId: taskID))??.lowercased(), let daemon = DaemonID(uuidString: id) else { return nil }
        if daemon == host.identity.id { return TaskMachine(daemonID: id, name: host.identity.name) }
        let link = ((try? host.database.machineLinks(projectId: task.projectId)) ?? []).last { $0.daemon == daemon }
        return TaskMachine(daemonID: id, name: link?.name ?? router?.name(of: daemon) ?? id)
    }

    func markRunsHere(_ task: Chat) throws {
        guard let id = task.id, try host.database.activeHomeLink(projectId: task.projectId) != nil else { return }
        try host.database.setChatMachine(chatId: id, daemonId: host.identity.id.uuidString)
    }

    func homeMachine(of project: Project) -> ProjectMachine {
        ProjectMachine(
            daemonID: host.identity.id.uuidString.lowercased(), name: host.identity.name, path: project.path,
            memberProjectID: project.id ?? 0, isHome: true, isReachable: true
        )
    }

    func machine(for link: ProjectMachineLink, reachable: Bool? = nil) -> ProjectMachine {
        ProjectMachine(
            daemonID: link.daemonId, name: link.name, path: link.path, memberProjectID: link.memberProjectId, isHome: false,
            isReachable: link.isActive && (reachable ?? link.daemon.map { router?.isReachable($0) ?? false } ?? false), removedAt: link.removedAt
        )
    }

    func listing(of project: Project) async -> ProjectMachineList {
        guard let id = project.id else { return ProjectMachineList(home: homeMachine(of: project), machines: []) }
        let links = (try? host.database.machineLinks(projectId: id)) ?? []
        let active = links.filter(\.isActive)
        let activeDaemons = Set(active.map(\.daemonId))
        var removed: [String: ProjectMachineLink] = [:]
        for link in links where !link.isActive && !activeDaemons.contains(link.daemonId) { removed[link.daemonId] = link }
        var machines: [ProjectMachine] = []
        for link in links where link.isActive || removed[link.daemonId] == link {
            guard link.isActive, let daemon = link.daemon else {
                machines.append(machine(for: link))
                continue
            }
            machines.append(machine(for: link, reachable: await probe(daemon)))
        }
        return ProjectMachineList(home: homeMachine(of: project), machines: machines)
    }

    func probe(_ daemon: DaemonID) async -> Bool {
        guard let router else { return false }
        if router.directPeers.contains(where: { $0.id == daemon }) { return true }
        do {
            _ = try await router.send(FleetCommands.List(), to: daemon)
            return true
        } catch {
            return false
        }
    }
}
