import SaturnCore
import Foundation

extension DaemonWorkspace {
    func refreshProjectMachines() async {
        guard isConnected else { return }
        for project in openProjects where !project.isGlobal {
            guard let id = project.id, let list = try? await send(ProjectMachineCommands.List(projectID: id)) else { continue }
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

    func chatMachine(_ chat: Chat?, in project: Project) -> ProjectMachine? {
        guard let list = machines(in: project) else { return nil }
        let choice = chat?.id.flatMap { chatMachineChoices[$0] }
        return list.machine(choice) ?? list.home
    }

    func awayMachine(of chat: Chat?, in project: Project) -> ProjectMachine? {
        guard let chat, chat.isMainChat, let list = machines(in: project) else { return nil }
        return list.awayMachine(chat.id.flatMap { chatMachineChoices[$0] })
    }

    func setChatMachine(_ machine: ProjectMachine, for chat: Chat?) {
        guard let chatID = chat?.id else { return }
        let previous = chatMachineChoices[chatID]
        chatMachineChoices[chatID] = machine.isHome ? nil : machine.daemonID
        Task {
            do {
                try await send(ProjectMachineCommands.SetChatMachine(chatID: chatID, daemonID: machine.isHome ? nil : machine.daemonID))
            } catch {
                chatMachineChoices[chatID] = previous
                alert = AppAlert(title: "Couldn’t change the chat’s machine", message: error.localizedDescription)
            }
        }
    }

    func addMachine(to project: Project, target: MachineTarget, path: String) async throws {
        guard let id = project.id else { return }
        _ = try await send(ProjectMachineCommands.Add(projectID: id, machine: target, path: path))
        await refreshProjectMachines()
    }

    func removeLinkedMachine(_ machine: ProjectMachine, from project: Project) {
        guard let id = project.id, !machine.isHome else { return }
        Task {
            do {
                try await send(ProjectMachineCommands.Remove(projectID: id, daemonID: machine.daemonID))
                chatMachineChoices = chatMachineChoices.filter { $0.value != machine.daemonID }
                await refreshProjectMachines()
            } catch {
                alert = AppAlert(title: "Couldn’t remove the machine", message: error.localizedDescription)
            }
        }
    }

    func machineLabel(of task: Chat) -> String? {
        task.id.flatMap { taskMachineNames[$0] }
    }
}
