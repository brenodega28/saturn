import Foundation
import GRDB

extension AgentRunDriver {
    func projectConfig(for agent: Agent) throws -> ProjectConfig {
        try projectAndConfig(for: agent).1
    }

    static func planReceipt(count: Int) -> String {
        "Plan received with \(count) tasks. The build starts now. End your turn; don’t ask the user to approve the plan."
    }

    func crewModels(for plan: Plan, agent: Agent, config: ProjectConfig) throws -> Plan {
        let steps = checkerSteps(runId: agent.runId)
        guard let workers = agent.runId.flatMap({ SpecApproval.workers(runId: $0, paths: runtime.paths) }) else {
            if let chat = taskChat(of: agent), chat.kind == .task { try validateModels(plan, chat: chat, agent: agent, checkerSteps: steps) }
            return plan
        }
        if let excess = SpecApproval.excess(plan: plan, workers: workers) {
            throw HandoffError.notAllowed("\(excess). Plan within the approved workers, or ask the user with `\(HandoffTool.askHuman.qualifiedName)` whether to go back to the Commander to revise the spec.")
        }
        let crew = SpecCrew(workers: workers, checkerSteps: steps)
        let problems = crew.offSpecProblems(in: plan)
        guard problems.isEmpty else {
            throw HandoffError.notAllowed((problems + ["Fix the plan and call `\(HandoffTool.submitPlan.qualifiedName)` again."]).joined(separator: "\n"))
        }
        return crew.filling(plan)
    }

    func checkerSteps(runId: Int64?) -> [String] {
        let run = runId.flatMap { try? runtime.database.run(id: $0) }
        return run.map { PlanModels.checkerSteps(in: runtime.database.pipeline(for: $0)) } ?? []
    }

    func taskChat(of agent: Agent) -> Chat? {
        let taskId = agent.taskId ?? agent.runId.flatMap { try? runtime.database.run(id: $0) }?.taskId
        return taskId.flatMap { try? runtime.database.task(id: $0) }
    }

    func validateModels(_ plan: Plan, chat: Chat, agent: Agent, checkerSteps steps: [String]) throws {
        let problems = PlanModels.problems(in: plan, provider: PlanModels.provider(of: chat, fallback: agent.model), checkerSteps: steps)
        guard problems.isEmpty else {
            throw HandoffError.notAllowed((problems + ["Fix the plan and call `\(HandoffTool.submitPlan.qualifiedName)` again."]).joined(separator: "\n"))
        }
    }

    func crewModel(_ model: String?, for agent: Agent) throws -> String? {
        guard agent.kind == .pilot, let chat = taskChat(of: agent), chat.kind == .task else { return model }
        let provider = PlanModels.provider(of: chat, fallback: agent.model)
        guard let model else { return ModelCatalog.midModel(for: provider) }
        guard ModelCatalog.crewModels(for: provider).contains(model) else {
            throw HandoffError.notAllowed("“\(model)” isn’t a crew model for this task. Use \(ModelCatalog.crewModelList(for: provider)) (this task runs on \(provider.title)). \(PlanModels.rule)")
        }
        return model
    }

    func projectAndConfig(for agent: Agent) throws -> (Project, ProjectConfig) {
        guard let project = try runtime.database.project(id: agent.projectId) else { throw HandoffError.notAllowed("The project is gone.") }
        return (project, ProjectConfigLoader.load(repository: project.filesRoot))
    }

    func requireGit(for project: Project) throws -> GitClient {
        guard !project.isRemote, let git = gitProvider() else { throw RunDriverError.notReady("git isn’t available.") }
        return git
    }

    func requireGit(forRun run: Run) throws -> GitClient {
        guard let project = try runtime.database.project(id: run.projectId) else { throw RunDriverError.notReady("The project is gone.") }
        return try requireGit(for: project)
    }

    func requireRunID(_ run: Run) throws -> Int64 {
        guard let id = run.id else { throw RunDriverError.notReady("The run hasn’t been saved.") }
        return id
    }

    func builderBranches(runId: Int64, projectId: Int64) throws -> [String] {
        try runtime.runSessions(runId: runId, projectId: projectId)
            .filter { !$0.agent.readOnly && $0.agent.planTaskId != nil || (!$0.agent.readOnly && $0.agent.branch != nil) }
            .sorted { $0.id < $1.id }
            .compactMap(\.agent.branch)
            .filter { !$0.hasPrefix("saturn/") }
    }

    func agentName(forBranch branch: String, runId: Int64, projectId: Int64?) -> String? {
        (try? runtime.runSessions(runId: runId, projectId: projectId ?? -1))?.first { $0.agent.branch == branch }?.agent.name
    }

    func baseBranch(runId: Int64, project: Project, git: GitClient) async throws -> String {
        if let base = try runtime.runSessions(runId: runId, projectId: project.id ?? -1).compactMap(\.agent.baseBranch).first {
            return base
        }
        return try await git.baseBranch(of: project.url) ?? "main"
    }

    enum IntegrationResult {
        case ready(URL, String?)
        case conflict(branch: String, files: [String])
    }

    struct BranchConflict: Equatable {
        let branch: String
        let base: String
        let mergedBefore: [String]
        let files: [String]
    }

    func firstConflict(for run: Run, project: Project, git: GitClient) async throws -> BranchConflict? {
        let runId = try requireRunID(run)
        let branches = try builderBranches(runId: runId, projectId: run.projectId)
        guard branches.count > 1 else { return nil }
        let base = try await baseBranch(runId: runId, project: project, git: git)
        var tree = try await git.run(["rev-parse", "\(base)^{tree}"], in: project.url).trimmingCharacters(in: .whitespacesAndNewlines)
        var mergedBefore: [String] = []
        var head = base
        for branch in branches {
            let result = try await git.execute(["merge-tree", "--write-tree", "--name-only", "--no-messages", head, branch], in: project.url)
            let lines = result.standardOutput.split(separator: "\n").map(String.init)
            if result.exitCode == 1 {
                return BranchConflict(branch: branch, base: base, mergedBefore: mergedBefore, files: Array(lines.dropFirst()))
            }
            guard result.succeeded, let newTree = lines.first else { return nil }
            tree = newTree
            let identity = ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]
            head = try await git.run(identity + ["commit-tree", tree, "-p", head, "-p", branch, "-m", "Saturn trial merge"], in: project.url)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            mergedBefore.append(branch)
        }
        return nil
    }

    func stageConflict(_ conflict: BranchConflict, in worktree: URL, git: GitClient) async throws -> String {
        let identity = ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]
        let status = try await git.run(["status", "--porcelain", "--untracked-files=no"], in: worktree)
        if !status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try await git.run(identity + ["commit", "-am", "Work in progress before merging the other branches"], in: worktree)
        }
        var conflicted: [String] = []
        let merged = [conflict.base] + conflict.mergedBefore
        for branch in merged {
            let result = try await git.execute(identity + ["merge", "--no-ff", "--no-edit", branch], in: worktree)
            if !result.succeeded {
                conflicted = (try? await git.run(["diff", "--name-only", "--diff-filter=U"], in: worktree))?
                    .split(separator: "\n").map(String.init) ?? conflict.files
                break
            }
        }
        let files = conflicted.isEmpty ? conflict.files : conflicted
        return """
            # Resolve a merge conflict
            Your branch conflicts with `\(conflict.base)` or with work the other builders already finished. Saturn merged \(merged.map { "`\($0)`" }.joined(separator: ", ")) into your worktree\(conflicted.isEmpty ? "" : ", and git stopped with conflicts in \(files.joined(separator: ", "))").

            \(conflicted.isEmpty ? "The merge went through, but check that both changes still work together." : "Open each file, keep both sides' changes so all functions and tests remain, and remove every conflict marker (<<<<<<<, =======, >>>>>>>) with the Edit tool.") Run the tests, then `git add` the files and `git commit --no-edit`. Finally call `\(HandoffTool.submitResult.qualifiedName)` describing the resolution, and end your turn. \(Self.stopBackgroundTasksGuide)
            """
    }

    func prepareIntegrationWorktree(for run: Run, project: Project, git: GitClient, purpose: String) async throws -> IntegrationResult {
        let runId = try requireRunID(run)
        let manager = WorktreeManager(project: project, git: git)
        let agent = "\(purpose)-run-\(runId)"
        let path = try manager.path(forAgent: agent)
        let isLocal = git.sshClient == nil
        if isLocal {
            await runtime.stopHolders(ofWorktree: path, timeout: Self.holderStopTimeout)
        }
        let stopHolders: @Sendable () async -> Void = { [runtime] in
            guard isLocal else { return }
            await runtime.stopHolders(ofWorktree: path, timeout: Self.holderStopTimeout)
        }
        let branches = try builderBranches(runId: runId, projectId: run.projectId)
        let base = try await baseBranch(runId: runId, project: project, git: git)
        let specBranch = try await ensureSpecBranch(for: run, project: project, git: git)
        let titleSlug = Slug.make(run.title.split(whereSeparator: \.isWhitespace).prefix(5).joined(separator: " "))
        let worktree = try await recreatingWorktree {
            if let stale = try await manager.list().first(where: { $0.agent == Slug.make(agent) }) {
                await willRemoveWorktree(stale.path)
                try await manager.forceRemove(stale, deleteBranch: true, stopHolders: stopHolders)
            }
            return try await manager.create(agent: agent, slug: titleSlug.isEmpty ? "combined" : titleSlug, from: specBranch ?? base, replacingStale: true)
        }
        let identity = ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]
        for branch in branches {
            do {
                try await git.run(identity + ["merge", "--no-ff", "--no-edit", "-m", "Merge \(branch)", branch], in: worktree.path)
            } catch {
                let conflicted = (try? await git.run(["diff", "--name-only", "--diff-filter=U"], in: worktree.path))?
                    .split(separator: "\n").map(String.init) ?? []
                await logged("git merge --abort") { try await git.run(["merge", "--abort"], in: worktree.path) }
                return .conflict(branch: branch, files: conflicted)
            }
        }
        if purpose == "qa" {
            try await runtime.prepareIntegrationWorktree(at: worktree.path, name: agent, projectId: run.projectId)
        }
        return .ready(worktree.path, worktree.branch)
    }

    static let holderStopTimeout: Duration = .seconds(5)

    private func recreatingWorktree(_ body: () async throws -> Worktree) async throws -> Worktree {
        do {
            return try await body()
        } catch let error as RunDriverError {
            throw error
        } catch {
            throw RunDriverError.worktreeFailed(error.localizedDescription)
        }
    }

    func mergeIntoBase(_ branch: String, base: String, project: Project, git: GitClient) async throws {
        try await Self.requireSafeMerge(into: base, project: project, git: git)
        try await git.run(["merge", "--no-ff", "--no-edit", branch], in: project.url)
    }

    nonisolated static func requireSafeMerge(into base: String, project: Project, git: GitClient) async throws {
        let current = try await git.currentBranch(in: project.url)
        guard current == base else {
            throw RunDriverError.unsafeMerge("\(project.name) has \(current ?? "a detached HEAD") checked out, not \(base). Check out \(base) and retry.")
        }
        let status = try await git.run(["status", "--porcelain", "--untracked-files=no"], in: project.url)
        guard status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RunDriverError.unsafeMerge("\(project.name) has uncommitted changes on \(base). Commit or stash them and retry.")
        }
    }

    public func mergeDelivery(_ run: Run, method: MergeMethod) async throws -> String {
        try await mergeDelivery(run, method: method, afterRejectedPush: false)
    }

    private func mergeDelivery(_ run: Run, method: MergeMethod, afterRejectedPush: Bool) async throws -> String {
        let git = try requireGit(forRun: run)
        guard let project = try runtime.database.project(id: run.projectId) else { throw RunDriverError.notReady("The project is gone.") }
        guard let branch = run.deliveryBranch, let base = run.baseBranch else {
            throw RunDriverError.notReady("This run has no delivery branch to merge.")
        }
        try await Self.requireSafeMerge(into: base, project: project, git: git)
        let repository = project.url
        let original = try await git.run(["rev-parse", "HEAD"], in: repository).trimmed
        try await git.run(["fetch", "origin"], in: repository)
        if try await git.hasCommit("refs/remotes/origin/\(base)", in: repository) {
            try await git.run(["merge", "--ff-only", "origin/\(base)"], in: repository)
        }
        let localBranch = try await git.hasCommit("refs/heads/\(branch)", in: repository)
        let ref = localBranch ? branch : "origin/\(branch)"
        let remoteBranch = try await git.hasCommit("refs/remotes/origin/\(branch)", in: repository)
        guard localBranch || remoteBranch else {
            try await restore(repository, to: original, git: git)
            throw RunDriverError.notReady("\(branch) no longer exists locally or on origin.")
        }
        let identity = try await commitIdentity(in: repository, git: git)

        do {
            switch method {
            case .mergeCommit:
                try await mergeOrAbort(identity + ["merge", "--no-ff", "--no-edit", ref], branch: branch, in: repository, git: git)
            case .squash:
                try await mergeOrAbort(["merge", "--squash", ref], branch: branch, in: repository, git: git)
                try await git.run(identity + ["commit", "-m", run.title.isEmpty ? "Merge \(branch)" : run.title], in: repository)
            case .rebase:
                let rebased = try await rebase(ref, onto: base, branch: branch, run: run, repository: repository, identity: identity, git: git)
                try await git.run(["merge", "--ff-only", rebased], in: repository)
            }
        } catch {
            await logged("restoring the repository") { try await restore(repository, to: original, git: git) }
            throw error
        }

        if let baseSync = mergeQueue?.baseSync {
            switch await baseSync.push(base: base, project: project, git: git) {
            case .skipped:
                break
            case .pushed(let sha):
                baseSync.advanced(project: project, base: base, sha: sha)
            case .rejected where !afterRejectedPush:
                try await restore(repository, to: original, git: git)
                return try await mergeDelivery(run, method: method, afterRejectedPush: true)
            case .rejected(let reason), .failed(let reason):
                baseSync.note(MergeQueue.pushFailedNote(base: base, title: run.title.isEmpty ? branch : run.title, reason: reason), project: project)
            }
        }
        try await deleteBranch(branch, local: localBranch, in: repository, git: git)
        return "Merged \(branch) into \(base)."
    }

    public func pushBase(_ run: Run) async throws -> String {
        let git = try requireGit(forRun: run)
        guard let project = try runtime.database.project(id: run.projectId) else { throw RunDriverError.notReady("The project is gone.") }
        guard project.kind != .eval else { throw RunDriverError.notReady("Eval projects never push.") }
        guard let base = run.baseBranch else { throw RunDriverError.notReady("This run has no base branch to push.") }
        let remote = try await git.execute(["remote", "get-url", "origin"], in: project.url)
        guard remote.succeeded else { throw RunDriverError.noRemote("\(project.name) has no origin remote to push \(base) to.") }
        try await git.run(["push", "origin", base], in: project.url)
        let commit = try await git.run(["rev-parse", "--short", base], in: project.url).trimmed
        return "Pushed \(base) to origin · \(commit)"
    }

    func commitIdentity(in repository: URL, git: GitClient) async throws -> [String] {
        let name = try await git.execute(["config", "user.name"], in: repository)
        let email = try await git.execute(["config", "user.email"], in: repository)
        if name.succeeded, email.succeeded, !name.standardOutput.trimmed.isEmpty, !email.standardOutput.trimmed.isEmpty {
            return []
        }
        return ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]
    }

    func mergeOrAbort(_ arguments: [String], branch: String, in repository: URL, git: GitClient) async throws {
        let result = try await git.execute(arguments, in: repository)
        guard !result.succeeded else { return }
        let conflicted = (try? await git.run(["diff", "--name-only", "--diff-filter=U"], in: repository))?
            .split(separator: "\n").map(String.init) ?? []
        await logged("git merge --abort") { try await git.run(["merge", "--abort"], in: repository) }
        if conflicted.isEmpty {
            throw RunDriverError.unsafeMerge("Merging \(branch) failed: \(result.standardError.trimmed).")
        }
        throw RunDriverError.mergeConflict(branch: branch, files: conflicted)
    }

    func rebase(_ ref: String, onto base: String, branch: String, run: Run, repository: URL, identity: [String], git: GitClient) async throws -> String {
        let manager = WorktreeManager(repository: repository, git: git)
        let path = try manager.path(forAgent: "rebase-run-\(try requireRunID(run))")
        if (try? await git.fileSystem.fileExists(path)) == true {
            await logged("removing a worktree") { try await git.run(["worktree", "remove", "--force", path.path], in: repository) }
        }
        try await manager.ensureExcluded()
        try await git.fileSystem.createDirectory(manager.crewDirectory)
        try await git.run(["worktree", "add", "--detach", path.path, ref], in: repository)
        let result = try? await git.execute(identity + ["rebase", base], in: path)
        var head: String?
        var conflicted: [String] = []
        if result?.succeeded == true {
            head = try? await git.run(["rev-parse", "HEAD"], in: path).trimmed
        } else {
            conflicted = (try? await git.run(["diff", "--name-only", "--diff-filter=U"], in: path))?
                .split(separator: "\n").map(String.init) ?? []
            await logged("git rebase --abort") { try await git.run(["rebase", "--abort"], in: path) }
        }
        await logged("removing a worktree") { try await git.run(["worktree", "remove", "--force", path.path], in: repository) }
        if let head { return head }
        if !conflicted.isEmpty { throw RunDriverError.mergeConflict(branch: branch, files: conflicted) }
        throw RunDriverError.unsafeMerge("Rebasing \(branch) onto \(base) failed: \(result?.standardError.trimmed ?? "git didn’t run").")
    }

    func restore(_ repository: URL, to commit: String, git: GitClient) async throws {
        await logged("git merge --abort") { try await git.run(["merge", "--abort"], in: repository) }
        try await git.run(["reset", "--merge", commit], in: repository)
    }

    func deleteBranch(_ branch: String, local: Bool, in repository: URL, git: GitClient) async throws {
        if try await git.hasCommit("refs/remotes/origin/\(branch)", in: repository) {
            let result = try await git.execute(["push", "origin", "--delete", branch], in: repository)
            if !result.succeeded {
                await logged("git fetch --prune") { try await git.run(["fetch", "--prune", "origin"], in: repository) }
            }
        }
        guard local else { return }
        let manager = WorktreeManager(repository: repository, git: git)
        for worktree in (try? await manager.list()) ?? [] where worktree.branch == branch {
            await willRemoveWorktree(worktree.path)
            await logged("removing a worktree") { try await manager.remove(worktree, force: true, deleteBranch: false) }
        }
        await logged("deleting a branch") { try await git.run(["branch", "-D", branch], in: repository) }
    }

    func cleanUp(runId: Int64, project: Project, git: GitClient) async {
        guard let sessions = try? runtime.runSessions(runId: runId, projectId: project.id ?? -1) else { return }
        let manager = WorktreeManager(project: project, git: git)
        let worktrees = (try? await manager.list()) ?? []
        for session in sessions {
            session.stop()
            if let path = session.agent.worktreeURL, let worktree = worktrees.first(where: { realPath(of: $0.path) == realPath(of: path) }) {
                await willRemoveWorktree(worktree.path)
                await logged("removing a worktree") { try await manager.remove(worktree, force: true, deleteBranch: session.agent.readOnly) }
            }
        }
        for worktree in worktrees where worktree.agent.hasSuffix("-run-\(runId)") {
            await willRemoveWorktree(worktree.path)
            await logged("removing a worktree") { try await manager.remove(worktree, force: true, deleteBranch: worktree.agent.hasPrefix("qa-")) }
        }
        if let spec = specStore.link(runId: runId) {
            await logged("deleting the spec branch") { try await git.run(["branch", "-D", spec.branch], in: project.url) }
        }
    }
}
