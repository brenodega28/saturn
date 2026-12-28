import SaturnCore
import Foundation

extension DaemonWorkspace {
    func refreshProjectMachines() async {
        guard isConnected else { return }
        for project in openProjects where !project.isGlobal {
            guard let id = project.id, let list = try? await send(ProjectMachineCommands.Machines(projectID: id)) else { continue }
            if projectMachines[id] != list { projectMachines[id] = list }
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
        guard let id = chat.id else { return nil }
        return (try? database.chatMachine(chatId: id)) ?? nil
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

    func machineLabel(of task: Chat) -> String? {
        guard let daemonID = chatMachineChoice(task), let project = openProjects.first(where: { $0.id == task.projectId }) else { return nil }
        return machines(in: project)?.awayMachine(daemonID)?.name
    }
}
