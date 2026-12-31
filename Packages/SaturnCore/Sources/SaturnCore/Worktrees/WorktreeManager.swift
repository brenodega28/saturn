import Foundation

public enum WorktreeError: Error, LocalizedError, Equatable {
    case invalidName(String)
    case alreadyExists(agent: String)
    case notFound(agent: String)
    case outsideCrewDirectory(URL)
    case noCommits
    case branchMissing(String)
    case removalFailed(path: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .branchMissing(let branch): "The branch \(branch) no longer exists."
        case .removalFailed(let path, let reason): "Saturn couldn’t delete \(path): \(reason)"
        case .invalidName(let name): "“\(name)” can’t be used as a worktree name."
        case .alreadyExists(let agent): "A worktree for \(agent) already exists."
        case .notFound(let agent): "No worktree found for \(agent)."
        case .outsideCrewDirectory(let url): "\(url.path) is not inside \(WorktreeManager.directoryName)/."
        case .noCommits: "The repository has no commits yet. Make a first commit before creating worktrees."
        }
    }
}

public struct WorktreeManager: Sendable {
    public static let directoryName = ".crew"
    public static let branchPrefix = ProjectPreferences.defaultBranchPrefix

    public let repository: URL
    public let branchPrefix: String
    private let git: GitClient
    private let fileSystem: any ProjectFileSystem

    public init(project: Project, git: GitClient) {
        self.init(repository: project.url, git: git, branchPrefix: ProjectPreferences.load(repository: project.filesRoot).branchPrefix)
    }

    public init(repository: URL, git: GitClient, fileSystem: (any ProjectFileSystem)? = nil, branchPrefix: String? = nil) {
        let fileSystem = fileSystem ?? git.sshClient.map { SSHFileSystem(client: $0) as any ProjectFileSystem } ?? LocalFileSystem()
        self.repository = fileSystem.isLocal ? repository.standardizedFileURL : URL(fileURLWithPath: fileSystem.canonicalPath(repository), isDirectory: true)
        self.git = git
        self.fileSystem = fileSystem
        self.branchPrefix = branchPrefix ?? (fileSystem.isLocal ? ProjectPreferences.load(repository: repository).branchPrefix : ProjectPreferences.defaultBranchPrefix)
    }

    public static func make(repository: URL, git: GitClient, fileSystem: any ProjectFileSystem) async -> WorktreeManager {
        let text = try? await fileSystem.readText(ProjectPreferences.file(in: repository))
        let prefix = text.flatMap { $0 }.map { ProjectPreferences.parse($0).branchPrefix }
        return WorktreeManager(repository: repository, git: git, fileSystem: fileSystem, branchPrefix: prefix)
    }

    public var crewDirectory: URL {
        repository.appending(path: Self.directoryName, directoryHint: .isDirectory)
    }

    public func path(forAgent agent: String) throws -> URL {
        crewDirectory.appending(path: try validSlug(agent), directoryHint: .isDirectory)
    }

    public func branchName(agent: String, slug: String) throws -> String {
        "\(branchPrefix)/\(try validSlug(agent))/\(try validSlug(slug))"
    }

    @discardableResult
    public func create(agent: String, slug: String, from baseRef: String? = nil, replacingStale: Bool = false) async throws -> Worktree {
        let path = try path(forAgent: agent)
        let branch = try branchName(agent: agent, slug: slug)
        if replacingStale {
            try await clearStale(path: path)
        }
        guard try await !fileSystem.fileExists(path) else {
            throw WorktreeError.alreadyExists(agent: path.lastPathComponent)
        }

        guard try await git.hasCommit(baseRef ?? "HEAD", in: repository) else {
            throw WorktreeError.noCommits
        }

        try await ensureExcluded()
        try await fileSystem.createDirectory(crewDirectory)
        let resetsBranch = replacingStale ? try await isUnusedBranch(branch) : false
        let branchFlag = resetsBranch ? "-B" : "-b"
        try await git.run(["worktree", "add", branchFlag, branch, path.path] + (baseRef.map { [$0] } ?? []), in: repository)

        guard let worktree = try await list().first(where: { samePath($0.path, path) }) else {
            throw WorktreeError.notFound(agent: path.lastPathComponent)
        }
        return worktree
    }

    @discardableResult
    public func restore(at path: URL, branch: String) async throws -> Worktree {
        guard isInsideCrewDirectory(path) else { throw WorktreeError.outsideCrewDirectory(path) }
        guard try await !fileSystem.fileExists(path) else {
            throw WorktreeError.alreadyExists(agent: path.lastPathComponent)
        }
        guard try await git.hasCommit("refs/heads/\(branch)", in: repository) else {
            throw WorktreeError.branchMissing(branch)
        }
        try await ensureExcluded()
        try await git.run(["worktree", "prune"], in: repository)
        try await fileSystem.createDirectory(crewDirectory)
        try await git.run(["worktree", "add", path.path, branch], in: repository)
        guard let worktree = try await list().first(where: { samePath($0.path, path) }) else {
            throw WorktreeError.notFound(agent: path.lastPathComponent)
        }
        return worktree
    }

    public func list() async throws -> [Worktree] {
        try await allRegistered().filter { isInsideCrewDirectory($0.path) }
    }

    public func remove(_ worktree: Worktree, force: Bool, deleteBranch: Bool) async throws {
        guard isInsideCrewDirectory(worktree.path) else {
            throw WorktreeError.outsideCrewDirectory(worktree.path)
        }
        try await git.run(["worktree", "remove"] + (force ? ["--force"] : []) + [worktree.path.path], in: repository)
        if deleteBranch, let branch = worktree.branch {
            try await git.run(["branch", "-D", branch], in: repository)
        }
    }

    public func forceRemove(_ worktree: Worktree, deleteBranch: Bool, stopHolders: @Sendable () async -> Void = {}) async throws {
        guard isInsideCrewDirectory(worktree.path) else {
            throw WorktreeError.outsideCrewDirectory(worktree.path)
        }
        let removed = try await git.execute(["worktree", "remove", "--force", worktree.path.path], in: repository)
        if !removed.succeeded {
            await stopHolders()
            let retried = try await git.execute(["worktree", "remove", "--force", "--force", worktree.path.path], in: repository)
            if !retried.succeeded {
                try await removeFolder(worktree.path, stopHolders: stopHolders)
            }
        }
        try await git.run(["worktree", "prune"], in: repository)
        if deleteBranch, let branch = worktree.branch, try await isUnusedBranch(branch) {
            try await git.run(["branch", "-D", branch], in: repository)
        }
    }

    public func removeFolder(_ folder: URL, stopHolders: @Sendable () async -> Void = {}) async throws {
        guard isInsideCrewDirectory(folder) else {
            throw WorktreeError.outsideCrewDirectory(folder)
        }
        var lastError: (any Error)?
        for attempt in 0..<Self.folderRemovalAttempts {
            guard try await fileSystem.fileExists(folder) else { return }
            do {
                try await fileSystem.removeItem(folder)
                return
            } catch {
                lastError = error
                await stopHolders()
                try? await Task.sleep(for: .milliseconds(200 * (attempt + 1)))
            }
        }
        if try await fileSystem.fileExists(folder), let lastError {
            throw WorktreeError.removalFailed(path: folder.path, reason: lastError.localizedDescription)
        }
    }

    static let folderRemovalAttempts = 4

    public func ensureExcluded() async throws {
        let excludeFile = try await commonDirectory().appending(path: "info/exclude")
        let entry = "/\(Self.directoryName)/"
        let existing = (try await fileSystem.readText(excludeFile)) ?? ""
        let lines = existing.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.contains(where: { [entry, "\(Self.directoryName)/", Self.directoryName, "/\(Self.directoryName)"].contains($0) }) else {
            return
        }
        try await fileSystem.createDirectory(excludeFile.deletingLastPathComponent())
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        try await fileSystem.writeText(existing + separator + entry + "\n", to: excludeFile)
    }

    public func recover() async throws -> WorktreeRecovery {
        try await ensureExcluded()
        let listed = try await list()
        let pruned = listed.filter(\.isPrunable)
        let worktrees: [Worktree]
        if pruned.isEmpty {
            worktrees = listed
        } else {
            try await git.run(["worktree", "prune"], in: repository)
            worktrees = try await list()
        }
        let registered = Set(worktrees.map { canonicalPath($0.path) })
        let orphaned = try await fileSystem.subdirectories(of: crewDirectory)
            .filter { !registered.contains(canonicalPath($0)) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return WorktreeRecovery(worktrees: worktrees, pruned: pruned, orphanedDirectories: orphaned)
    }

    private func commonDirectory() async throws -> URL {
        if fileSystem.isLocal {
            let dotGit = repository.appending(path: ".git", directoryHint: .isDirectory)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory),
               isDirectory.boolValue,
               FileManager.default.fileExists(atPath: dotGit.appending(path: "HEAD").path) {
                return dotGit
            }
        }
        return try await git.commonDirectory(of: repository)
    }

    public func deleteOrphanedDirectory(_ directory: URL) async throws {
        guard isInsideCrewDirectory(directory), !samePath(directory, crewDirectory) else {
            throw WorktreeError.outsideCrewDirectory(directory)
        }
        try await fileSystem.removeItem(directory)
    }

    private func clearStale(path: URL) async throws {
        try await git.run(["worktree", "prune"], in: repository)
        let registered = try await allRegistered()
        if let existing = registered.first(where: { samePath($0.path, path) }) {
            try await forceRemove(existing, deleteBranch: false)
        } else if try await fileSystem.fileExists(path) {
            try await removeFolder(path)
        }
    }

    private func isUnusedBranch(_ branch: String) async throws -> Bool {
        guard try await git.hasCommit("refs/heads/\(branch)", in: repository) else { return false }
        return try await !allRegistered().contains { $0.branch == branch }
    }

    private func allRegistered() async throws -> [Worktree] {
        Worktree.parsePorcelain(try await git.run(["worktree", "list", "--porcelain"], in: repository))
    }

    private func validSlug(_ name: String) throws -> String {
        let slug = Slug.make(name)
        guard !slug.isEmpty else { throw WorktreeError.invalidName(name) }
        return slug
    }

    private func isInsideCrewDirectory(_ url: URL) -> Bool {
        canonicalPath(url).hasPrefix(canonicalPath(crewDirectory) + "/")
    }

    private func samePath(_ lhs: URL, _ rhs: URL) -> Bool {
        canonicalPath(lhs) == canonicalPath(rhs)
    }

    private func canonicalPath(_ url: URL) -> String {
        fileSystem.canonicalPath(url)
    }
}
