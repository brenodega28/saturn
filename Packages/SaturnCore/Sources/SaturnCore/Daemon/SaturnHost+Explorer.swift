import Foundation

extension SaturnHost {
    func registerExplorerCommands() {
        router.register(ExplorerCommands.Get.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let git = try requireGit(for: project)
            let openTasks = ((try? database.tasks(projectId: command.projectID)) ?? []).filter { !$0.isClosed }
            let summaries = driver.taskSummaries(for: openTasks)
            return try await explorerFailure {
                try await explorer.snapshotInfo(project: project, git: git) { [driver, summaries] task in
                    if task.isClosed { return (task.closeReason == .dropped ? ChatStage.dropped : .done).rawValue }
                    if let id = task.id, let summary = summaries[id] { return summary.stage.rawValue }
                    return driver.taskSummary(task).stage.rawValue
                }
            }
        }
        router.register(ExplorerCommands.Generate.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let git = try requireGit(for: project)
            try await explorerFailure { try await explorer.start(project: project, git: git) }
            return ExplorerCommands.Started()
        }
        router.register(ExplorerCommands.Cancel.self) { [unowned self] command in
            explorer.cancel(projectId: command.projectID)
            return Done()
        }
    }

    private func explorerFailure<Value>(_ body: () async throws -> Value) async throws -> Value {
        do {
            return try await body()
        } catch let error as ExplorerError {
            throw CommandFailure(code: .failed, message: error.localizedDescription)
        }
    }
}
