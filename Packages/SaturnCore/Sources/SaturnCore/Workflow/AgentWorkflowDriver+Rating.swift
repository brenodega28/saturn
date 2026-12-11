import Foundation

extension AgentWorkflowDriver {
    public func ratingStarted(taskId: Int64, at date: Date = .now) {
        ratingStarts[taskId] = date
    }

    func postRepoRating(_ draft: RepoRatingDraft, from agent: Agent, now: Date = .now) async throws -> String {
        guard agent.ownsChat, let taskId = agent.taskId else { throw HandoffError.notAllowed("Only a chat’s Commander or Pilot can post a repo rating.") }
        let errors = draft.validate()
        guard errors.isEmpty else {
            throw HandoffError.notAllowed("The rating has problems, so the user didn’t see it. Fix these and call \(HandoffTool.postRepoRating.rawValue) again:\n" + errors.map { "- \($0)" }.joined(separator: "\n"))
        }
        let (project, _) = try projectAndConfig(for: agent)
        let (branch, commit) = await gitHead(in: agent.worktreeURL ?? project.filesRoot, project: project)
        let started = ratingStart(taskId: taskId)
        let rating = RepoRating(
            projectId: agent.projectId, taskId: taskId, branch: branch, commit: commit, draft: draft,
            durationSeconds: started.map { max(0, Int(now.timeIntervalSince($0).rounded())) } ?? 0, createdAt: now
        )
        let stored = try runtime.database.insertRepoRating(rating).rating
        ratingStarts[taskId] = nil
        return "The user sees your rating as a card: \(stored.score)/100, \(stored.band.title), with \(stored.fixes.count) fix\(stored.fixes.count == 1 ? "" : "es") they can hand to new chats. Reply with one or two lines and end your turn."
    }

    private func ratingStart(taskId: Int64) -> Date? {
        if let start = ratingStarts[taskId] { return start }
        let messages = (try? runtime.database.chatMessages(taskId: taskId)) ?? []
        let lastRating = messages.last { $0.kind == .repoRating }?.createdAt ?? .distantPast
        return messages.last { $0.kind == .user && SaturnSkills.isRateRepo($0.text) && $0.createdAt > lastRating }?.createdAt
    }

    private func gitHead(in directory: URL, project: Project) async -> (branch: String, commit: String) {
        guard let git = try? requireGit(for: project) else { return ("", "") }
        func output(_ arguments: [String]) async -> String {
            ((try? await git.run(arguments, in: directory)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (await output(["rev-parse", "--abbrev-ref", "HEAD"]), await output(["rev-parse", "HEAD"]))
    }
}
