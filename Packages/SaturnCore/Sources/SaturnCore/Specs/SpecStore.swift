import Foundation

public struct RunSpecLink: Sendable, Hashable, Codable {
    public var projectId: Int64
    public var taskId: Int64
    public var path: String
    public var branch: String

    public init(projectId: Int64, taskId: Int64, path: String, branch: String) {
        self.projectId = projectId
        self.taskId = taskId
        self.path = path
        self.branch = branch
    }

    enum CodingKeys: String, CodingKey {
        case path, branch
        case projectId = "project_id"
        case taskId = "task_id"
    }

    public static func branch(runId: Int64) -> String {
        "saturn/spec-run-\(runId)"
    }
}

public struct SpecKey: Sendable, Hashable, Codable {
    public var taskId: Int64
    public var draftId: String?

    public init(taskId: Int64, draftId: String? = nil) {
        self.taskId = taskId
        self.draftId = Self.normalized(draftId)
    }

    public static func normalized(_ draftId: String?) -> String? {
        draftId.flatMap { Slug.make($0).nilIfEmpty }
    }

    static let separator = "--"

    public var stem: String { draftId.map { "\(taskId)\(Self.separator)\($0)" } ?? "\(taskId)" }

    public init?(stem: String) {
        let parts = stem.components(separatedBy: Self.separator)
        guard let taskId = Int64(parts[0]) else { return nil }
        self.init(taskId: taskId, draftId: parts.count > 1 ? parts.dropFirst().joined(separator: Self.separator) : nil)
    }

    public init(from decoder: Decoder) throws {
        if let taskId = try? decoder.singleValueContainer().decode(Int64.self) {
            self.init(taskId: taskId)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(taskId: try container.decode(Int64.self, forKey: .taskId), draftId: try container.decodeIfPresent(String.self, forKey: .draftId))
    }

    enum CodingKeys: String, CodingKey { case taskId, draftId }
}

public struct SpecFile: Sendable, Hashable, Identifiable {
    public var url: URL
    public var relativePath: String?
    public var document: SpecDocument?
    public var taskId: Int64?
    public var draftId: String?

    public var id: String { url.path }
    public var isDraft: Bool { taskId != nil }

    public init(url: URL, relativePath: String? = nil, document: SpecDocument?, taskId: Int64? = nil, draftId: String? = nil) {
        self.draftId = draftId
        self.url = url
        self.relativePath = relativePath
        self.document = document
        self.taskId = taskId
    }
}

public struct SpecStore: Sendable {
    public let paths: AppPaths
    public let database: AppDatabase?

    public init(paths: AppPaths, database: AppDatabase? = nil) {
        self.paths = paths
        self.database = database
    }

    public func draftURL(projectId: Int64, taskId: Int64, draftId: String? = nil) -> URL {
        let key = SpecKey(taskId: taskId, draftId: draftId)
        guard key.draftId != nil else { return paths.specDraft(projectId: projectId, taskId: taskId) }
        return paths.specDraftsDirectory(projectId: projectId).appending(path: "\(key.stem).md")
    }

    public func draft(projectId: Int64, taskId: Int64, draftId: String? = nil) throws -> SpecDocument? {
        let url = draftURL(projectId: projectId, taskId: taskId, draftId: draftId)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return try SpecDocument(markdown: text)
    }

    public func write(_ document: SpecDocument, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try document.markdown.write(to: url, atomically: true, encoding: .utf8)
        try writePage(document, for: url)
    }

    public func writePage(_ document: SpecDocument, for draft: URL) throws {
        let page = SpecPageRenderer.pageURL(for: draft)
        let html = SpecPageRenderer().render(document)
        guard (try? String(contentsOf: page, encoding: .utf8)) != html else { return }
        try html.write(to: page, atomically: false, encoding: .utf8)
    }

    public func pageURL(projectId: Int64, taskId: Int64, draftId: String? = nil) -> URL {
        SpecPageRenderer.pageURL(for: draftURL(projectId: projectId, taskId: taskId, draftId: draftId))
    }

    public func ensurePage(projectId: Int64, taskId: Int64, draftId: String? = nil) -> URL? {
        let page = pageURL(projectId: projectId, taskId: taskId, draftId: draftId)
        if let document = try? draft(projectId: projectId, taskId: taskId, draftId: draftId) {
            logged("writing the spec page") { try writePage(document, for: draftURL(projectId: projectId, taskId: taskId, draftId: draftId)) }
        }
        return FileManager.default.fileExists(atPath: page.path) ? page : nil
    }

    public func link(runId: Int64) -> RunSpecLink? {
        guard let data = try? Data(contentsOf: paths.runSpecLink(runId: runId)) else { return nil }
        return try? JSONDecoder().decode(RunSpecLink.self, from: data)
    }

    public func save(_ link: RunSpecLink, runId: Int64) throws {
        let url = paths.runSpecLink(runId: runId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(link).write(to: url, options: .atomic)
    }

    public func runSpec(runId: Int64) -> (link: RunSpecLink, url: URL, document: SpecDocument)? {
        guard let link = link(runId: runId) else { return nil }
        let url = draftURL(projectId: link.projectId, taskId: link.taskId)
        guard let text = try? String(contentsOf: url, encoding: .utf8), let document = try? SpecDocument(markdown: text) else { return nil }
        return (link, url, document)
    }

    public func drafts(projectId: Int64) -> [SpecFile] {
        let directory = paths.specDraftsDirectory(projectId: projectId)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let keyed: [(url: URL, key: SpecKey)] = files.compactMap { url in
            guard url.pathExtension == "md",
                  let key = SpecKey(stem: url.deletingPathExtension().lastPathComponent) else { return nil }
            return (url, key)
        }
        var latestCommittedByTask: [Int64: (runId: Int64, path: String)] = [:]
        if keyed.contains(where: { $0.key.draftId == nil }) {
            for (runId, link) in links() where link.projectId == projectId {
                if let existing = latestCommittedByTask[link.taskId], existing.runId >= runId { continue }
                latestCommittedByTask[link.taskId] = (runId, link.path)
            }
        }
        return keyed
            .map { url, key -> SpecFile in
                let document = (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? SpecDocument(markdown: $0) }
                let committed = key.draftId == nil ? latestCommittedByTask[key.taskId]?.path : nil
                return SpecFile(url: url, relativePath: committed, document: document, taskId: key.taskId, draftId: key.draftId)
            }
            .sorted { ($0.taskId ?? 0, $0.draftId ?? "") > ($1.taskId ?? 0, $1.draftId ?? "") }
    }

    public func committedPath(projectId: Int64, taskId: Int64) -> String? {
        links().filter { $0.link.projectId == projectId && $0.link.taskId == taskId }.max { $0.runId < $1.runId }?.link.path
    }

    func links() -> [(runId: Int64, link: RunSpecLink)] {
        let runs = paths.root.appending(path: "runs", directoryHint: .isDirectory)
        let folders = (try? FileManager.default.contentsOfDirectory(at: runs, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return folders.compactMap { folder in
            guard let runId = Int64(folder.lastPathComponent),
                  let data = try? Data(contentsOf: paths.runSpecLink(runId: runId)),
                  let link = try? decoder.decode(RunSpecLink.self, from: data) else { return nil }
            return (runId, link)
        }
    }

    public static func files(in repository: URL, config: SpecsConfig) -> [SpecFile] {
        let directory = config.directory(in: repository)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                let document = (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? SpecDocument(markdown: $0) }
                return SpecFile(url: url, relativePath: "\(config.folder)/\(url.lastPathComponent)", document: document)
            }
    }

    public static func availablePath(title: String, folder: String, repository: URL, taken: Set<String> = []) -> String {
        let slug = Slug.make(title).nilIfEmpty ?? "spec"
        var candidate = "\(folder)/\(slug).md"
        var counter = 2
        while taken.contains(candidate) || FileManager.default.fileExists(atPath: repository.appending(path: candidate).path) {
            candidate = "\(folder)/\(slug)-\(counter).md"
            counter += 1
        }
        return candidate
    }

    public func pathsInUse(projectId: Int64, excludingTask taskId: Int64) -> Set<String> {
        Set(links().filter { $0.link.projectId == projectId && $0.link.taskId != taskId }.map(\.link.path))
    }
}

extension SpecStore {
    public func adoptMigratedTaskSpecs() {
        guard let database, let tasks = try? database.childTasks() else { return }
        var latestLinked: [Int64: Int64] = [:]
        for (runId, link) in links() where latestLinked[link.taskId].map({ runId > $0 }) ?? true {
            latestLinked[link.taskId] = runId
        }
        for task in tasks {
            guard let taskId = task.id, let parentId = task.parentChatId else { continue }
            for run in (try? database.runs(taskId: taskId)) ?? [] {
                guard let runId = run.id, var link = link(runId: runId), link.taskId == parentId else { continue }
                adoptSpec(of: link, runId: runId, into: taskId, isLatest: latestLinked[parentId] == runId)
                link.taskId = taskId
                logged("saving a spec link") { try save(link, runId: runId) }
            }
        }
    }

    private func adoptSpec(of link: RunSpecLink, runId: Int64, into taskId: Int64, isLatest: Bool) {
        let target = draftURL(projectId: link.projectId, taskId: taskId)
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        let project = (try? database?.project(id: link.projectId)).flatMap { $0 }
        let committed = project.flatMap { try? String(contentsOf: $0.filesRoot.appending(path: link.path), encoding: .utf8) }
        let parentDraft = isLatest ? try? String(contentsOf: draftURL(projectId: link.projectId, taskId: link.taskId), encoding: .utf8) : nil
        guard let text = parentDraft ?? committed, let document = try? SpecDocument(markdown: text) else { return }
        logged("writing a spec") { try write(document, to: target) }
    }
}
