import SaturnCore
import Foundation

extension DaemonWorkspace {
    func scheduleRefreshProjectMachines() {
        guard isConnected else { return }
        if projectMachinesRefreshTask != nil {
            projectMachinesRefreshPending = true
            return
        }
        projectMachinesRefreshPending = false
        projectMachinesRefreshTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                await self.refreshProjectMachines()
                guard self.projectMachinesRefreshPending, !Task.isCancelled else { break }
                self.projectMachinesRefreshPending = false
            }
            self?.projectMachinesRefreshTask = nil
        }
    }

    func refreshProjectMachines() async {
        guard isConnected else { return }
        let projectIDs = openProjects.filter { !$0.isGlobal }.compactMap(\.id)
        guard !projectIDs.isEmpty else { return }
        let limit = 6
        await withTaskGroup(of: (Int64, ProjectMachineList?).self) { group in
            var index = 0
            func enqueue(_ id: Int64) {
                group.addTask { [weak self] in
                    guard let self, !Task.isCancelled else { return (id, nil) }
                    let list = try? await self.send(ProjectMachineCommands.Machines(projectID: id))
                    return (id, list)
                }
            }
            while index < min(limit, projectIDs.count) {
                enqueue(projectIDs[index])
                index += 1
            }
            while let (id, list) = await group.next() {
                if let list, projectMachines[id] != list { projectMachines[id] = list }
                if !Task.isCancelled, index < projectIDs.count {
                    enqueue(projectIDs[index])
                    index += 1
                }
            }
        }
    }

    func machines(in project: Project) -> ProjectMachineList? {
        project.id.flatMap { projectMachines[$0] }
    }

    var linkedMemberKeys: Set<String> {
        var keys: Set<String> = []
        for list in projectMachines.values {
            for machine in list.active where !machine.isHome {
                keys.insert(Self.memberKey(daemon: machine.daemonID, projectID: machine.memberProjectID))
            }
        }
        return keys
    }

    static func memberKey(daemon: String, projectID: Int64) -> String {
        "\(daemon.lowercased())/\(projectID)"
    }

    func isLinkedMember(_ project: Project) -> Bool {
        guard let id = project.id else { return false }
        return app.linkedMemberKeys.contains(Self.memberKey(daemon: self.id.uuidString, projectID: id))
    }

    func chatMachineChoice(_ chat: Chat?) -> String? {
        guard let chat else { return nil }
        if let id = chat.id, let override = chatMachineOverrides[id] { return override }
        return chat.machineDaemonId
    }

    func chatMachine(_ chat: Chat?, in project: Project) -> ProjectMachine? {
        guard let list = machines(in: project) else { return nil }
        return list.machine(chatMachineChoice(chat)) ?? list.home
    }

    func awayMachine(of chat: Chat?, in project: Project) -> ProjectMachine? {
        guard let chat, chat.isMainChat, let list = machines(in: project) else { return nil }
        return list.awayMachine(chatMachineChoice(chat))
    }

    func setChatMachine(_ machine: ProjectMachine, for chat: Chat?) {
        guard let chatID = chat?.id else { return }
        let previous = chatMachineOverrides[chatID]
        let target = machine.isHome ? nil : machine.daemonID
        chatMachineOverrides[chatID] = .some(target)
        Task {
            do {
                try await send(ChatMachineCommands.SetChatMachine(chatID: chatID, daemonID: target))
            } catch {
                chatMachineOverrides[chatID] = previous
                alert = AppAlert(title: "Couldn’t change the chat’s machine", message: error.localizedDescription)
            }
        }
    }

    func addMachine(to project: Project, target: ProjectMachineCommands.MachineSpec, path: String) async throws {
        guard let id = project.id else { return }
        _ = try await send(ProjectMachineCommands.AddMachine(projectID: id, machine: target, path: path))
        await refreshProjectMachines()
    }

    func removeLinkedMachine(_ machine: ProjectMachine, from project: Project) {
        guard let id = project.id, !machine.isHome else { return }
        Task {
            do {
                try await send(ProjectMachineCommands.RemoveMachine(projectID: id, daemonID: machine.daemonID))
                chatMachineOverrides = chatMachineOverrides.filter { $0.value != machine.daemonID }
                await refreshProjectMachines()
            } catch {
                alert = AppAlert(title: "Couldn’t remove the machine", message: error.localizedDescription)
            }
        }
    }

    func machineLabel(of task: Chat, in project: Project) -> String? {
        guard let daemonID = chatMachineChoice(task) else { return nil }
        return machines(in: project)?.awayMachine(daemonID)?.name
    }

    func machineLabel(of task: Chat) -> String? {
        guard let daemonID = chatMachineChoice(task), let project = openProjects.first(where: { $0.id == task.projectId }) else { return nil }
        return machines(in: project)?.awayMachine(daemonID)?.name
    }
}
