import Foundation

extension SaturnHost {
    var fleetRouter: FleetRouter? { fleetServices.router as? FleetRouter }
    var projectMachines: ProjectMachines? { fleetServices.machines as? ProjectMachines }

    func wireProjectMachines() {
        fleetServices.router = FleetRouter(host: self)
        fleetServices.machines = ProjectMachines(host: self)
        fleet.peer = identity
        fleet.onCommand = { [unowned self] envelope in await handle(envelope) }
        mergeQueue.baseSync = BaseSync(host: self)
    }

    var baseSync: BaseSync? { mergeQueue.baseSync as? BaseSync }

    func recordRootCommit(of project: Project) async -> Project {
        guard let id = project.id, let git = git(for: project), let sha = try? await git.rootCommit(at: project.url) else { return project }
        guard sha != project.rootCommit else { return project }
        FailureLog.attempt("record the root commit of \(project.name)") { try database.setRootCommit(sha, projectId: id) }
        var updated = project
        updated.rootCommit = sha
        return updated
    }

    func registerProjectMachineCommands() {
        router.register(FleetCommands.Relay.self) { [unowned self] relay in
            guard let router = fleetRouter else { throw FleetUnreachable(daemon: relay.target).failure }
            return try await router.handleRelay(relay)
        }
        router.register(ProjectMachineCommands.AddMachine.self) { [unowned self] command in
            try await unreachableAsFailure { try await addMachine(command) }
        }
        router.register(ProjectMachineCommands.RemoveMachine.self) { [unowned self] command in
            try await unreachableAsFailure { try await removeMachine(command) }
        }
        router.register(ProjectMachineCommands.Machines.self) { [unowned self] command in
            try await unreachableAsFailure { try await machineList(command) }
        }
        router.register(ProjectMachineCommands.InspectPath.self) { [unowned self] command in
            try await inspect(path: command.path)
        }
        router.register(ProjectMachineCommands.LinkHome.self) { [unowned self] command in
            try await linkHome(command)
        }
        router.register(ProjectMachineCommands.UnlinkHome.self) { [unowned self] command in
            try unlinkHome(command)
        }
        router.register(ProjectMachineCommands.BaseAdvanced.self) { [unowned self] command in
            let source = try requireActiveMachine(of: command.homeProjectID)
            guard let baseSync else { return Done() }
            await baseSync.fanOut(homeProjectID: command.homeProjectID, base: command.base, sha: command.sha, from: source)
            return Done()
        }
        router.register(ProjectMachineCommands.PullBase.self) { [unowned self] command in
            try requireHomeCaller(ofMember: command.projectID)
            guard let baseSync else { return PullOutcome(pulled: false, reason: "\(identity.name) can’t sync its base right now.") }
            return try await baseSync.pull(projectID: command.projectID, base: command.base, sha: command.sha)
        }
        router.register(ProjectMachineCommands.SyncNote.self) { [unowned self] command in
            _ = try requireActiveMachine(of: command.homeProjectID)
            baseSync?.postLocally(command.text, projectId: command.homeProjectID)
            return Done()
        }
    }

    private func unreachableAsFailure<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let unreachable as FleetUnreachable {
            throw unreachable.failure
        }
    }

    private func requireRouter() throws -> FleetRouter {
        guard let router = fleetRouter else { throw CommandFailure(code: .failed, message: "\(identity.name) can’t route fleet commands right now.") }
        return router
    }

    private func requireActiveMachine(of homeProjectID: Int64) throws -> DaemonID {
        guard let caller = CommandCaller.clientID, try database.activeMachineLink(projectId: homeProjectID, daemon: caller) != nil else {
            throw CommandFailure(code: .forbidden, message: "Only a machine linked to this project can do that.")
        }
        return caller
    }

    private func requireHomeCaller(ofMember projectID: Int64) throws {
        guard let home = try database.activeHomeLink(projectId: projectID), let caller = CommandCaller.clientID, home.homeDaemon == caller else {
            throw CommandFailure(code: .forbidden, message: "Only the project’s home machine can do that.")
        }
    }

    private func addMachine(_ command: ProjectMachineCommands.AddMachine) async throws -> AddedMachine {
        let project = try requireProject(command.projectID)
        guard try database.activeHomeLink(projectId: command.projectID) == nil else {
            throw CommandFailure(code: .alreadyLinked, message: "\(project.name) on \(identity.name) is already a machine of another project. Add machines from its home instead.")
        }
        guard project.host == nil else {
            throw CommandFailure(code: .failed, message: "\(project.name) is opened over SSH. Open it on its own daemon to add machines.")
        }
        let router = try requireRouter()
        let target = try await resolveMachine(command.machine)
        guard target != identity.id else {
            throw CommandFailure(code: .alreadyLinked, message: "\(identity.name) is already \(project.name)’s home.")
        }
        if try database.activeMachineLink(projectId: command.projectID, daemon: target) != nil {
            throw CommandFailure(code: .alreadyLinked, message: "\(router.name(of: target) ?? "That machine") is already linked to \(project.name).")
        }
        let inspection = try await router.send(ProjectMachineCommands.InspectPath(path: command.path), to: target)
        let homeRoot = try await rootCommit(of: project)
        guard inspection.rootCommit == homeRoot else {
            throw CommandFailure(
                code: .differentHistory,
                message: "\(inspection.path) on \(inspection.machineName) starts at commit \(inspection.rootCommit), but \(project.name) starts at \(homeRoot). They aren’t the same repository."
            )
        }
        guard inspection.linkedHome == nil || (inspection.linkedHome == identity.id && inspection.linkedHomeProjectID == command.projectID) else {
            throw CommandFailure(code: .alreadyLinked, message: "\(inspection.path) on \(inspection.machineName) already belongs to another project’s machines.")
        }
        guard !inspection.hasMachines else {
            throw CommandFailure(code: .alreadyLinked, message: "\(inspection.path) on \(inspection.machineName) is the home of its own machines.")
        }
        let linked = try await router.send(
            ProjectMachineCommands.LinkHome(path: inspection.path, homeDaemonID: identity.id, homeProjectID: command.projectID, rootCommit: homeRoot), to: target
        )
        do {
            let link = try database.insert(ProjectMachineLink(
                projectId: command.projectID, daemonId: target.uuidString, memberProjectId: linked.memberProjectID, path: linked.path, name: inspection.machineName
            ))
            publishLive()
            return AddedMachine(machine: projectMachines?.machine(for: link, reachable: true) ?? ProjectMachine(
                daemonID: link.daemonId, name: link.name, path: link.path, memberProjectID: link.memberProjectId, isHome: false, isReachable: true
            ))
        } catch {
            _ = try? await router.send(ProjectMachineCommands.UnlinkHome(memberProjectID: linked.memberProjectID, homeProjectID: command.projectID), to: target)
            throw error
        }
    }

    private func rootCommit(of project: Project) async throws -> String {
        if let sha = project.rootCommit { return sha }
        guard let sha = await recordRootCommit(of: project).rootCommit else {
            throw CommandFailure(code: .notARepository, message: "\(project.path) on \(identity.name) has no commits yet.")
        }
        return sha
    }

    private func resolveMachine(_ spec: ProjectMachineCommands.MachineSpec) async throws -> DaemonID {
        if let daemon = spec.daemonID { return daemon }
        if let destination = spec.destination { return try await resolveMachine(destination: destination) }
        guard spec.local == true else {
            throw CommandFailure(code: .invalidArguments, message: "Say which machine to add: this Mac or an SSH destination.")
        }
        let router = try requireRouter()
        if let caller = CommandCaller.clientID, caller != identity.id, router.directPeers.contains(where: { $0.id == caller }) { return caller }
        return identity.id
    }

    private func resolveMachine(destination input: String) async throws -> DaemonID {
        let destination: String
        do {
            destination = try SSHDestination.normalize(input)
        } catch {
            throw CommandFailure(code: .invalidArguments, message: error.localizedDescription)
        }
        let router = try requireRouter()
        if let daemon = connectedDaemon(destination: destination) { return daemon }
        for peer in router.directPeers {
            let statuses = (try? await router.send(FleetCommands.List(), to: peer.id)) ?? []
            if let daemon = statuses.first(where: { $0.destination == destination && $0.state == .connected })?.daemon { return daemon }
        }
        let registered = fleet.link(destination: destination) == nil
        if registered { _ = try fleet.register(destination) }
        for _ in 0..<150 {
            if let daemon = connectedDaemon(destination: destination) { return daemon }
            try await Task.sleep(for: .milliseconds(100))
        }
        if registered { try? fleet.unregister(destination) }
        throw CommandFailure(code: .unreachable, message: "\(SSHDestination.displayName(destination)) is unreachable. Check that Saturn is running there.")
    }

    private func connectedDaemon(destination: String) -> DaemonID? {
        guard let client = try? fleet.connectedClient(destination: destination) else { return nil }
        return client.identity?.id
    }

    private func inspect(path: String) async throws -> PathInspection {
        guard let git else { throw CommandFailure(code: .failed, message: "Saturn couldn’t find git on \(identity.name).") }
        let root: URL
        let sha: String
        do {
            root = try await git.repositoryRoot(containing: URL(filePath: path, directoryHint: .isDirectory))
            sha = try await git.rootCommit(at: root)
        } catch {
            throw CommandFailure(code: .notARepository, message: "\(path) on \(identity.name) isn’t a git repository with commits.")
        }
        let standardized = root.standardizedFileURL.path
        let existing = try database.localProject(path: standardized)
        let home = try existing?.id.flatMap { try database.activeHomeLink(projectId: $0) }
        let hasMachines = try existing?.id.map { try !database.activeMachineLinks(projectId: $0).isEmpty } ?? false
        return PathInspection(
            path: standardized, rootCommit: sha, machineName: identity.name, linkedHome: home?.homeDaemon, linkedHomeProjectID: home?.homeProjectId,
            hasMachines: hasMachines
        )
    }

    private func linkHome(_ command: ProjectMachineCommands.LinkHome) async throws -> LinkedHome {
        guard let caller = CommandCaller.clientID, caller == command.homeDaemonID, caller != identity.id else {
            throw CommandFailure(code: .forbidden, message: "Only the project’s home machine can link this machine.")
        }
        let inspection = try await inspect(path: command.path)
        guard inspection.rootCommit == command.rootCommit else {
            throw CommandFailure(
                code: .differentHistory,
                message: "\(inspection.path) on \(identity.name) starts at commit \(inspection.rootCommit), but the home project starts at \(command.rootCommit)."
            )
        }
        let project = try database.openProject(at: URL(filePath: inspection.path, directoryHint: .isDirectory))
        guard let id = project.id else { throw CommandFailure.notFound("The project") }
        if let home = try database.activeHomeLink(projectId: id) {
            guard home.homeDaemon == caller, home.homeProjectId == command.homeProjectID else {
                throw CommandFailure(code: .alreadyLinked, message: "\(inspection.path) on \(identity.name) already belongs to another project’s machines.")
            }
            return LinkedHome(memberProjectID: id, path: inspection.path)
        }
        guard try database.activeMachineLinks(projectId: id).isEmpty else {
            throw CommandFailure(code: .alreadyLinked, message: "\(inspection.path) on \(identity.name) is the home of its own machines.")
        }
        try database.ensureMainChat(projectId: id)
        try database.setRootCommit(inspection.rootCommit, projectId: id)
        try database.insert(ProjectHomeLink(projectId: id, homeDaemonId: caller.uuidString, homeProjectId: command.homeProjectID))
        publishLive()
        return LinkedHome(memberProjectID: id, path: inspection.path)
    }

    private func unlinkHome(_ command: ProjectMachineCommands.UnlinkHome) throws -> Done {
        guard let home = try database.activeHomeLink(projectId: command.memberProjectID) else { return Done() }
        guard let caller = CommandCaller.clientID, home.homeDaemon == caller, home.homeProjectId == command.homeProjectID else {
            throw CommandFailure(code: .forbidden, message: "Only the project’s home machine can unlink this machine.")
        }
        try database.unlinkHome(projectId: command.memberProjectID)
        publishLive()
        return Done()
    }

    private func removeMachine(_ command: ProjectMachineCommands.RemoveMachine) async throws -> Done {
        let router = try requireRouter()
        if let home = try database.activeHomeLink(projectId: command.projectID), let daemon = home.homeDaemon {
            return try await router.send(ProjectMachineCommands.RemoveMachine(projectID: home.homeProjectId, daemonID: command.daemonID), to: daemon)
        }
        let project = try requireProject(command.projectID)
        guard let daemon = DaemonID(uuidString: command.daemonID) else {
            throw CommandFailure(code: .invalidArguments, message: "\(command.daemonID) isn’t a daemon id.")
        }
        guard daemon != identity.id else {
            throw CommandFailure(code: .isHome, message: "\(identity.name) is \(project.name)’s home, so it can’t be removed.")
        }
        guard let link = try database.activeMachineLink(projectId: command.projectID, daemon: daemon), let linkID = link.id else {
            throw CommandFailure(code: .notFound, message: "That machine isn’t linked to \(project.name).")
        }
        do {
            _ = try await router.send(ProjectMachineCommands.UnlinkHome(memberProjectID: link.memberProjectId, homeProjectID: command.projectID), to: daemon)
        } catch {
            baseSync?.postLocally(
                "Removed \(link.name) from \(project.name), but couldn’t reach it to unlink its copy there. Saturn ignores that copy from now on.",
                projectId: command.projectID
            )
        }
        await switchChatsHome(projectId: command.projectID, from: link.daemonId)
        try database.removeMachineLink(id: linkID)
        try database.moveChatsHome(projectId: command.projectID, from: link.daemonId)
        publishLive()
        return Done()
    }

    private func switchChatsHome(projectId: Int64, from daemonId: String) async {
        for chatID in (try? database.chatIDs(projectId: projectId, onMachine: daemonId)) ?? [] {
            guard let args = try? CommandCoding.encoder.encode(ChatHomeSwitch(chatID: chatID)) else { continue }
            _ = await handle(CommandEnvelope(name: ChatHomeSwitch.command, args: args))
        }
    }

    private func machineList(_ command: ProjectMachineCommands.Machines) async throws -> ProjectMachineList {
        if let home = try database.activeHomeLink(projectId: command.projectID), let daemon = home.homeDaemon {
            return try await requireRouter().send(ProjectMachineCommands.Machines(projectID: home.homeProjectId), to: daemon)
        }
        let project = try requireProject(command.projectID)
        guard let machines = projectMachines else { return ProjectMachineList(home: ProjectMachine(
            daemonID: identity.id.uuidString.lowercased(), name: identity.name, path: project.path, memberProjectID: command.projectID, isHome: true, isReachable: true
        ), machines: []) }
        return await machines.listing(of: project)
    }
}

private struct ChatHomeSwitch: Encodable {
    static let command = "chat.setMachine"
    var chatID: Int64
}
