import Foundation

extension SaturnHost {
    func registerExplorerCommands() {
        router.register(ExplorerCommands.Get.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let git = try requireGit(for: project)
            return try await explorerFailure {
                try await explorer.snapshotInfo(project: project, git: git) { [driver] task in driver.taskSummary(task).stage.rawValue }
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
