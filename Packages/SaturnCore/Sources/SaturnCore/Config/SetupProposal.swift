import Foundation

public struct SetupFile: Sendable, Hashable, Identifiable {
    public var path: String
    public var contents: String
    public var overwrites: Bool

    public var id: String { path }

    public init(path: String, contents: String, overwrites: Bool) {
        self.path = path
        self.contents = contents
        self.overwrites = overwrites
    }
}

public struct AgentsMdSections: Sendable, Hashable, Codable {
    public var stack: String
    public var purpose: String
    public var testing: String
    public var commands: String
    public var conventions: String
    public var gotchas: String

    public init(stack: String, purpose: String, testing: String, commands: String = "", conventions: String = "", gotchas: String = "") {
        self.stack = stack
        self.purpose = purpose
        self.testing = testing
        self.commands = commands
        self.conventions = conventions
        self.gotchas = gotchas
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String {
            (try container.decodeIfPresent(String.self, forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        self.stack = try text(.stack)
        self.purpose = try text(.purpose)
        self.testing = try text(.testing)
        self.commands = try text(.commands)
        self.conventions = try text(.conventions)
        self.gotchas = try text(.gotchas)
    }

    public var requiredSections: [(heading: String, body: String)] {
        [("Commands", commands), ("Stack", stack), ("Purpose", purpose), ("Testing", testing)]
    }

    public var sections: [(heading: String, body: String)] {
        requiredSections + [("Conventions", conventions), ("Gotchas", gotchas)].filter { !$0.1.isEmpty }
    }
}

public struct AreaDoc: Sendable, Hashable, Codable, Identifiable {
    public var path: String
    public var body: String

    public var id: String { path }

    public init(path: String, body: String) {
        self.path = path
        self.body = body
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path).trimmingCharacters(in: .whitespacesAndNewlines)
        body = (try container.decodeIfPresent(String.self, forKey: .body) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var pathProblem: String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let folders = parts.dropLast()
        guard parts.last == AgentInstructions.fileName, !folders.isEmpty,
              !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\"),
              !folders.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return "must be a relative <dir>/AGENTS.md path inside the repo, like backend/AGENTS.md"
        }
        if let first = folders.first, [".git", ProjectConfig.directoryName].contains(first) {
            return "can’t be inside \(first)/"
        }
        return nil
    }

    public func isInside(_ repository: URL) -> Bool {
        let root = realPath(of: repository) + "/"
        var folder = repository.appending(path: path).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: folder.path), folder.path.count > repository.path.count {
            folder = folder.deletingLastPathComponent()
        }
        return (realPath(of: folder) + "/").hasPrefix(root)
    }
}

public struct SetupProposal: Sendable, Hashable, Codable {
    public static let specFolders = [SpecsConfig.defaultFolder, "\(ProjectConfig.directoryName)/specs"]
    public static let missionFileName = "mission.md"

    public var mission: String
    public var specFolder: String
    public var agents: [AgentProfile]
    public var workflow: WorkflowDefinition
    public var makeDefault: Bool
    public var agentsMd: AgentsMdSections
    public var testing: TestingExpectations
    public var areaDocs: [AreaDoc] = []
    var missingFields: [String] = []

    public init(
        mission: String, specFolder: String, agents: [AgentProfile], workflow: WorkflowDefinition, makeDefault: Bool,
        agentsMd: AgentsMdSections, testing: TestingExpectations, areaDocs: [AreaDoc] = []
    ) {
        self.areaDocs = areaDocs
        self.mission = mission
        self.specFolder = specFolder
        self.agents = agents
        self.workflow = workflow
        self.makeDefault = makeDefault
        self.agentsMd = agentsMd
        self.testing = testing
    }

    enum CodingKeys: String, CodingKey {
        case mission, agents, workflow, testing
        case specFolder = "spec_folder"
        case makeDefault = "make_default"
        case agentsMd = "agents_md"
        case areaDocs = "area_docs"
    }

    public static let developerID = "developer"

    private struct WorkflowID: Decodable {
        var id: String?
    }

    private struct Identified<Value: Encodable>: Encodable {
        enum Key: String, CodingKey { case id }
        var id: String
        var value: Value

        func encode(to encoder: Encoder) throws {
            try value.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(id, forKey: .id)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mission = try container.decode(String.self, forKey: .mission).trimmingCharacters(in: .whitespacesAndNewlines)
        self.specFolder = try container.decode(String.self, forKey: .specFolder).trimmingCharacters(in: .whitespaces)
        self.agents = try container.decodeIfPresent([AgentProfile].self, forKey: .agents) ?? []
        var workflow = try container.decode(WorkflowDefinition.self, forKey: .workflow)
        workflow.id = try container.decode(WorkflowID.self, forKey: .workflow).id?.trimmingCharacters(in: .whitespaces) ?? ""
        self.workflow = workflow
        self.makeDefault = try container.decodeIfPresent(Bool.self, forKey: .makeDefault) ?? false
        let agentsMd = try container.decodeIfPresent(AgentsMdSections.self, forKey: .agentsMd)
        let testing = try container.decodeIfPresent(TestingExpectations.self, forKey: .testing)
        self.agentsMd = agentsMd ?? AgentsMdSections(stack: "", purpose: "", testing: "")
        self.testing = testing ?? TestingExpectations(expectations: [])
        self.areaDocs = try container.decodeIfPresent([AreaDoc].self, forKey: .areaDocs) ?? []
        self.missingFields = [(CodingKeys.agentsMd, agentsMd == nil), (CodingKeys.testing, testing == nil)].filter(\.1).map(\.0.rawValue)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mission, forKey: .mission)
        try container.encode(specFolder, forKey: .specFolder)
        try container.encode(agents.map { Identified(id: $0.id, value: $0) }, forKey: .agents)
        try container.encode(Identified(id: workflow.id, value: workflow), forKey: .workflow)
        try container.encode(makeDefault, forKey: .makeDefault)
        try container.encode(agentsMd, forKey: .agentsMd)
        if !missingFields.contains(CodingKeys.testing.rawValue) { try container.encode(testing, forKey: .testing) }
        try container.encode(areaDocs, forKey: .areaDocs)
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public static func decode(json: String) -> SetupProposal? {
        try? JSONDecoder().decode(SetupProposal.self, from: Data(json.utf8))
    }

    public var workflowPath: String {
        "\(ProjectConfig.directoryName)/workflows/\(workflow.id).yaml"
    }

    public func validate(against config: ProjectConfig) -> [String] {
        var errors: [String] = []
        if !Self.specFolders.contains(specFolder) {
            errors.append("spec_folder must be “spec” or “.saturn/specs”, not “\(specFolder)”")
        }
        if mission.isEmpty { errors.append("mission can’t be empty") }
        errors += missingFields.map { "\($0) is required" }
        if !missingFields.contains(CodingKeys.agentsMd.rawValue) {
            errors += agentsMd.requiredSections.filter { $0.body.isEmpty }.map { "agents_md.\($0.heading.lowercased()) can’t be empty" }
        }
        errors += developerProblems()
        errors += areaDocProblems()
        errors += testing.problems.map { "testing: \($0)" }
        var seen = Set<String>()
        for agent in agents {
            let label = agent.id.isEmpty ? "agents" : "agent “\(agent.id)”"
            if !agent.id.isEmpty, !seen.insert(agent.id).inserted { errors.append("agent id “\(agent.id)” is used more than once") }
            errors += agent.problems().map { "\(label): \($0)" }
            if agent.instructions.isEmpty { errors.append("\(label): needs instructions") }
        }
        if !AgentProfile.isKebabCase(workflow.id) {
            errors.append("workflow: needs an id in lowercase kebab-case, like django-delivery")
        }
        var proposed = config
        proposed.agents = config.agents.filter { profile in !agents.contains { $0.id == profile.id } } + agents
        proposed.workflows = config.workflows.filter { $0.id != workflow.id } + [workflow]
        if makeDefault { proposed.preferences.defaultWorkflow = workflow.id }
        errors += ConfigValidator.validate(proposed).filter { $0.file == workflowPath }.map { "workflow: \($0.message)" }
        return errors
    }

    func developerProblems() -> [String] {
        let builders = agents.filter { $0.kind == .builder }.map(\.id)
        var errors: [String] = []
        if builders != [Self.developerID] {
            let found = builders.isEmpty ? "none" : builders.map { "“\($0)”" }.joined(separator: ", ")
            errors.append("agents: propose exactly one builder profile, with the id \(Self.developerID) (found \(found)); put each area’s rules in area_docs instead of a builder per area")
        }
        for step in workflow.steps where step.type == .spawn && step.profile != Self.developerID {
            errors.append("workflow: steps.\(step.id): build steps must use agent \(Self.developerID), not \(step.agentChoice ?? "nothing")")
        }
        return errors
    }

    func areaDocProblems() -> [String] {
        var errors: [String] = []
        var seen = Set<String>()
        for doc in areaDocs {
            let label = "area_docs “\(doc.path)”"
            if let problem = doc.pathProblem { errors.append("\(label): \(problem)") }
            if !seen.insert(doc.path).inserted { errors.append("\(label) is listed more than once") }
            if doc.body.isEmpty { errors.append("\(label): body can’t be empty") }
        }
        return errors
    }

    public func files(in repository: URL, onboardingVersion: Int = OnboardingDefinition.bundled.version, now: Date = .now) -> [SetupFile] {
        func yaml<T: Encodable>(_ value: T) -> String { (try? ProjectConfigLoader.encodeYAML(value)) ?? "" }
        var entries: [(String, String)] = [
            ("\(specFolder)/\(Self.missionFileName)", mission + "\n"),
            ("\(ProjectConfig.directoryName)/\(SpecsConfig.fileName)", yaml(SpecsConfig(folder: specFolder))),
        ]
        entries += agents.map { (AgentProfile.relativePath(id: $0.id), yaml($0)) }
        entries.append((workflowPath, yaml(workflow)))
        if makeDefault {
            var preferences = ProjectPreferences.load(repository: repository)
            preferences.defaultWorkflow = workflow.id
            entries.append(("\(ProjectConfig.directoryName)/\(ProjectPreferences.fileName)", yaml(preferences)))
        }
        entries.append((AgentInstructions.fileName, AgentInstructions.mergeSections(agentsMd.sections, repository: repository)))
        if let claude = AgentInstructions.claudeContents(repository: repository) {
            entries.append((AgentInstructions.claudeFileName, claude))
        }
        entries += areaDocs.map { ($0.path, $0.body + "\n") }
        entries.append((TestingExpectations.relativePath, yaml(testing)))
        entries.append((OnboardingRecord.relativePath, yaml(OnboardingRecord(version: onboardingVersion, completedAt: now))))
        return entries.map { path, contents in
            SetupFile(path: path, contents: contents, overwrites: FileManager.default.fileExists(atPath: repository.appending(path: path).path))
        }
    }

    @discardableResult
    public func apply(to repository: URL, onboardingVersion: Int = OnboardingDefinition.bundled.version, now: Date = .now) throws -> [SetupFile] {
        let outside = areaDocs.filter { $0.pathProblem != nil || !$0.isInside(repository) }.map(\.path)
        guard outside.isEmpty else { throw SetupProposalError.outsideRepository(outside) }
        let files = files(in: repository, onboardingVersion: onboardingVersion, now: now)
        for file in files {
            let url = repository.appending(path: file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.contents.write(to: url, atomically: true, encoding: .utf8)
        }
        return files
    }
}

public enum SetupProposalError: Error, LocalizedError, Equatable {
    case outsideRepository([String])

    public var errorDescription: String? {
        switch self {
        case .outsideRepository(let paths): "Saturn won’t write \(paths.joined(separator: ", ")): area docs must stay inside the repo."
        }
    }
}
