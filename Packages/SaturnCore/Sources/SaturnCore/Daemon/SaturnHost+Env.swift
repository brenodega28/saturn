import Foundation

extension SaturnHost {
    func wireEnv() {
        runtime.projectEnvironmentStore = projectEnvironment.store
        apps.projectEnvironment = projectEnvironment.store
        driver.envHost = self
        registerEnvCommands()
    }

    func registerEnvCommands() {
        router.register(EnvCommands.List.self) { [unowned self] command in
            _ = try requireProject(command.projectId)
            return EnvCommands.VariableList(variables: try projectEnvironment.list(projectId: command.projectId))
        }
        router.register(EnvCommands.Request.self) { [unowned self] command in
            _ = try requireProject(command.projectId)
            return EnvCommands.VariableResult(variable: try requestEnv(projectId: command.projectId, name: command.name, reason: command.reason, requestedBy: nil))
        }
        router.register(EnvCommands.Touch.self) { [unowned self] command in
            _ = try requireProject(command.projectId)
            let variable = try projectEnvironment.touch(projectId: command.projectId, name: command.name)
            try broadcastEnvChanged(projectId: command.projectId)
            return EnvCommands.VariableResult(variable: variable)
        }
    }

    func broadcastEnvChanged(projectId: Int64) throws {
        let variables = try projectEnvironment.list(projectId: projectId)
        server?.broadcast(.event(.envChanged(projectId: projectId, variables: variables)))
    }

    static func envRequestNote(name: String, reason: String, requestedBy: String?) -> String {
        "Needs a value: \(name) — \(reason)" + (requestedBy.map { " (requested by \($0))" } ?? "")
    }
}

extension SaturnHost: EnvToolHost {
    public func listEnv(projectId: Int64) throws -> [EnvVariable] {
        try projectEnvironment.list(projectId: projectId)
    }

    public func requestEnv(projectId: Int64, name: String, reason: String, requestedBy: String?) throws -> EnvVariable {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { throw CommandFailure(code: .failed, message: "Say why the project needs \(name).") }
        let variable = try projectEnvironment.request(projectId: projectId, name: name, reason: reason, requestedBy: requestedBy)
        let chat = try database.ensureMainChat(projectId: projectId)
        if let chatId = chat.id {
            let note = Self.envRequestNote(name: variable.name, reason: reason, requestedBy: requestedBy)
            try database.insert(ChatMessage(projectId: projectId, taskId: chatId, kind: .note, text: note, createdAt: .now))
        }
        try broadcastEnvChanged(projectId: projectId)
        return variable
    }
}
