import Foundation

extension GuestCommander {
    typealias MachineTask = GuestCommanderState.MachineTask

    func taskMachine(ofChat chatId: Int64) throws -> (daemon: DaemonID, machine: ProjectMachine)? {
        guard let daemon = remoteDaemon(ofChat: chatId), let chat = try database.task(id: chatId) else { return nil }
        guard let machine = machine(daemon, projectId: chat.projectId) else {
            throw HandoffError.notAllowed(GuestCommanderError.unknownMachine(daemon.uuidString.lowercased()).localizedDescription)
        }
        guard machine.removedAt == nil else {
            throw HandoffError.notAllowed("\(machine.name) was removed from this project, so Saturn can’t create tasks there. Switch the chat to another machine first.")
        }
        return (daemon, machine)
    }

    func createTask(spec markdown: String, workers: [SpecWorker]?, chat: Chat, on daemon: DaemonID, machine: ProjectMachine) async throws -> MachineTask {
        guard let chatId = chat.id else { throw HandoffError.notAllowed("The Commander chat is gone.") }
        let command = ChatCommands.CreateTaskFromSpec(
            projectId: machine.memberProjectID, spec: markdown, workers: workers,
            origin: TaskOriginRef(daemon: identity.id, chatId: chatId, name: "\(chat.title) on \(identity.name)")
        )
        let created: CreatedTask
        do {
            created = try await router().send(command, to: daemon)
        } catch {
            throw HandoffError.notAllowed("\(machine.name) couldn’t create the task: \(error.localizedDescription)")
        }
        let title = created.title ?? (try? SpecDocument(markdown: markdown).title) ?? "Task \(created.taskId)"
        let task = MachineTask(
            daemon: daemon, homeProjectID: chat.projectId, memberProjectID: machine.memberProjectID, taskID: created.taskId, title: title,
            originChatID: chatId, machineName: machine.name, projectName: (try? database.project(id: chat.projectId))??.name ?? "", createdAt: .now
        )
        state.machineTasks.append(task)
        note(Self.crossDaemonTask(task, machine: task.machineName).createdNote, in: chat)
        return task
    }

    func isRemoved(_ task: MachineTask) -> Bool {
        guard let machine = machine(task.daemon, projectId: task.homeProjectID) else { return true }
        return machine.removedAt != nil
    }

    func currentName(_ task: MachineTask) -> String {
        machine(task.daemon, projectId: task.homeProjectID)?.name ?? task.machineName
    }

    static func crossDaemonTask(_ task: MachineTask, machine name: String) -> CrossDaemonTask {
        CrossDaemonTask(
            daemon: task.daemon.uuidString.lowercased(), taskID: task.taskID, originChatID: task.originChatID, title: task.title,
            label: "in \(task.projectName) · \(name)", machine: name, runsOn: name, lastState: task.lastState
        )
    }

    func taskLines(originChatId: Int64) async -> [String] {
        let tasks = state.machineTasks.filter { $0.originChatID == originChatId }
        var lines: [String] = []
        for daemon in tasks.map(\.daemon).uniquedDaemons() {
            let hosted = tasks.filter { $0.daemon == daemon }
            let removed = hosted.first.map(isRemoved) ?? true
            let summaries = removed ? nil : try? await services.router?.send(ChatCommands.TaskSummaries(taskIds: hosted.map(\.taskID)), to: daemon)
            for task in hosted {
                let remote = Self.crossDaemonTask(task, machine: currentName(task))
                lines.append(removed
                    ? remote.line("\(remote.machine) was removed from this project, so this task is read-only; \(remote.lastReport)")
                    : remote.line(from: summaries))
            }
        }
        return lines
    }

    func messageTask(_ taskId: Int64, daemon: DaemonID?, originChatId: Int64, message: String) async throws -> String? {
        let matches = state.machineTasks.filter { $0.originChatID == originChatId && $0.taskID == taskId && (daemon == nil || $0.daemon == daemon) }
        guard let task = matches.first else { return nil }
        guard matches.count == 1 else {
            throw HandoffError.notAllowed("Several machines have a task \(taskId). Pass the daemon from list_tasks.")
        }
        let name = currentName(task)
        guard !isRemoved(task) else {
            throw HandoffError.notAllowed("\(name) was removed from this project, so task \(taskId) “\(task.title)” is read-only and can’t be messaged.")
        }
        do {
            _ = try await router().send(ChatCommands.MessageTask(taskId: taskId, message: message), to: task.daemon)
        } catch {
            throw HandoffError.notAllowed("\(name) didn’t take the message: \(error.localizedDescription)")
        }
        return "Sent to the Pilot of task \(taskId) “\(task.title)” on \(name)."
    }

    func readChat(_ request: ChatReadRequest, on daemon: DaemonID) async throws -> String? {
        guard state.machineTasks.contains(where: { $0.daemon == daemon }), let router = services.router else { return nil }
        var forwarded = request
        forwarded.daemon = nil
        return try await router.send(ChatCommands.Read(request: forwarded), to: daemon)
    }

    public func syncMachineTasks() async {
        let recent = state.machineTasks.filter { $0.createdAt > .now.addingTimeInterval(-30 * 86_400) && !isRemoved($0) }
        for daemon in recent.map(\.daemon).uniquedDaemons() {
            let hosted = recent.filter { $0.daemon == daemon }
            guard let summaries = try? await services.router?.send(ChatCommands.TaskSummaries(taskIds: hosted.map(\.taskID)), to: daemon) else { continue }
            for summary in summaries {
                guard let index = state.machineTasks.firstIndex(where: { $0.daemon == daemon && $0.taskID == summary.taskId }) else { continue }
                var task = state.machineTasks[index]
                guard task.lastState != summary.report else { continue }
                task.lastState = summary.report
                task.title = summary.title
                state.machineTasks[index] = task
                if let report = summary.report.flatMap(TaskReportState.init(rawValue:)) { post(report, for: task) }
            }
        }
    }

    func post(_ report: TaskReportState, for task: MachineTask) {
        Self.crossDaemonTask(task, machine: currentName(task)).report(report, database: database, chatSession: chatSession)
    }
}

private extension Array where Element == DaemonID {
    func uniquedDaemons() -> [DaemonID] {
        var seen = Set<DaemonID>()
        return filter { seen.insert($0).inserted }
    }
}
