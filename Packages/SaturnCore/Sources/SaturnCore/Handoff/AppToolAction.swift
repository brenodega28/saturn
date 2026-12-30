import Foundation

public enum AppToolAction: Sendable, Hashable {
    case list
    case start(name: String, command: String?, directory: String?, port: Int?, project: String?)
    case stop(name: String, project: String?)
    case logs(name: String, lines: Int?, project: String?)

    var tool: HandoffTool {
        switch self {
        case .list: .listApps
        case .start: .startApp
        case .stop: .stopApp
        case .logs: .appLogs
        }
    }

    var name: String? {
        switch self {
        case .list: nil
        case .start(let name, _, _, _, _), .stop(let name, _), .logs(let name, _, _): name
        }
    }

    var projectReference: String? {
        switch self {
        case .list: nil
        case .start(_, _, _, _, let project), .stop(_, let project), .logs(_, _, let project): project
        }
    }

    var needsApproval: Bool {
        switch self {
        case .start, .stop: true
        case .list, .logs: false
        }
    }

    func cardText(project: String) -> String {
        switch self {
        case .start(let name, let command, let directory, let port, _):
            let details = [
                command.map { "`\($0)`" } ?? "the project’s run command",
                directory.map { "in \($0)" },
                port.map { "on port \($0)" },
            ].compactMap(\.self).joined(separator: " ")
            return "Start the app “\(name)” for \(project): \(details)."
        case .stop(let name, _):
            return "Stop the app “\(name)” of \(project)."
        case .list:
            return "List the apps of \(project)."
        case .logs(let name, _, _):
            return "Read the logs of the app “\(name)” of \(project)."
        }
    }

    static func decode(_ tool: HandoffTool, _ arguments: JSONValue) throws -> AppToolAction {
        let project = text(arguments["project"])
        if tool == .listApps { return .list }
        guard let name = text(arguments["name"]) else { throw HandoffError.missing("name") }
        switch tool {
        case .startApp:
            return .start(name: name, command: text(arguments["command"]), directory: text(arguments["directory"]), port: number(arguments["port"]), project: project)
        case .stopApp:
            return .stop(name: name, project: project)
        default:
            return .logs(name: name, lines: number(arguments["lines"]), project: project)
        }
    }

    private static func text(_ value: JSONValue?) -> String? {
        let raw = value?.string ?? value?.int.map(String.init)
        return raw?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private static func number(_ value: JSONValue?) -> Int? {
        value?.int ?? value?.string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
}
