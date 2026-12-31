import Foundation
import GRDB

enum CommandCaller {
    @TaskLocal static var clientID: UUID?
}

extension SaturnHost {
    func wireFleet() {
        driver.chatRouting = remoteTasks
        driver.remoteTasks = remoteTasks
        fleet.onConnected = { [weak self] destination in
            Task { await self?.remoteTasks.sync(destination) }
        }
        fleet.onReplicaChanged = { [weak self] destination in
            Task { await self?.remoteTasks.sync(destination) }
        }
    }

    func syncRemoteTasks() async {
        for status in fleet.statuses where status.state == .connected {
            await remoteTasks.sync(status.destination)
        }
    }

    func registerFleetCommands() {
        router.register(FleetCommands.Register.self) { [unowned self] command in
            do {
                try fleet.register(command.destination)
            } catch let error as SSHDestinationError {
                throw CommandFailure(code: .invalidArguments, message: error.localizedDescription)
            }
            return Done()
        }
        router.register(FleetCommands.Unregister.self) { [unowned self] command in
            try fleet.unregister(command.destination)
            return Done()
        }
        router.register(FleetCommands.List.self) { [unowned self] _ in
            fleet.statuses
        }
        router.register(ChatCommands.CreateTaskFromSpec.self) { [unowned self] command in
            let project = try requireProject(command.projectId)
            guard project.isOpen else { throw CommandFailure(code: .failed, message: "\(project.name) is closed on \(identity.name). Open it there first.") }
            let task: Chat
            do {
                task = try await chatSession.createTask(fromSpec: command.spec, workers: command.workers, in: project, origin: command.origin)
            } catch let error as HandoffError {
                throw CommandFailure(code: .failed, message: error.localizedDescription)
            }
            guard let taskId = task.id else { throw CommandFailure(code: .failed, message: "The task has no id.") }
            try projectMachines?.markRunsHere(task)
            publishLive()
            return CreatedTask(taskId: taskId, title: task.title)
        }
        router.register(ChatCommands.TaskSummaries.self) { [unowned self] command in
            guard !command.taskIds.isEmpty else { return [] }
            let spend = (try? database.chatSpend()) ?? [:]
            let uniqueIds = Array(Set(command.taskIds)).sorted()
            let tasksById: [Int64: Chat] = try database.writer.read { db in
                var result: [Int64: Chat] = [:]
                for start in stride(from: 0, to: uniqueIds.count, by: 400) {
                    let chunk = Array(uniqueIds[start..<min(start + 400, uniqueIds.count)])
                    for task in try Chat.fetchAll(db, ids: chunk) where task.isTask {
                        if let id = task.id { result[id] = task }
                    }
                }
                return result
            }
            let orderedTasks = command.taskIds.compactMap { tasksById[$0] }
            let factsByTask = driver.taskFactsBatch(for: orderedTasks)
            return orderedTasks.compactMap { task -> RemoteTaskSummary? in
                guard let id = task.id else { return nil }
                let facts = factsByTask[id] ?? ChatStage.Facts()
                let summary = driver.taskSummary(task, facts: facts)
                return RemoteTaskSummary(
                    taskId: id, projectId: task.projectId, title: task.title, status: summary.status.rawValue, stage: summary.stage.rawValue,
                    step: summary.step, report: TaskReportState.of(facts)?.rawValue, cost: spend[id] ?? 0,
                    machine: projectMachines?.taskMachine(of: task)
                )
            }
        }
        router.register(ChatCommands.MessageTask.self) { [unowned self] command in
            guard let task = try database.task(id: command.taskId), task.isTask, let origin = try database.taskOrigin(taskId: command.taskId) else {
                throw CommandFailure(code: .notFound, message: "Task \(command.taskId) wasn’t created by another Orbit’s Commander.")
            }
            guard let caller = CommandCaller.clientID, caller == origin.daemon else {
                throw CommandFailure(code: .forbidden, message: "Only the Orbit that created task \(command.taskId) can message it.")
            }
            try await chatSession.deliverToTask(task, message: command.message)
            return Done()
        }
    }
}
