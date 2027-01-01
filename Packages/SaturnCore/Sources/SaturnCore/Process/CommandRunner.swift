import Foundation

public struct CommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let standardOutput: String
    public let standardError: String

    public var succeeded: Bool { exitCode == 0 }
}

public struct CommandError: Error, LocalizedError, Sendable {
    public let command: String
    public let result: CommandResult

    public var errorDescription: String? {
        let message = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.isEmpty {
            return "\(command) exited with code \(result.exitCode)"
        }
        return message
    }
}

public struct CommandRunner: Sendable, Equatable {
    public var environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    public func run(_ executable: URL, _ arguments: [String], in directory: URL? = nil) async throws -> CommandResult {
        let command = try RunningCommand(launching: executable, arguments, environment: environment, in: directory)
        return await command.result(exitCode: command.exitCode())
    }

    public func runChecked(_ executable: URL, _ arguments: [String], in directory: URL? = nil) async throws -> CommandResult {
        let result = try await run(executable, arguments, in: directory)
        guard result.succeeded else {
            let command = ([executable.lastPathComponent] + arguments).joined(separator: " ")
            throw CommandError(command: command, result: result)
        }
        return result
    }
}
