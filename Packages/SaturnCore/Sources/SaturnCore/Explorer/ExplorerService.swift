import Foundation

public struct ExplorerItemInfo: Codable, Sendable, Hashable {
    public var projectId: Int64
    public var id: String
    public var parentId: String?
    public var part: String
    public var level: ExplorerLevel
    public var kind: String
    public var kindLabel: String
    public var tone: ExplorerTone
    public var name: String
    public var sub: String?
    public var path: String?
    public var line: Int?
    public var files: [String]
    public var fileHashes: [String: String]
    public var notes: String
    public var page: ExplorerPage
    public var links: [ExplorerLink]
    public var updatedAt: Date
    public var work: [ExplorerItemWork]

    public init(_ item: ExplorerItem, work: [ExplorerItemWork]) {
        projectId = item.projectId
        id = item.id
        parentId = item.parentId
        part = item.part
        level = item.level
        kind = item.kind
        kindLabel = item.kindLabel
        tone = item.tone
        name = item.name
        sub = item.sub
        path = item.path
        line = item.line
        files = item.files
        fileHashes = item.fileHashes
        notes = item.notes
        page = item.page
        links = item.links
        updatedAt = item.updatedAt
        self.work = work
    }
}

public struct ExplorerSnapshotInfo: Codable, Sendable, Hashable {
    public var commit: String?
    public var generatedAt: Date?
    public var model: String?
    public var baseHead: String
    public var outOfDate: Bool
    public var items: [ExplorerItemInfo]

    public init(commit: String?, generatedAt: Date?, model: String?, baseHead: String, outOfDate: Bool, items: [ExplorerItemInfo]) {
        self.commit = commit
        self.generatedAt = generatedAt
        self.model = model
        self.baseHead = baseHead
        self.outOfDate = outOfDate
        self.items = items
    }
}

@MainActor
public final class ExplorerService {
    public typealias LaunchProvider = @MainActor () -> ExplorerModel.Launch?

    let database: AppDatabase
    let scratch: URL
    let launch: LaunchProvider
    var failureLinger: Duration
    var modelTimeout: Duration
    var activityThrottle: Duration = .milliseconds(300)
    var now: @Sendable () -> Date = { Date() }
    var onChange: @MainActor () -> Void = {}
    public private(set) var runs: [Int64: LiveExplorerRun] = [:]
    private var tasks: [Int64: (token: UUID, task: Task<Void, Never>)] = [:]
    private var starting: Set<Int64> = []
    private var activityBroadcast: Task<Void, Never>?

    public init(
        database: AppDatabase, scratch: URL, failureLinger: Duration = .seconds(60), modelTimeout: Duration = .seconds(1200),
        launch: @escaping LaunchProvider
    ) {
        self.database = database
        self.scratch = scratch
        self.failureLinger = failureLinger
        self.modelTimeout = modelTimeout
        self.launch = launch
    }

    public convenience init(runtime: AgentRuntime, scratch: URL) {
        self.init(database: runtime.database, scratch: scratch) { [weak runtime] in
            guard let runtime, let claude = runtime.claudeExecutable, let environment = try? runtime.launchEnvironment() else { return nil }
            return ExplorerModel.Launch(executable: claude, environment: environment)
        }
    }

    public var liveRuns: [String: LiveExplorerRun] {
        Dictionary(uniqueKeysWithValues: runs.map { (String($0.key), $0.value) })
    }

    public func isRunning(projectId: Int64) -> Bool {
        tasks[projectId] != nil || starting.contains(projectId)
    }

    static func model(for project: Project) -> String {
        let model = ProjectPreferences.load(repository: project.url).role(for: .commander).model
        return ModelCatalog.agentProvider(for: model) == .claude ? model : AgentModel.opus.rawValue
    }

    static func baseHead(of project: Project, git: GitClient) async throws -> (base: String, head: String) {
        guard let base = try await git.baseBranch(of: project.url) else {
            throw ExplorerError.unavailable("This project has no base branch yet.")
        }
        let head = try await git.run(["rev-parse", "refs/heads/\(base)"], in: project.url).trimmingCharacters(in: .whitespacesAndNewlines)
        return (base, head)
    }

    public func start(project: Project, git: GitClient) async throws {
        guard let projectId = project.id else { throw ExplorerError.unavailable("This project isn’t saved.") }
        guard project.host == nil else { throw ExplorerError.unavailable("The Explorer only runs for projects on this Mac.") }
        guard !isRunning(projectId: projectId) else { throw ExplorerError.alreadyRunning }
        starting.insert(projectId)
        defer { starting.remove(projectId) }
        guard let launch = launch() else { throw ExplorerError.unavailable("Claude isn’t set up on this Mac.") }
        let head = try await Self.baseHead(of: project, git: git).head
        let generator = ExplorerGenerator(
            database: database, git: git, model: ExplorerModel(launch: launch, model: Self.model(for: project), timeout: modelTimeout),
            projectId: projectId, repository: project.url, scratch: scratch, now: now
        )
        let token = UUID()
        runs[projectId] = LiveExplorerRun(phase: .mapping, done: 0, total: 1, startedAt: now())
        onChange()
        let report: ExplorerGenerator.Progress = { [weak self] update in
            await self?.progress(projectId: projectId, token: token, update)
        }
        let task = Task { [weak self] in
            do {
                _ = try await generator.generate(commit: head, progress: report)
                self?.finish(projectId: projectId, token: token, error: nil)
            } catch is CancellationError {
                self?.finish(projectId: projectId, token: token, error: nil)
            } catch {
                self?.finish(projectId: projectId, token: token, error: error.localizedDescription)
            }
        }
        tasks[projectId] = (token, task)
    }

    public func cancel(projectId: Int64) {
        guard let entry = tasks.removeValue(forKey: projectId) else {
            if runs[projectId]?.error != nil { clear(projectId: projectId) }
            return
        }
        entry.task.cancel()
        clear(projectId: projectId)
    }

    public func wait(projectId: Int64) async {
        await tasks[projectId]?.task.value
    }

    private func progress(projectId: Int64, token: UUID, _ update: ExplorerProgress) {
        guard tasks[projectId]?.token == token, var run = runs[projectId] else { return }
        switch update {
        case .step(let phase, let done, let total):
            run.phase = phase
            run.done = done
            run.total = total
            runs[projectId] = run
            onChange()
        case .activity(let activity):
            run.record(activity)
            runs[projectId] = run
            scheduleActivityBroadcast()
        }
    }

    private func scheduleActivityBroadcast() {
        guard activityBroadcast == nil else { return }
        let delay = activityThrottle
        activityBroadcast = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            self.activityBroadcast = nil
            self.onChange()
        }
    }

    private func finish(projectId: Int64, token: UUID, error: String?) {
        guard tasks[projectId]?.token == token else { return }
        tasks[projectId] = nil
        guard let error, var run = runs[projectId] else {
            clear(projectId: projectId)
            return
        }
        run.error = error
        runs[projectId] = run
        onChange()
        let linger = failureLinger
        Task { [weak self] in
            try? await Task.sleep(for: linger)
            guard let self, self.tasks[projectId] == nil, self.runs[projectId]?.error == error else { return }
            self.clear(projectId: projectId)
        }
    }

    private func clear(projectId: Int64) {
        guard runs.removeValue(forKey: projectId) != nil else { return }
        onChange()
    }

    public func snapshotInfo(project: Project, git: GitClient, stage: (Chat) -> String) async throws -> ExplorerSnapshotInfo {
        guard let projectId = project.id else { throw ExplorerError.unavailable("This project isn’t saved.") }
        let (base, head) = try await Self.baseHead(of: project, git: git)
        let snapshot = try database.explorerSnapshot(projectId: projectId)
        let items = try database.explorerItems(projectId: projectId)
        let date = now()
        let candidates = try ExplorerWorkCollector.candidates(database: database, projectId: projectId, now: date, stage: stage)
        let changes = await ExplorerWorkCollector(git: git, repository: project.url, base: base, now: date).changes(for: candidates)
        return ExplorerSnapshotInfo(
            commit: snapshot?.commit, generatedAt: snapshot?.generatedAt, model: snapshot?.model, baseHead: head,
            outOfDate: snapshot.map { $0.commit != head } ?? false,
            items: items.map { ExplorerItemInfo($0, work: ExplorerWork.work(for: $0, in: changes)) }
        )
    }
}
