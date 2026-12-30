import Foundation

public struct ProjectSettingsPatch: Sendable, Hashable, Codable {
    public var maxConcurrentAgents: Int?
    public var setupScript: String?
    public var basePort: Int?
    public var idleCleanupMinutes: Int?
    public var setupTimeoutMinutes: Int?
    public var reviewCapacity: Int?
    public var runCommand: String?
    public var oversightMinutes: Int?

    public init(
        maxConcurrentAgents: Int? = nil, setupScript: String? = nil, basePort: Int? = nil, idleCleanupMinutes: Int? = nil,
        setupTimeoutMinutes: Int? = nil, reviewCapacity: Int? = nil, runCommand: String? = nil, oversightMinutes: Int? = nil
    ) {
        self.maxConcurrentAgents = maxConcurrentAgents
        self.setupScript = setupScript
        self.basePort = basePort
        self.idleCleanupMinutes = idleCleanupMinutes
        self.setupTimeoutMinutes = setupTimeoutMinutes
        self.reviewCapacity = reviewCapacity
        self.runCommand = runCommand
        self.oversightMinutes = oversightMinutes
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case maxConcurrentAgents = "max_concurrent_agents"
        case setupScript = "setup_script"
        case basePort = "base_port"
        case idleCleanupMinutes = "idle_cleanup_minutes"
        case setupTimeoutMinutes = "setup_timeout_minutes"
        case reviewCapacity = "review_capacity"
        case runCommand = "run_command"
        case oversightMinutes = "oversight_minutes"
    }

    static var fieldNames: [String] { CodingKeys.allCases.map(\.rawValue) }

    public var changes: [(field: String, value: String)] {
        let values: [(CodingKeys, String?)] = [
            (.maxConcurrentAgents, maxConcurrentAgents.map(String.init)), (.setupScript, setupScript.map { "“\($0)”" }),
            (.basePort, basePort.map(String.init)), (.idleCleanupMinutes, idleCleanupMinutes.map(String.init)),
            (.setupTimeoutMinutes, setupTimeoutMinutes.map(String.init)), (.reviewCapacity, reviewCapacity.map(String.init)),
            (.runCommand, runCommand.map { "“\($0)”" }), (.oversightMinutes, oversightMinutes.map(String.init)),
        ]
        return values.compactMap { key, value in value.map { (key.rawValue, $0) } }
    }

    public var isEmpty: Bool { changes.isEmpty }

    public static func describe(_ settings: ProjectSettings, fields patch: ProjectSettingsPatch) -> String {
        let saved = ProjectSettingsPatch(
            maxConcurrentAgents: patch.maxConcurrentAgents.map { _ in settings.maxConcurrentAgents },
            setupScript: patch.setupScript.map { _ in settings.setupScript },
            basePort: patch.basePort.flatMap { _ in settings.basePort },
            idleCleanupMinutes: patch.idleCleanupMinutes.map { _ in settings.idleCleanupMinutes },
            setupTimeoutMinutes: patch.setupTimeoutMinutes.map { _ in settings.setupTimeoutMinutes },
            reviewCapacity: patch.reviewCapacity.map { _ in settings.reviewCapacity },
            runCommand: patch.runCommand.map { _ in settings.runCommand },
            oversightMinutes: patch.oversightMinutes.map { _ in settings.oversightMinutes }
        )
        return saved.changes.map { "\($0.field) = \($0.value)" }.joined(separator: ", ")
    }

    public func applied(to settings: ProjectSettings) -> ProjectSettings {
        ProjectSettings(
            maxConcurrentAgents: maxConcurrentAgents ?? settings.maxConcurrentAgents,
            setupScript: setupScript ?? settings.setupScript,
            basePort: basePort ?? settings.basePort,
            idleCleanupMinutes: idleCleanupMinutes ?? settings.idleCleanupMinutes,
            setupTimeoutMinutes: setupTimeoutMinutes ?? settings.setupTimeoutMinutes,
            reviewCapacity: reviewCapacity ?? settings.reviewCapacity,
            runCommand: runCommand ?? settings.runCommand,
            oversightMinutes: oversightMinutes ?? settings.oversightMinutes
        )
    }
}

public enum ProjectAction: Sendable, Hashable {
    case open(path: String)
    case clone(url: String, destination: String)
    case create(name: String, parentDirectory: String)
    case rename(project: String?, name: String)
    case updateSettings(project: String?, settings: ProjectSettingsPatch)
    case close(project: String?)
    case forget(project: String?)

    public var tool: HandoffTool {
        switch self {
        case .open: .openProject
        case .clone: .cloneProject
        case .create: .createProject
        case .rename: .renameProject
        case .updateSettings: .updateProjectSettings
        case .close: .closeProject
        case .forget: .forgetProject
        }
    }

    public var projectReference: String? {
        switch self {
        case .open, .clone, .create: nil
        case .rename(let project, _), .updateSettings(let project, _), .close(let project), .forget(let project): project
        }
    }

    public var targetsExistingProject: Bool {
        switch self {
        case .open, .clone, .create: false
        case .rename, .updateSettings, .close, .forget: true
        }
    }

    public var newFolder: URL? {
        switch self {
        case .create(let name, let parent): URL(fileURLWithPath: Self.expanded(parent), isDirectory: true).appending(path: name, directoryHint: .isDirectory)
        case .clone(_, let destination): URL(fileURLWithPath: Self.expanded(destination), isDirectory: true)
        case .open, .rename, .updateSettings, .close, .forget: nil
        }
    }

    public func cardText(project: Project?) -> String {
        let name = "“\(project?.name ?? "this project")”"
        switch self {
        case .open(let path):
            return "Open the folder “\(Self.expanded(path))” as a project in Saturn."
        case .clone(let url, _):
            return "Clone “\(url)” into “\(newFolder?.path ?? "")” and open it as a project in Saturn."
        case .create:
            return "Create project “\(newFolder?.path ?? "")”: makes the folder, runs git init with an empty initial commit, then opens it in Saturn."
        case .rename(_, let newName):
            return "Rename project \(name) to “\(newName)”."
        case .updateSettings(_, let settings):
            return "Change project \(name)’s settings: " + settings.changes.map { "\($0.field) → \($0.value)" }.joined(separator: ", ") + "."
        case .close:
            return "Close project \(name): hides it from the sidebar; its chats and data stay in Saturn."
        case .forget:
            return "Forget project \(name): removes its chats and history from Saturn; the folder stays on disk."
        }
    }

    static func expanded(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}

extension HandoffTool {
    public static let generalProjectTools: Set<HandoffTool> = [
        .openProject, .cloneProject, .createProject, .renameProject, .updateProjectSettings, .closeProject, .forgetProject,
    ]

    public static let commanderProjectTools: Set<HandoffTool> = [.renameProject, .updateProjectSettings, .closeProject, .forgetProject]

    static let projectGateRule = "Every call shows the user a permission card describing the exact action, and nothing happens until they answer. The tool returns at once; Saturn messages you with the result or the denial, so end your turn after calling it."

    static let projectReferenceRule = "`project` is a project name or id from list_projects. In a Commander chat it defaults to this chat’s project, and no other project is allowed."

    func decodeProjectAction(_ arguments: JSONValue) throws -> HandoffMessage {
        func text(_ key: String) -> String? { arguments[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        func required(_ key: String) throws -> String {
            guard let value = text(key) else { throw HandoffError.missing(key) }
            return value
        }
        let project = text("project") ?? arguments["project"]?.int.map(String.init)
        switch self {
        case .openProject: return .manageProject(.open(path: try required("path")))
        case .cloneProject: return .manageProject(.clone(url: try required("url"), destination: try required("destination")))
        case .createProject: return .manageProject(.create(name: try required("name"), parentDirectory: try required("parent_directory")))
        case .renameProject: return .manageProject(.rename(project: project, name: try required("name")))
        case .closeProject: return .manageProject(.close(project: project))
        case .forgetProject: return .manageProject(.forget(project: project))
        case .updateProjectSettings:
            guard let settings = arguments["settings"], case .object = settings else { throw HandoffError.missing("settings") }
            let patch: ProjectSettingsPatch
            do {
                patch = try JSONDecoder().decode(ProjectSettingsPatch.self, from: Data(settings.compactJSON.utf8))
            } catch let error as DecodingError {
                throw HandoffError.notAllowed("The settings aren’t valid: \(ProjectConfigLoader.describe(error)). Use these fields: \(ProjectSettingsPatch.fieldNames.joined(separator: ", ")).")
            }
            guard !patch.isEmpty else {
                throw HandoffError.notAllowed("Pass at least one setting to change. Use these fields: \(ProjectSettingsPatch.fieldNames.joined(separator: ", ")).")
            }
            return .manageProject(.updateSettings(project: project, settings: patch))
        default: throw HandoffError.unknownTool(rawValue)
        }
    }
}
