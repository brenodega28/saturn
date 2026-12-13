import Foundation

extension SaturnHost {
    func registerOriginCommands() {
        router.register(ProjectCommands.OriginStatus.self) { [unowned self] command in
            try await originStatus(of: try requireProject(command.projectId))
        }
        router.register(ProjectCommands.Push.self) { [unowned self] command in
            let project = try requireProject(command.projectId)
            let git = try requireGit(for: project)
            guard let branch = try await git.baseBranch(of: project.url) else {
                return PushResult(ok: false, output: "\(project.name) has no checked-out base branch to push.")
            }
            let result = try await git.push(branch, in: project.url)
            if result.ok { originFetches.invalidate(projectId: command.projectId) }
            return result
        }
        router.register(RunCommands.Criteria.self) { [unowned self] command in
            try driver.criteriaProgress(for: try requireRun(command.runId))
        }
    }

    func originStatus(of project: Project) async throws -> OriginStatus {
        guard let projectId = project.id else { throw CommandFailure.notFound("The project") }
        let git = try requireGit(for: project)
        let repository = project.url
        do {
            guard let branch = try await git.baseBranch(of: repository) else {
                return OriginStatus(branch: "HEAD", checkedAt: .now, error: "\(project.name) has no checked-out base branch.")
            }
            let recent = try await git.recentCommits(on: branch, in: repository)
            guard let upstream = try await git.upstream(of: branch, in: repository) else {
                return OriginStatus(branch: branch, recent: recent, checkedAt: .now, error: GitClient.noUpstreamMessage(branch))
            }
            let fetch = await originFetches.fetchIfDue(projectId: projectId) { await git.fetch(upstream.remote, in: repository) }
            guard let counts = try await git.aheadBehind(branch, upstream: upstream.name, in: repository) else {
                let missing = "Saturn couldn’t compare \(branch) with \(upstream.name)."
                return OriginStatus(branch: branch, upstream: upstream.name, recent: recent, checkedAt: fetch.at, error: fetch.error ?? missing)
            }
            return OriginStatus(
                branch: branch, upstream: upstream.name, ahead: counts.ahead, behind: counts.behind,
                recent: recent, checkedAt: fetch.at, error: fetch.error
            )
        } catch {
            return OriginStatus(branch: "", checkedAt: .now, error: error.localizedDescription)
        }
    }
}
