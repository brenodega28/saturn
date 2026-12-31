import Foundation

extension SaturnHost {
    func wireApps() {
        apps.onChange = { [weak self] projectId, instances in
            self?.server?.broadcast(.event(.appInstances(projectId: projectId, instances: instances)))
        }
        driver.appHost = self
        registerAppCommands()
    }

    func registerAppCommands() {
        router.register(AppCommands.List.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return apps.instances(projectId: command.projectID)
        }
        router.register(AppCommands.Start.self) { [unowned self] command in
            try await startApp(projectId: command.projectID, name: command.name, command: command.command, directory: command.directory, port: command.port)
        }
        router.register(AppCommands.Stop.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return try await apps.stop(projectId: command.projectID, name: command.name)
        }
        router.register(AppCommands.Restart.self) { [unowned self] command in
            try await restartApp(projectId: command.projectID, name: command.name)
        }
        router.register(AppCommands.Logs.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return try apps.logs(projectId: command.projectID, name: command.name, limit: command.limit)
        }
    }

    public func startApp(projectId: Int64, name: String, command: String?, directory: String?, port: Int?) async throws -> AppInstance {
        let project = try requireProject(projectId)
        guard project.host == nil else {
            throw CommandFailure(code: .failed, message: "“\(project.name)” is opened over SSH, and Saturn can start apps only for projects on \(identity.name) for now.")
        }
        let script = command?.nilIfBlank ?? project.settings.runCommand
        let folder = Self.appDirectory(directory, in: project.url)
        let branch = (try? await git?.currentBranch(in: folder)) ?? ""
        return try await apps.start(
            projectId: projectId, name: name, command: script, directory: folder,
            branch: branch, port: port ?? project.settings.basePort
        )
    }

    func restartApp(projectId: Int64, name: String) async throws -> AppInstance {
        _ = try requireProject(projectId)
        var branch: String?
        if let existing = apps.instance(projectId: projectId, name: name) {
            branch = try? await git?.currentBranch(in: URL(fileURLWithPath: existing.directory, isDirectory: true))
        }
        return try await apps.restart(projectId: projectId, name: name, branch: branch)
    }

    static func appDirectory(_ directory: String?, in project: URL) -> URL {
        guard let directory = directory?.trimmingCharacters(in: .whitespacesAndNewlines), !directory.isEmpty else { return project }
        if directory.hasPrefix("/") { return URL(fileURLWithPath: directory, isDirectory: true) }
        return project.appending(path: directory, directoryHint: .isDirectory)
    }
}

extension SaturnHost: AppToolHost {
    public func listApps(projectId: Int64) -> [AppInstance] {
        apps.instances(projectId: projectId)
    }

    public func stopApp(projectId: Int64, name: String) async throws -> AppInstance {
        try await apps.stop(projectId: projectId, name: name)
    }

    public func appLogs(projectId: Int64, name: String, limit: Int?) throws -> [AppLogLine] {
        try apps.logs(projectId: projectId, name: name, limit: limit)
    }
}
