import Foundation
import GRDB

public enum MergeQueueState: String, Codable, Sendable, Hashable, CaseIterable {
    case queued
    case merging
    case conflict
    case resolving
    case held
    case merged
    case failed
    case removed

    public var chip: String {
        switch self {
        case .conflict: "conflict"
        case .resolving: "conflict · resolving"
        default: rawValue
        }
    }

    public var title: String {
        switch self {
        case .queued: "Queued"
        case .merging: "Merging"
        case .conflict: "Conflict"
        case .resolving: "Resolving"
        case .held: "Held"
        case .merged: "Merged"
        case .failed: "Failed"
        case .removed: "Removed"
        }
    }

    public var isRemovable: Bool { ![.merging, .merged, .removed].contains(self) }

    var holdsPlace: Bool { ![.merged, .failed, .removed].contains(self) }
}

public struct MergeQueueItem: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "mergeQueue"

    public var id: Int64?
    public var projectId: Int64
    public var runId: Int64
    public var taskId: Int64
    public var parentChatId: Int64?
    public var position: Int
    public var state: MergeQueueState
    public var conflictFiles: [String]
    public var holdUntilTaskId: Int64?
    public var note: String?
    public var error: String?
    public var enqueuedAt: Date
    public var updatedAt: Date

    public init(
        id: Int64? = nil, projectId: Int64, runId: Int64, taskId: Int64, parentChatId: Int64?, position: Int, state: MergeQueueState = .queued,
        conflictFiles: [String] = [], holdUntilTaskId: Int64? = nil, note: String? = nil, error: String? = nil, enqueuedAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.projectId = projectId
        self.runId = runId
        self.taskId = taskId
        self.parentChatId = parentChatId
        self.position = position
        self.state = state
        self.conflictFiles = conflictFiles
        self.holdUntilTaskId = holdUntilTaskId
        self.note = note
        self.error = error
        self.enqueuedAt = enqueuedAt
        self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let projectId = Column("projectId")
        public static let runId = Column("runId")
        public static let taskId = Column("taskId")
        public static let state = Column("state")
        public static let position = Column("position")
    }
}

public struct MergeQueueEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var projectId: Int64
    public var taskId: Int64
    public var runId: Int64
    public var ownerChatId: Int64?
    public var title: String
    public var state: MergeQueueState
    public var position: Int
    public var conflictFiles: [String]
    public var holdUntilTaskId: Int64?
    public var holdUntilTitle: String?
    public var error: String?

    public init(
        id: Int64, projectId: Int64, taskId: Int64, runId: Int64, ownerChatId: Int64?, title: String, state: MergeQueueState, position: Int,
        conflictFiles: [String] = [], holdUntilTaskId: Int64? = nil, holdUntilTitle: String? = nil, error: String? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.taskId = taskId
        self.runId = runId
        self.ownerChatId = ownerChatId
        self.title = title
        self.state = state
        self.position = position
        self.conflictFiles = conflictFiles
        self.holdUntilTaskId = holdUntilTaskId
        self.holdUntilTitle = holdUntilTitle
        self.error = error
    }

    public static func shown(in chat: Chat, isGlobal: Bool, entries: [MergeQueueEntry]) -> [MergeQueueEntry] {
        entries
            .filter { isGlobal ? $0.ownerChatId == chat.id : $0.projectId == chat.projectId }
            .sorted { ($0.projectId, $0.position) < ($1.projectId, $1.position) }
    }

    public var currentConflict: [String] {
        state == .conflict || state == .resolving ? conflictFiles : []
    }
}

public struct MergeConflictCheckout: Sendable, Hashable {
    public var path: URL
    public var branch: String
    public var base: String
    public var files: [String]
}

public enum MergeQueueError: Error, LocalizedError, Equatable {
    case notQueued(Int64)
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .notQueued(let taskId): "Task \(taskId) isn’t in a merge queue."
        case .invalid(let reason): reason
        }
    }
}

@MainActor
public final class MergeQueue {
    public typealias Wake = @MainActor (_ chat: Chat, _ prompt: String) -> Void

    nonisolated static let blockedPrefix = "Blocked: "
    nonisolated static let identity = ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]

    let database: AppDatabase
    private weak var driver: AgentWorkflowDriver?
    private weak var engine: RunEngine?
    public var wakeCommander: Wake?
    public let mergeAgents: MergeAgents
    public var onChange: (@MainActor () -> Void)?
    public private(set) var entries: [MergeQueueEntry] = []
    private var drains: [Int64: Task<Void, Never>] = [:]
    var clock: @MainActor () -> Date = { .now }

    public init(driver: AgentWorkflowDriver, engine: RunEngine) {
        self.database = driver.runtime.database
        self.driver = driver
        self.engine = engine
        mergeAgents = MergeAgents(runtime: driver.runtime)
        mergeAgents.prepare = { [weak driver] in try await driver?.ensureServer() }
        driver.mergeQueue = self
        mergeAgents.onStopped = { [weak self] projectId, taskId, reason in self?.mergeAgentStopped(projectId: projectId, taskId: taskId, reason: reason) }
        engine.queuedToMerge = { [weak self] run in self?.kick(projectId: run.projectId) }
        refresh()
    }

    // MARK: Queue edits

    @discardableResult
    public func enqueue(run: Run, deliveryBranch: String, baseBranch: String) throws -> MergeQueueItem {
        guard let runId = run.id else { throw MergeQueueError.invalid("The run hasn’t been saved.") }
        if let existing = try item(runId: runId), existing.state.holdsPlace { return existing }
        let task = try database.task(id: run.taskId)
        let parent = try task?.parentChatId ?? database.mainChat(projectId: run.projectId)?.id
        let now = clock()
        let item = try database.writer.write { db in
            let last = try Int.fetchOne(db, sql: "SELECT MAX(position) FROM mergeQueue WHERE projectId = ?", arguments: [run.projectId]) ?? 0
            var item = MergeQueueItem(
                projectId: run.projectId, runId: runId, taskId: run.taskId, parentChatId: parent, position: last + 1, enqueuedAt: now, updatedAt: now
            )
            try item.insert(db)
            try db.execute(sql: "UPDATE run SET deliveryBranch = ?, baseBranch = ? WHERE id = ?", arguments: [deliveryBranch, baseBranch, runId])
            return item
        }
        let place = try pending(projectId: run.projectId).firstIndex { $0.id == item.id }.map { $0 + 1 } ?? 1
        post("Queued “\(title(of: item))” to merge (#\(place))", for: item)
        refresh()
        return item
    }

    public func reorder(projectId: Int64, taskIds: [Int64]) throws {
        let items = try pending(projectId: projectId)
        let named = try taskIds.map { id in
            guard let item = items.first(where: { $0.taskId == id }) else {
                throw MergeQueueError.invalid("Task \(id) isn’t waiting in this project’s merge queue.")
            }
            return item
        }
        guard Set(taskIds).count == taskIds.count else { throw MergeQueueError.invalid("A task appears twice in the new order.") }
        if let merging = named.first(where: { $0.state == .merging }) {
            throw MergeQueueError.invalid("Task \(merging.taskId) is merging right now; leave it out of the new order.")
        }
        let movable = items.filter { $0.state != .merging }
        let slots = movable.map(\.position).sorted()
        let order = named + movable.filter { item in !taskIds.contains(item.taskId) }
        try save(zip(order, slots).map { item, position in
            var moved = item
            moved.position = position
            return moved
        })
    }

    public func hold(taskId: Int64, until blocker: Int64?) throws {
        var item = try requireItem(taskId: taskId)
        guard let blocker else {
            guard item.state == .held else { throw MergeQueueError.invalid("Task \(taskId) isn’t held.") }
            item.state = .queued
            item.holdUntilTaskId = nil
            try save([item])
            kick(projectId: item.projectId)
            return
        }
        guard blocker != taskId else { throw MergeQueueError.invalid("A task can’t wait for itself.") }
        guard [.queued, .held].contains(item.state) else {
            throw MergeQueueError.invalid("Task \(taskId) is \(item.state.chip); only a queued task can be held.")
        }
        if try isMerged(taskId: blocker) { throw MergeQueueError.invalid("Task \(blocker) already merged, so there’s nothing to wait for.") }
        if try self.item(taskId: blocker)?.holdUntilTaskId == taskId {
            throw MergeQueueError.invalid("Task \(blocker) already waits for task \(taskId); holding both would block them forever.")
        }
        item.state = .held
        item.holdUntilTaskId = blocker
        try save([item])
    }

    public func takeConflict(taskId: Int64) async throws -> MergeConflictCheckout {
        var item = try requireItem(taskId: taskId)
        guard item.state == .conflict || item.state == .resolving else {
            throw MergeQueueError.invalid("Task \(taskId) is \(item.state.chip), not in conflict.")
        }
        let target = try await mergeTarget(item)
        let manager = WorktreeManager(project: target.project, git: target.git)
        let worktree = try await deliveryWorktree(item, branch: target.branch, manager: manager, git: target.git)
        if item.state == .resolving, try await isMerging(worktree.path, git: target.git) {
            return MergeConflictCheckout(path: worktree.path, branch: target.branch, base: target.base, files: item.conflictFiles)
        }
        let base = try await latestBase(target.base, in: target.project.url, git: target.git)
        let result = try await target.git.execute(Self.identity + ["merge", "--no-ff", "--no-edit", base], in: worktree.path)
        let files = result.succeeded ? [] : try await unmergedFiles(in: worktree.path, git: target.git)
        if !result.succeeded, files.isEmpty {
            _ = try? await target.git.run(["merge", "--abort"], in: worktree.path)
            throw MergeQueueError.invalid("Merging \(base) into \(target.branch) failed: \(result.standardError.trimmed)")
        }
        item.state = .resolving
        item.conflictFiles = files.isEmpty ? item.conflictFiles : files
        try save([item])
        return MergeConflictCheckout(path: worktree.path, branch: target.branch, base: base, files: files)
    }

    public func requeue(taskId: Int64, summary: String, checks: [String] = []) async throws {
        var item = try requireItem(taskId: taskId)
        guard [.conflict, .resolving, .failed].contains(item.state) else {
            throw MergeQueueError.invalid("Task \(taskId) is \(item.state.chip); only a conflicted or failed task can be requeued.")
        }
        if item.state != .failed {
            try await verifyResolution(item)
        }
        item.state = .queued
        item.error = nil
        item.conflictFiles = []
        item.note = ([summary] + checks.map { "• \($0)" }).joined(separator: "\n")
        try save([item])
        post("Requeued “\(title(of: item))” to merge: \(summary)", for: item)
        kick(projectId: item.projectId)
    }

    public func remove(taskId: Int64, stopMergeAgent: Bool = true) async throws {
        var item = try requireItem(taskId: taskId)
        guard item.state != .merging else {
            throw MergeQueueError.invalid("Task \(taskId) is merging right now, so it can’t be removed. Wait for the merge to finish.")
        }
        item.state = .removed
        item.holdUntilTaskId = nil
        item.conflictFiles = []
        try save([item])
        try releaseHolds(waitingFor: item)
        mergeAgents.cancel(taskId: taskId, projectId: item.projectId, runId: item.runId, stopSession: stopMergeAgent)
        let title = title(of: item)
        let branch = (try? database.run(id: item.runId))??.deliveryBranch
        post("Removed “\(title)” from the merge queue.", for: item)
        postInTask(Self.removedNote(branch: branch), for: item)
        await cancelRun(of: item)
        refresh()
        kick(projectId: item.projectId)
    }

    private func cancelRun(of item: MergeQueueItem) async {
        guard let engine, let run = try? database.run(id: item.runId), run.isActive else { return }
        try? await engine.cancel(run)
        guard let driver, let project = try? database.project(id: item.projectId), let git = try? driver.requireGit(for: project),
              let cancelled = try? database.run(id: item.runId) else { return }
        await driver.cleanUpQueuedRun(cancelled, project: project, git: git)
    }

    static func removedNote(branch: String?) -> String {
        let kept = branch.map { " Its delivery branch \($0) is kept." } ?? ""
        return "Removed from the merge queue; the run is cancelled and won’t merge.\(kept)"
    }

    // MARK: Processing

    public func kick(projectId: Int64) {
        guard drains[projectId] == nil else { return }
        drains[projectId] = Task { [weak self] in
            await self?.drain(projectId: projectId)
            self?.drains[projectId] = nil
        }
    }

    public func waitUntilIdle(projectId: Int64) async {
        while let drain = drains[projectId] { await drain.value }
    }

    func drain(projectId: Int64) async {
        while let processed = await processNext(projectId: projectId), processed.state != .failed || processed.error?.hasPrefix(Self.blockedPrefix) != true {}
    }

    @discardableResult
    public func processNext(projectId: Int64) async -> MergeQueueItem? {
        guard let next = try? nextItem(projectId: projectId) else { return nil }
        do {
            return try await merge(next)
        } catch {
            return try? fail(next, error.localizedDescription)
        }
    }

    public func recover() throws {
        let now = clock()
        try database.writer.write { db in
            try db.execute(sql: "UPDATE mergeQueue SET state = ?, updatedAt = ? WHERE state = ?", arguments: [MergeQueueState.queued.rawValue, now, MergeQueueState.merging.rawValue])
        }
        let projects = try database.writer.read { db in
            try Int64.fetchAll(db, sql: "SELECT DISTINCT projectId FROM mergeQueue WHERE state IN (?, ?)", arguments: [MergeQueueState.queued.rawValue, MergeQueueState.merged.rawValue])
        }
        refresh()
        projects.forEach { kick(projectId: $0) }
    }

    private func nextItem(projectId: Int64) throws -> MergeQueueItem? {
        let items = try pending(projectId: projectId)
        if items.contains(where: { $0.state == .merging }) { return nil }
        if try isBlocked(projectId: projectId) { return nil }
        if let landed = try unfinishedMerge(projectId: projectId) { return landed }
        return items.first { $0.state == .queued && !isFinishing($0) }
    }

    private func isFinishing(_ item: MergeQueueItem) -> Bool {
        guard let run = (try? database.run(id: item.runId)) ?? nil else { return false }
        return run.status != .queuedToMerge && run.isActive
    }

    private func merge(_ queued: MergeQueueItem) async throws -> MergeQueueItem {
        var item = queued
        guard let run = try database.run(id: item.runId), run.status == .queuedToMerge else {
            return try drop(item)
        }
        if item.state == .merged { return try await land(item, run: run, sha: nil) }
        let target = try await mergeTarget(item)
        item.state = .merging
        item.error = nil
        try save([item])
        do {
            try await AgentWorkflowDriver.requireSafeMerge(into: target.base, project: target.project, git: target.git)
        } catch {
            return try block(item, reason: error.localizedDescription)
        }
        let repository = target.project.url
        try await fastForwardToOrigin(target.base, in: repository, git: target.git)
        guard let delivery = try await deliveryRef(target.branch, in: repository, git: target.git) else {
            return try fail(item, "\(target.branch) no longer exists locally or on origin.")
        }
        if try await target.git.execute(["merge-base", "--is-ancestor", delivery, target.base], in: repository).succeeded {
            return try await land(item, run: run, sha: nil)
        }
        switch try await integrate(delivery, onto: target.base, item: item, repository: repository, git: target.git) {
        case .conflict(let files):
            return try conflict(item, files: files)
        case .clean(let sha):
            try await AgentWorkflowDriver.requireSafeMerge(into: target.base, project: target.project, git: target.git)
            try await target.git.run(["merge", "--ff-only", sha], in: repository)
            item.state = .merged
            try save([item])
            return try await land(item, run: run, sha: sha)
        }
    }

    private enum Integration {
        case clean(String)
        case conflict([String])
    }

    private func integrate(_ delivery: String, onto base: String, item: MergeQueueItem, repository: URL, git: GitClient) async throws -> Integration {
        let manager = WorktreeManager(repository: repository, git: git)
        let path = try manager.path(forAgent: "merge-queue-\(item.id ?? 0)")
        if (try? await git.fileSystem.fileExists(path)) == true {
            _ = try? await git.run(["worktree", "remove", "--force", path.path], in: repository)
        }
        try await manager.ensureExcluded()
        try await git.fileSystem.createDirectory(manager.crewDirectory)
        try await git.run(["worktree", "add", "--detach", path.path, base], in: repository)
        let outcome: Result<Integration, any Error>
        do {
            outcome = .success(try await mergeInWorktree(delivery, at: path, git: git))
        } catch {
            outcome = .failure(error)
        }
        _ = try? await git.run(["worktree", "remove", "--force", path.path], in: repository)
        return try outcome.get()
    }

    private func mergeInWorktree(_ delivery: String, at path: URL, git: GitClient) async throws -> Integration {
        let result = try await git.execute(Self.identity + ["merge", "--no-ff", "--no-edit", delivery], in: path)
        if result.succeeded {
            return .clean(try await git.run(["rev-parse", "HEAD"], in: path).trimmed)
        }
        let files = try await unmergedFiles(in: path, git: git)
        _ = try? await git.run(["merge", "--abort"], in: path)
        guard !files.isEmpty else { throw MergeQueueError.invalid("Merging \(delivery) failed: \(result.standardError.trimmed)") }
        return .conflict(files)
    }

    private func land(_ merged: MergeQueueItem, run: Run, sha: String?) async throws -> MergeQueueItem {
        guard let engine else { throw MergeQueueError.invalid("Saturn’s run engine is gone.") }
        var item = merged
        item.state = .merged
        item.conflictFiles = []
        try save([item])
        mergeAgents.landed(taskId: item.taskId, projectId: item.projectId)
        let target = try await mergeTarget(item)
        let repository = target.project.url
        let short = try await target.git.run(["rev-parse", "--short", sha ?? target.base], in: repository).trimmed
        let local = try await target.git.hasCommit("refs/heads/\(target.branch)", in: repository)
        if let driver {
            try await driver.deleteBranch(target.branch, local: local, in: repository, git: target.git)
        }
        let summary = "Merged “\(run.title)” into \(target.base) · \(short)"
        post(summary, for: item)
        try releaseHolds(waitingFor: item)
        if let completed = try engine.completeQueuedMerge(runID: item.runId, summary: summary) {
            await driver?.cleanUpQueuedRun(completed, project: target.project, git: target.git)
        }
        return item
    }

    private func releaseHolds(waitingFor item: MergeQueueItem) throws {
        let items = try pending(projectId: item.projectId)
        let waiting = items.filter { $0.state == .held && $0.holdUntilTaskId == item.taskId }
        guard !waiting.isEmpty else { return }
        let front = (items.filter { $0.state == .queued }.map(\.position).min() ?? item.position + 1) - waiting.count
        try save(waiting.enumerated().map { offset, held in
            var released = held
            released.state = .queued
            released.holdUntilTaskId = nil
            released.position = front + offset
            return released
        })
    }

    private func conflict(_ conflicted: MergeQueueItem, files: [String]) throws -> MergeQueueItem {
        var item = conflicted
        item.state = .conflict
        item.conflictFiles = files
        try save([item])
        let title = title(of: item)
        post("Conflict merging “\(title)” in \(files.joined(separator: ", ")). The merge agent is resolving it.", for: item)
        wakeMergeAgent(item, Self.conflictPrompt(item, title: title, base: (try? database.run(id: item.runId))??.baseBranch ?? "the base branch"))
        return item
    }

    private func block(_ blocked: MergeQueueItem, reason: String) throws -> MergeQueueItem {
        var item = blocked
        item.state = .failed
        item.error = Self.blockedPrefix + reason
        try save([item])
        post("Merge queue blocked: \(reason)", for: item)
        wakeMergeAgent(item, Self.blockedPrompt(item, title: title(of: item), reason: reason))
        return item
    }

    private func fail(_ failed: MergeQueueItem, _ message: String) throws -> MergeQueueItem {
        var item = failed
        item.state = .failed
        item.error = message
        try save([item])
        let title = title(of: item)
        post("Couldn’t merge “\(title)”: \(message)", for: item)
        wakeMergeAgent(item, Self.failurePrompt(item, title: title, error: message))
        return item
    }

    private func drop(_ stale: MergeQueueItem) throws -> MergeQueueItem {
        var item = stale
        let merged = (try database.run(id: item.runId))?.mergedAt != nil
        item.state = merged ? .merged : .failed
        item.error = merged ? nil : "The run no longer waits to merge."
        try save([item])
        return item
    }

    // MARK: Git helpers

    struct Target {
        var project: Project
        var git: GitClient
        var branch: String
        var base: String
    }

    func mergeTarget(_ item: MergeQueueItem) async throws -> Target {
        guard let driver else { throw MergeQueueError.invalid("Saturn’s workflow driver is gone.") }
        guard let project = try database.project(id: item.projectId) else { throw MergeQueueError.invalid("The project is gone.") }
        guard let run = try database.run(id: item.runId), let branch = run.deliveryBranch else {
            throw MergeQueueError.invalid("The run has no delivery branch to merge.")
        }
        let git = try driver.requireGit(for: project)
        var base = run.baseBranch
        if base == nil { base = try await git.baseBranch(of: project.url) }
        return Target(project: project, git: git, branch: branch, base: base ?? "main")
    }

    private func fastForwardToOrigin(_ base: String, in repository: URL, git: GitClient) async throws {
        guard try await git.execute(["remote", "get-url", "origin"], in: repository).succeeded else { return }
        try await git.run(["fetch", "origin"], in: repository)
        if try await git.hasCommit("refs/remotes/origin/\(base)", in: repository) {
            try await git.run(["merge", "--ff-only", "origin/\(base)"], in: repository)
        }
    }

    private func latestBase(_ base: String, in repository: URL, git: GitClient) async throws -> String {
        guard try await git.execute(["remote", "get-url", "origin"], in: repository).succeeded else { return base }
        _ = try? await git.run(["fetch", "origin"], in: repository)
        guard try await git.hasCommit("refs/remotes/origin/\(base)", in: repository) else { return base }
        let behind = try await git.execute(["merge-base", "--is-ancestor", base, "origin/\(base)"], in: repository).succeeded
        return behind ? "origin/\(base)" : base
    }

    private func deliveryRef(_ branch: String, in repository: URL, git: GitClient) async throws -> String? {
        if try await git.hasCommit("refs/heads/\(branch)", in: repository) { return branch }
        if try await git.hasCommit("refs/remotes/origin/\(branch)", in: repository) { return "origin/\(branch)" }
        return nil
    }

    private func unmergedFiles(in directory: URL, git: GitClient) async throws -> [String] {
        try await git.run(["diff", "--name-only", "--diff-filter=U"], in: directory).split(separator: "\n").map(String.init)
    }

    private func isMerging(_ worktree: URL, git: GitClient) async throws -> Bool {
        try await git.execute(["rev-parse", "-q", "--verify", "MERGE_HEAD"], in: worktree).succeeded
    }

    func deliveryWorktree(_ item: MergeQueueItem, branch: String, manager: WorktreeManager, git: GitClient) async throws -> Worktree {
        if let existing = try await manager.list().first(where: { $0.branch == branch }) { return existing }
        return try await manager.restore(at: try manager.path(forAgent: "delivery-run-\(item.runId)"), branch: branch)
    }

    private func verifyResolution(_ item: MergeQueueItem) async throws {
        let target = try await mergeTarget(item)
        let repository = target.project.url
        let manager = WorktreeManager(project: target.project, git: target.git)
        if let worktree = try await manager.list().first(where: { $0.branch == target.branch }) {
            let unmerged = try await unmergedFiles(in: worktree.path, git: target.git)
            if !unmerged.isEmpty {
                throw MergeQueueError.invalid("These files still have unmerged paths: \(unmerged.joined(separator: ", ")). Resolve them, `git add` them and commit, then requeue.")
            }
            if try await isMerging(worktree.path, git: target.git) {
                throw MergeQueueError.invalid("The merge in \(worktree.path.path) isn’t committed yet. Run `git commit --no-edit`, then requeue.")
            }
        }
        let marked = try await target.git.execute(["grep", "-l", "-E", "^(<{7}|>{7})( |$)", target.branch, "--"] + item.conflictFiles, in: repository)
        if marked.succeeded {
            let files = marked.standardOutput.split(separator: "\n").map { String($0.split(separator: ":", maxSplits: 1).last ?? $0) }
            throw MergeQueueError.invalid("Conflict markers are still committed in \(files.joined(separator: ", ")). Remove them, commit, then requeue.")
        }
        let base = try await latestBase(target.base, in: repository, git: target.git)
        guard try await target.git.execute(["merge-base", "--is-ancestor", base, target.branch], in: repository).succeeded else {
            throw MergeQueueError.invalid("\(target.branch) doesn’t contain the latest \(base) yet. Call take_merge_conflict again to merge it in, resolve, commit, then requeue.")
        }
    }

    // MARK: Storage

    public func items(projectId: Int64) throws -> [MergeQueueItem] {
        try database.writer.read { db in
            try MergeQueueItem.filter(MergeQueueItem.Columns.projectId == projectId).order(MergeQueueItem.Columns.position, Column("id")).fetchAll(db)
        }
    }

    func pending(projectId: Int64) throws -> [MergeQueueItem] {
        try items(projectId: projectId).filter(\.state.holdsPlace)
    }

    public func item(taskId: Int64) throws -> MergeQueueItem? {
        try database.writer.read { db in
            try MergeQueueItem.filter(MergeQueueItem.Columns.taskId == taskId).order(Column("id").desc).fetchOne(db)
        }
    }

    func item(runId: Int64) throws -> MergeQueueItem? {
        try database.writer.read { db in
            try MergeQueueItem.filter(MergeQueueItem.Columns.runId == runId).order(Column("id").desc).fetchOne(db)
        }
    }

    private func requireItem(taskId: Int64) throws -> MergeQueueItem {
        guard let item = try item(taskId: taskId), item.state != .merged, item.state != .removed else { throw MergeQueueError.notQueued(taskId) }
        return item
    }

    private func isMerged(taskId: Int64) throws -> Bool {
        try item(taskId: taskId)?.state == .merged
    }

    private func isBlocked(projectId: Int64) throws -> Bool {
        try items(projectId: projectId).contains { $0.state == .failed && $0.error?.hasPrefix(Self.blockedPrefix) == true && isWaiting($0) }
    }

    private func unfinishedMerge(projectId: Int64) throws -> MergeQueueItem? {
        try items(projectId: projectId).first { $0.state == .merged && isWaiting($0) }
    }

    private func isWaiting(_ item: MergeQueueItem) -> Bool {
        (try? database.run(id: item.runId))??.status == .queuedToMerge
    }

    private func save(_ changed: [MergeQueueItem]) throws {
        guard !changed.isEmpty else { return }
        let now = clock()
        try database.writer.write { db in
            for var item in changed {
                item.updatedAt = now
                try item.update(db)
            }
        }
        refresh()
    }

    public func refresh() {
        let fresh = (try? liveEntries()) ?? entries
        guard fresh != entries else { return }
        entries = fresh
        onChange?()
    }

    private func liveEntries() throws -> [MergeQueueEntry] {
        try database.writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT mergeQueue.*, task.title AS title, blocker.title AS holdUntilTitle, parent.closedAt AS parentClosedAt, parent.projectId AS parentProjectId
                FROM mergeQueue
                JOIN run ON run.id = mergeQueue.runId
                JOIN task ON task.id = mergeQueue.taskId
                LEFT JOIN task AS blocker ON blocker.id = mergeQueue.holdUntilTaskId
                LEFT JOIN task AS parent ON parent.id = mergeQueue.parentChatId
                WHERE mergeQueue.state NOT IN (?, ?) AND run.status = ?
                ORDER BY mergeQueue.projectId, mergeQueue.position, mergeQueue.id
                """, arguments: [MergeQueueState.merged.rawValue, MergeQueueState.removed.rawValue, RunStatus.queuedToMerge.rawValue])
            var places: [Int64: Int] = [:]
            return try rows.map { row in
                let item = try MergeQueueItem(row: row)
                let place = (places[item.projectId] ?? 0) + 1
                places[item.projectId] = place
                let orphaned = item.parentChatId == nil || (row["parentClosedAt"] as Date?) != nil
                let owner = orphaned ? try AppDatabase.mainChat(projectId: row["parentProjectId"] ?? item.projectId, db: db)?.id : item.parentChatId
                return MergeQueueEntry(
                    id: item.id ?? 0, projectId: item.projectId, taskId: item.taskId, runId: item.runId, ownerChatId: owner,
                    title: row["title"], state: item.state, position: place, conflictFiles: item.conflictFiles,
                    holdUntilTaskId: item.holdUntilTaskId, holdUntilTitle: row["holdUntilTitle"], error: item.error
                )
            }
        }
    }

    // MARK: Chat notes

    func title(of item: MergeQueueItem) -> String {
        (try? database.task(id: item.taskId))??.title ?? "task \(item.taskId)"
    }

    func ownerChat(of item: MergeQueueItem) -> Chat? {
        let parent = item.parentChatId.flatMap { try? database.task(id: $0) }
        if let parent, parent.closedAt == nil { return parent }
        return try? database.ensureMainChat(projectId: parent?.projectId ?? item.projectId)
    }

    private func post(_ text: String, for item: MergeQueueItem) {
        guard let chat = ownerChat(of: item), let chatId = chat.id else { return }
        _ = try? database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: text, createdAt: clock()))
    }

    private func postInTask(_ text: String, for item: MergeQueueItem) {
        _ = try? database.insert(ChatMessage(projectId: item.projectId, taskId: item.taskId, kind: .note, text: text, createdAt: clock()))
    }

    private func wakeMergeAgent(_ item: MergeQueueItem, _ prompt: String) {
        mergeAgents.assign(taskId: item.taskId, projectId: item.projectId, prompt: prompt)
    }

    func commanderChat(projectId: Int64) -> Chat? {
        try? database.ensureMainChat(projectId: projectId)
    }

    private func mergeAgentStopped(projectId: Int64, taskId: Int64, reason: String) {
        guard let chat = commanderChat(projectId: projectId), let chatId = chat.id else { return }
        _ = try? database.insert(ChatMessage(
            projectId: projectId, taskId: chatId, kind: .note, text: "\(reason) Task \(taskId) waits in the merge queue.",
            title: MergeReportTitle(taskId: taskId, state: .blocked).text, createdAt: clock()
        ))
        wakeCommander?(chat, Self.stoppedPrompt(taskId: taskId, reason: reason))
    }

    func report(_ report: MergeReport, taskId: Int64, projectId: Int64) -> MergeReportState {
        let item = try? item(taskId: taskId)
        let state = MergeReportState.of(report, item: item)
        let title = item.map { self.title(of: $0) } ?? "task \(taskId)"
        if let chat = commanderChat(projectId: projectId), let chatId = chat.id {
            var text = "Merge agent · “\(title)”: \(report.summary)"
            if let question = report.question, report.needsUser { text += "\nNeeds you: \(question)" }
            _ = try? database.insert(ChatMessage(
                projectId: projectId, taskId: chatId, kind: .note, text: text, title: MergeReportTitle(taskId: taskId, state: state).text, createdAt: clock()
            ))
            wakeCommander?(chat, Self.reportPrompt(report, taskId: taskId, title: title, state: state))
        }
        if state == .needsUser {
            mergeAgents.awaitUser(projectId: projectId)
        } else {
            mergeAgents.finish(projectId: projectId)
        }
        return state
    }

    static func conflictPrompt(_ item: MergeQueueItem, title: String, base: String) -> String {
        """
        Saturn merge queue (not written by the user): merging task \(item.taskId) “\(title)” into \(base) conflicts in \(item.conflictFiles.joined(separator: ", ")). The queue moved on to the next item. Resolve it:
        1. Call `\(HandoffTool.takeMergeConflict.qualifiedName)` with task_id \(item.taskId). It gives you a worktree on the task’s delivery branch with the latest \(base) merged in and the conflict markers left in.
        2. Resolve every conflict so both sides’ changes keep working, and remove every marker.
        3. Run the test suites for the areas the conflicting files touch, each under `timeout` (start long suites in the background and wait with an until-loop, as AGENTS.md says), plus the builds of those areas.
        4. Commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with a short summary and the commands you ran. The task goes back to its old place in the queue.
        5. Call `\(HandoffTool.reportToCommander.qualifiedName)` with what you resolved and the checks you ran.
        Report with needs_user only if the two sides make incompatible product choices you can’t reconcile. Never ask about merge mechanics.
        """
    }

    static func blockedPrompt(_ item: MergeQueueItem, title: String, reason: String) -> String {
        """
        Saturn merge queue (not written by the user): the project’s main checkout is blocked, so task \(item.taskId) “\(title)” can’t merge and the queue has stopped. \(reason)
        Don’t change the main checkout yourself. Call `\(HandoffTool.reportToCommander.qualifiedName)` once with needs_user true and a question asking the user to fix it. When the Commander tells you it’s fixed, call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(item.taskId) and the queue resumes, then report again.
        """
    }

    static func failurePrompt(_ item: MergeQueueItem, title: String, error: String) -> String {
        """
        Saturn merge queue (not written by the user): task \(item.taskId) “\(title)” couldn’t merge: \(error)
        The queue moved on. Find the cause with `\(HandoffTool.readChat.qualifiedName)` or git, fix it, call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(item.taskId), then `\(HandoffTool.reportToCommander.qualifiedName)`. Report with needs_user only if it needs the user’s decision.
        """
    }

    static func reportPrompt(_ report: MergeReport, taskId: Int64, title: String, state: MergeReportState) -> String {
        let head = "Saturn merge report (not written by the user): the project’s merge agent \(state.phrase) task \(taskId) “\(title)”: \(report.summary)"
        guard report.needsUser, let question = report.question else {
            return "\(head)\nTell the user what matters in a line or two. The merge agent handles conflicts; don’t resolve them yourself."
        }
        return """
            \(head)
            It needs the user: \(question)
            Ask the user with `\(HandoffTool.askHuman.qualifiedName)`, then pass their answer to the merge agent with `\(HandoffTool.messageMergeAgent.qualifiedName)`.
            """
    }

    static func stoppedPrompt(taskId: Int64, reason: String) -> String {
        "Saturn merge queue (not written by the user): \(reason) Task \(taskId) waits in the merge queue. Tell the user briefly; when they want it retried, ask the merge agent with `\(HandoffTool.messageMergeAgent.qualifiedName)`."
    }
}

public enum MergeReportState: String, Sendable, Hashable, CaseIterable {
    case resolved
    case blocked
    case needsUser = "needs-user"

    var phrase: String {
        switch self {
        case .resolved: "resolved"
        case .blocked: "is blocked on"
        case .needsUser: "needs the user for"
        }
    }

    static func of(_ report: MergeReport, item: MergeQueueItem?) -> MergeReportState {
        if report.needsUser { return .needsUser }
        return [.queued, .merging, .merged].contains(item?.state) ? .resolved : .blocked
    }
}

public struct MergeReportTitle: Sendable, Hashable {
    public nonisolated static let marker = "merge-report"
    public var taskId: Int64
    public var state: MergeReportState

    public init(taskId: Int64, state: MergeReportState) {
        self.taskId = taskId
        self.state = state
    }

    public var text: String { "\(Self.marker):\(taskId):\(state.rawValue)" }

    public static func parse(_ title: String?) -> MergeReportTitle? {
        let parts = title?.split(separator: ":", omittingEmptySubsequences: false).map(String.init) ?? []
        guard parts.count == 3, parts[0] == marker, let taskId = Int64(parts[1]), let state = MergeReportState(rawValue: parts[2]) else { return nil }
        return MergeReportTitle(taskId: taskId, state: state)
    }
}
