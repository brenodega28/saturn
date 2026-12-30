import Foundation

public enum EnvToolAction: Sendable, Hashable {
    case list
    case request(name: String, reason: String)

    var tool: HandoffTool {
        switch self {
        case .list: .listEnvVars
        case .request: .requestEnvVar
        }
    }

    var name: String? {
        switch self {
        case .list: nil
        case .request(let name, _): name
        }
    }

    static func decode(_ tool: HandoffTool, _ arguments: JSONValue) throws -> EnvToolAction {
        guard tool == .requestEnvVar else { return .list }
        guard let name = text(arguments["name"]) else { throw HandoffError.missing("name") }
        guard ProjectEnvironmentName.isValid(name) else {
            throw HandoffError.notAllowed(ProjectEnvironmentError.invalidName(name).localizedDescription)
        }
        guard let reason = text(arguments["reason"]) else { throw HandoffError.missing("reason") }
        return .request(name: name, reason: reason)
    }

    private static func text(_ value: JSONValue?) -> String? {
        value?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}
