import Foundation
import Synchronization
import Yams
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ConfigIssue: Sendable, Hashable, Identifiable {
    public let file: String
    public let message: String

    public var id: String { file + "|" + message }

    public init(file: String, message: String) {
        self.file = file
        self.message = message
    }
}

public enum DocReaders: Sendable, Hashable, Codable {
    case all
    case commanders
    case coding
    case reviewers
    case roles([String])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let roles = try? container.decode([String].self) {
            self = .roles(roles)
            return
        }
        switch try container.decode(String.self) {
        case "all": self = .all
        case "commanders", "leads", "lead": self = .commanders
        case "coding": self = .coding
        case "reviewers", "review": self = .reviewers
        case let role: self = .roles([role])
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .all: try container.encode("all")
        case .commanders: try container.encode("commanders")
        case .coding: try container.encode("coding")
        case .reviewers: try container.encode("reviewers")
        case .roles(let roles): try container.encode(roles)
        }
    }

    public func includes(_ kind: AgentKind) -> Bool {
        switch self {
        case .all: true
        case .commanders: kind.ownsChat
        case .coding: kind == .builder
        case .reviewers: kind == .checker
        case .roles(let ids): ids.contains { AgentKind.guessing(roleID: $0) == kind || ($0 == "lead" && kind.ownsChat) }
        }
    }
}

public struct DocEntry: Sendable, Hashable, Identifiable, Codable {
    public var title: String
    public var path: String?
    public var prompt: String?
    public var description: String
    public var readers: DocReaders
    public var enabled: Bool

    public var id: String { path ?? title }

    public init(title: String, path: String? = nil, prompt: String? = nil, description: String = "", readers: DocReaders = .all, enabled: Bool = true) {
        self.title = title
        self.path = path
        self.prompt = prompt
        self.description = description
        self.readers = readers
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case title, path, prompt, description, readers, enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let path = try container.decodeIfPresent(String.self, forKey: .path)
        self.path = path
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? path.map { ($0 as NSString).lastPathComponent } ?? "Untitled"
        self.prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
        self.description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.readers = try container.decodeIfPresent(DocReaders.self, forKey: .readers) ?? .all
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct DocsIndex: SaturnConfigFile, Hashable {
    public static let fileName = "docs.yaml"

    public var docs: [DocEntry]

    public init(docs: [DocEntry] = []) {
        self.docs = docs
    }
}

public struct ProjectConfig: Sendable, Hashable {
    public static let directoryName = ".saturn"

    public var agents: [AgentProfile]
    public var docs: DocsIndex
    public var checks: ChecksConfig?
    public var review: ReviewPolicy
    public var permissions: PermissionsConfig
    public var preferences: ProjectPreferences
    public var specs: SpecsConfig
    public var testing: TestingExpectations?
    public var issues: [ConfigIssue]
    public var migrationNotices: [MigrationNotice]
    public var legacyAgentNameFiles: [String]

    public init(
        agents: [AgentProfile] = [], docs: DocsIndex = DocsIndex(), checks: ChecksConfig? = nil,
        review: ReviewPolicy = ReviewPolicy(), permissions: PermissionsConfig = PermissionsConfig(),
        preferences: ProjectPreferences = ProjectPreferences(), specs: SpecsConfig = SpecsConfig(), testing: TestingExpectations? = nil, issues: [ConfigIssue] = [],
        migrationNotices: [MigrationNotice] = [], legacyAgentNameFiles: [String] = []
    ) {
        self.legacyAgentNameFiles = legacyAgentNameFiles
        self.permissions = permissions
        self.preferences = preferences
        self.specs = specs
        self.testing = testing
        self.agents = agents
        self.docs = docs
        self.checks = checks
        self.review = review
        self.issues = issues
        self.migrationNotices = migrationNotices
    }

    public var usesLegacyAgentNames: Bool { !legacyAgentNameFiles.isEmpty }

    public var roles: [RoleDefinition] { AgentKind.projectKinds.map(role(for:)) }

    public var commander: RoleDefinition { role(for: .commander) }

    public var pilot: RoleDefinition { role(for: .pilot) }

    public var replacedKinds: Set<AgentKind> {
        Set(AgentKind.spawnable.filter { kind in agents.contains { $0.kind == kind } })
    }

    public func profileIDs(of kind: AgentKind) -> [String] {
        agents.filter { $0.kind == kind }.map(\.id)
    }

    public func role(_ id: String) -> RoleDefinition? {
        AgentKind(id: id).map(role(for:))
    }

    public func role(for kind: AgentKind) -> RoleDefinition {
        preferences.role(for: kind)
    }

    public func docs(for kind: AgentKind) -> [DocEntry] {
        docs.docs.filter { $0.enabled && $0.readers.includes(kind) }
    }

    public static func directory(in repository: URL) -> URL {
        repository.appending(path: directoryName, directoryHint: .isDirectory)
    }
}

private struct FileStamp: Hashable, Sendable {
    let exists: Bool
    let dev: Int32
    let ino: UInt64
    let mode: UInt16
    let size: Int64
    let mtimeSec: Int
    let mtimeNsec: Int
    let ctimeSec: Int
    let ctimeNsec: Int

    static let missing = FileStamp(
        exists: false, dev: 0, ino: 0, mode: 0, size: 0,
        mtimeSec: 0, mtimeNsec: 0, ctimeSec: 0, ctimeNsec: 0
    )

    var isDirectory: Bool { exists && (mode & UInt16(S_IFMT)) == UInt16(S_IFDIR) }

    static func of(_ path: String) -> FileStamp {
        var info = stat()
        guard path.withCString({ stat($0, &info) }) == 0 else { return .missing }
        return from(info)
    }

    static func from(_ info: stat) -> FileStamp {
        #if canImport(Darwin)
        let mtime = info.st_mtimespec
        let ctime = info.st_ctimespec
        #else
        let mtime = info.st_mtim
        let ctime = info.st_ctim
        #endif
        return FileStamp(
            exists: true,
            dev: Int32(info.st_dev),
            ino: UInt64(info.st_ino),
            mode: UInt16(info.st_mode),
            size: Int64(info.st_size),
            mtimeSec: mtime.tv_sec,
            mtimeNsec: mtime.tv_nsec,
            ctimeSec: ctime.tv_sec,
            ctimeNsec: ctime.tv_nsec
        )
    }
}

private struct StampedFile: Hashable, Sendable {
    let path: String
    let stamp: FileStamp

    init(_ path: String) {
        self.path = path
        self.stamp = FileStamp.of(path)
    }

    var matchesDisk: Bool { FileStamp.of(path) == stamp }
}

private struct ConfigFingerprint: Hashable, Sendable {
    static let files: [any SaturnConfigFile.Type] = [
        DocsIndex.self, ChecksConfig.self, ReviewPolicy.self, PermissionsConfig.self,
        SpecsConfig.self, TestingExpectations.self, ProjectPreferences.self,
    ]

    let root: StampedFile
    let rolesPath: String
    let contents: [StampedFile]

    func matchesDisk() -> Bool {
        guard root.matchesDisk else { return false }
        guard root.stamp.isDirectory else { return true }
        return !FileStamp.of(rolesPath).exists && contents.allSatisfy(\.matchesDisk)
    }

    static func capture(rootPath: String) -> ConfigFingerprint? {
        let rolesPath = rootPath + "/\(RoleMigration.rolesFolderName)"
        let root = StampedFile(rootPath)
        guard root.stamp.isDirectory else {
            return ConfigFingerprint(root: root, rolesPath: rolesPath, contents: [])
        }
        if FileStamp.of(rolesPath).exists {
            return nil
        }
        let agentsDirectory = StampedFile(rootPath + "/\(AgentProfile.directoryName)")
        let agents = agentsDirectory.stamp.isDirectory ? agentFileStamps(in: agentsDirectory.path) : []
        let files = files.map { StampedFile(rootPath + "/\($0.fileName)") }
        return ConfigFingerprint(root: root, rolesPath: rolesPath, contents: files + [agentsDirectory] + agents)
    }

    private static func agentFileStamps(in directoryPath: String) -> [StampedFile] {
        guard let dir = directoryPath.withCString({ opendir($0) }) else { return [] }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
                    String(cString: $0)
                }
            }
            guard name != ".", name != "..", isYAMLFileName(name) else { continue }
            names.append(name)
        }
        names.sort()
        return names.map { StampedFile(directoryPath + "/" + $0) }
    }

    private static func isYAMLFileName(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return ext == "yaml" || ext == "yml"
    }
}

private struct CachedProjectConfig: Sendable {
    let canonicalRepo: String
    let fingerprint: ConfigFingerprint
    let config: ProjectConfig
    var lastUsed: UInt64
}

private struct ConfigCacheState: Sendable {
    static let maxEntries = 64
    var entries: [String: CachedProjectConfig] = [:]
    var tick: UInt64 = 0

    mutating func candidate(for key: String) -> CachedProjectConfig? {
        guard var entry = entries[key] else { return nil }
        tick &+= 1
        entry.lastUsed = tick
        entries[key] = entry
        return entry
    }

    mutating func store(key: String, canonicalRepo: String, fingerprint: ConfigFingerprint, config: ProjectConfig) {
        tick &+= 1
        if entries[key] == nil, entries.count >= Self.maxEntries,
           let oldestKey = entries.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key {
            entries.removeValue(forKey: oldestKey)
        }
        entries[key] = CachedProjectConfig(canonicalRepo: canonicalRepo, fingerprint: fingerprint, config: config, lastUsed: tick)
    }

    mutating func invalidate(rawKey: String, canonicalRepo: String) {
        entries.removeValue(forKey: rawKey)
        if canonicalRepo != rawKey {
            entries.removeValue(forKey: canonicalRepo)
        }
        let matching = entries.compactMap { $0.value.canonicalRepo == canonicalRepo ? $0.key : nil }
        for key in matching {
            entries.removeValue(forKey: key)
        }
    }

    mutating func invalidateAll() {
        entries.removeAll()
    }
}

public enum ProjectConfigLoader {
    private static let cache = Mutex(ConfigCacheState())

    public static func invalidateCache(for repository: URL) {
        let rawKey = repository.standardizedFileURL.path
        let canonical = realPath(of: repository)
        cache.withLock { $0.invalidate(rawKey: rawKey, canonicalRepo: canonical) }
    }

    static func invalidateAllCaches() {
        cache.withLock { $0.invalidateAll() }
    }

    public static func hasConfig(repository: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: ProjectConfig.directory(in: repository).path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    public static func load(repository: URL) -> ProjectConfig {
        let cacheKey = repository.standardizedFileURL.path
        if let cached = cache.withLock({ $0.candidate(for: cacheKey) }),
           cached.fingerprint.matchesDisk() {
            return cached.config
        }

        let rootPath = cacheKey == "/" ? "/\(ProjectConfig.directoryName)" : "\(cacheKey)/\(ProjectConfig.directoryName)"
        let fingerprintBefore = ConfigFingerprint.capture(rootPath: rootPath)
        let canonicalRepo = realPath(of: repository)
        if let fingerprintBefore, !fingerprintBefore.root.stamp.isDirectory {
            let empty = ProjectConfig()
            if ConfigFingerprint.capture(rootPath: rootPath) == fingerprintBefore {
                cache.withLock { $0.store(key: cacheKey, canonicalRepo: canonicalRepo, fingerprint: fingerprintBefore, config: empty) }
            }
            return empty
        }

        let root = ProjectConfig.directory(in: repository)
        var issues: [ConfigIssue] = []
        var notices: [MigrationNotice] = []
        let ranRoleMigration: Bool
        if RoleMigration.needsMigration(repository: repository) {
            ranRoleMigration = true
            do {
                notices = try RoleMigration.migrate(repository: repository)
                RoleMigration.keep(notices, for: repository)
            } catch {
                issues.append(ConfigIssue(file: ProjectConfig.directoryName, message: "Couldn’t migrate roles to agent kinds: \(error.localizedDescription)"))
            }
        } else {
            ranRoleMigration = false
        }

        let agents: [AgentProfile] = yamlFiles(in: root.appending(path: AgentProfile.directoryName)).compactMap { file in
            decode(AgentProfile.self, file: file, relativeTo: repository, issues: &issues).value.map { profile in
                var profile = profile
                profile.id = file.deletingPathExtension().lastPathComponent
                return profile
            }
        }

        let docs = read(DocsIndex.self, in: repository, issues: &issues)
        let checks = read(ChecksConfig.self, in: repository, issues: &issues).value
        let review = read(ReviewPolicy.self, in: repository, issues: &issues).value

        var permissions = read(PermissionsConfig.self, in: repository, issues: &issues)
        if !ranRoleMigration, let migrated = permissions.value.flatMap(PushPermissionMigration.migrated) {
            do {
                try write(migrated, repository: repository)
                permissions = (migrated, try? String(contentsOf: PermissionsConfig.file(in: repository), encoding: .utf8))
                notices = [PushPermissionMigration.notice]
                RoleMigration.keep(notices, for: repository)
            } catch {
                issues.insert(ConfigIssue(file: ProjectConfig.directoryName, message: "Couldn’t migrate roles to agent kinds: \(error.localizedDescription)"), at: 0)
            }
        }

        let specs = read(SpecsConfig.self, in: repository, issues: &issues).value
        let testing = read(TestingExpectations.self, in: repository, issues: &issues).value
        issues += testing?.problems.map { ConfigIssue(file: TestingExpectations.relativePath, message: $0) } ?? []

        let preferencesFile = ProjectPreferences.file(in: repository)
        let preferencesText = try? String(contentsOf: preferencesFile, encoding: .utf8)
        let preferences = preferencesText.map(ProjectPreferences.parse) ?? ProjectPreferences()

        let legacyFiles = LegacyAgentNames.files(
            preferencesText: preferencesText,
            permissionsText: permissions.text,
            docsText: docs.text
        )

        var config = ProjectConfig(
            agents: agents, docs: docs.value ?? DocsIndex(), checks: checks, review: review ?? ReviewPolicy(),
            permissions: permissions.value ?? PermissionsConfig(),
            preferences: preferences, specs: specs ?? SpecsConfig(), testing: testing, issues: issues, migrationNotices: notices,
            legacyAgentNameFiles: legacyFiles
        )
        config.issues += ConfigValidator.validate(config)

        if notices.isEmpty, let fingerprintBefore,
           ConfigFingerprint.capture(rootPath: rootPath) == fingerprintBefore {
            cache.withLock { $0.store(key: cacheKey, canonicalRepo: canonicalRepo, fingerprint: fingerprintBefore, config: config) }
        }
        return config
    }

    public static func write(_ profile: AgentProfile, repository: URL) throws {
        try writeYAML(profile, to: AgentProfile.file(id: profile.id, in: repository))
        invalidateCache(for: repository)
    }

    public static func write<File: SaturnConfigFile>(_ value: File, repository: URL) throws {
        try writeYAML(value, to: File.file(in: repository))
        invalidateCache(for: repository)
    }

    public static func loadSpecs(repository: URL) -> SpecsConfig {
        var issues: [ConfigIssue] = []
        return read(SpecsConfig.self, in: repository, issues: &issues).value ?? SpecsConfig()
    }

    static func install(from bundle: URL, repository: URL) throws {
        let root = ProjectConfig.directory(in: repository)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let skills = bundle.appending(path: "skills")
        if FileManager.default.fileExists(atPath: skills.path) {
            try copyMissing(from: skills, to: SkillLibrary.directory(in: repository))
        }
        let ignore = root.appending(path: ".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) {
            try "memory/\nlocal.yaml\n".write(to: ignore, atomically: true, encoding: .utf8)
        }
        invalidateCache(for: repository)
    }

    private static func copyMissing(from source: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            let target = destination.appending(path: file.lastPathComponent)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.copyItem(at: file, to: target)
            }
        }
    }

    public static func encodeYAML<T: Encodable>(_ value: T) throws -> String {
        let encoder = YAMLEncoder()
        encoder.options.allowUnicode = true
        encoder.options.width = -1
        return try encoder.encode(value)
    }

    static func writeYAML<T: Encodable>(_ value: T, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encodeYAML(value).write(to: file, atomically: true, encoding: .utf8)
    }

    static func yamlFiles(in directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["yaml", "yml"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func relativePath(of file: URL, in repository: URL) -> String {
        realPath(of: file).replacingOccurrences(of: realPath(of: repository) + "/", with: "")
    }

    private static func read<File: SaturnConfigFile>(_ type: File.Type, in repository: URL, issues: inout [ConfigIssue]) -> (value: File?, text: String?) {
        let file = File.file(in: repository)
        guard FileManager.default.fileExists(atPath: file.path) else { return (nil, nil) }
        return decode(type, file: file, relativeTo: repository, issues: &issues)
    }

    private static func decode<T: Decodable>(_ type: T.Type, file: URL, relativeTo repository: URL, issues: inout [ConfigIssue]) -> (value: T?, text: String?) {
        let name = relativePath(of: file, in: repository)
        let text: String
        do {
            text = try String(contentsOf: file, encoding: .utf8)
        } catch {
            issues.append(ConfigIssue(file: name, message: String(describing: error)))
            return (nil, nil)
        }
        do {
            return (try YAMLDecoder().decode(T.self, from: text), text)
        } catch let error as DecodingError {
            issues.append(ConfigIssue(file: name, message: describe(error)))
        } catch {
            issues.append(ConfigIssue(file: name, message: String(describing: error)))
        }
        return (nil, text)
    }

    static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
            return keys.isEmpty ? "" : keys.joined(separator: ".") + ": "
        }
        switch error {
        case .keyNotFound(let key, let context): return "\(path(context))missing “\(key.stringValue)”"
        case .typeMismatch(_, let context), .valueNotFound(_, let context): return "\(path(context))\(context.debugDescription)"
        case .dataCorrupted(let context): return "\(path(context))\(context.debugDescription)"
        @unknown default: return String(describing: error)
        }
    }
}

public enum ConfigValidator {
    public static func validate(_ config: ProjectConfig) -> [ConfigIssue] {
        var issues: [ConfigIssue] = []
        issues += ReviewPolicy.validate(config.review).map { ConfigIssue(file: ReviewPolicy.relativePath, message: $0) }
        if let checks = config.checks {
            issues += ChecksConfig.validate(checks).map { ConfigIssue(file: ChecksConfig.relativePath, message: $0) }
        }

        for profile in config.agents {
            issues += profile.problems().map { ConfigIssue(file: AgentProfile.relativePath(id: profile.id), message: $0) }
        }

        return issues
    }
}
