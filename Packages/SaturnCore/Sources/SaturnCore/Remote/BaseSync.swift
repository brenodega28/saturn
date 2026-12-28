import Foundation

public enum BasePush: Equatable, Sendable {
    case skipped
    case pushed(String)
    case rejected(String)
    case failed(String)
}

@MainActor
protocol BaseSyncing: AnyObject {
    func push(base: String, project: Project, git: GitClient) async -> BasePush
    func advanced(project: Project, base: String, sha: String)
    func note(_ text: String, project: Project)
}

@MainActor
final class BaseSync: BaseSyncing {
    private unowned let host: SaturnHost
    private var fanOuts: [Task<Void, Never>] = []

    init(host: SaturnHost) {
        self.host = host
    }

    func isLinked(_ project: Project) -> Bool {
        guard let id = project.id else { return false }
        if (try? host.database.activeHomeLink(projectId: id)) != nil { return true }
        return !((try? host.database.activeMachineLinks(projectId: id)) ?? []).isEmpty
    }

    func push(base: String, project: Project, git: GitClient) async -> BasePush {
        guard isLinked(project) else { return .skipped }
        do {
            guard try await git.execute(["remote", "get-url", "origin"], in: project.url).succeeded else {
                note("\(project.name) has no origin remote, so Saturn didn’t share \(base) with the project’s other machines.", project: project)
                return .skipped
            }
            let result = try await git.execute(["push", "origin", base], in: project.url)
            guard result.succeeded else {
                let message = result.standardError.trimmed
                return Self.isRejection(message) ? .rejected(message) : .failed(message)
            }
            return .pushed(try await git.run(["rev-parse", base], in: project.url).trimmed)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    nonisolated static func isRejection(_ message: String) -> Bool {
        ["[rejected]", "non-fast-forward", "fetch first", "failed to push some refs"].contains { message.contains($0) }
    }

    func advanced(project: Project, base: String, sha: String) {
        guard let id = project.id else { return }
        track(Task { [weak self] in await self?.announce(projectID: id, base: base, sha: sha) })
    }

    func waitForFanOuts() async {
        while !fanOuts.isEmpty {
            let running = fanOuts
            fanOuts = []
            for task in running { await task.value }
        }
    }

    private func track(_ task: Task<Void, Never>) {
        fanOuts.append(task)
    }

    private func announce(projectID: Int64, base: String, sha: String) async {
        if let home = try? host.database.activeHomeLink(projectId: projectID), let daemon = home.homeDaemon, let router = host.fleetServices.router {
            do {
                _ = try await router.send(ProjectMachineCommands.BaseAdvanced(homeProjectID: home.homeProjectId, sha: sha, base: base), to: daemon)
            } catch {
                postLocally("Couldn’t tell the home machine that the base moved to \(sha.prefix(7)): \(error.localizedDescription)", projectId: projectID)
            }
            return
        }
        await fanOut(homeProjectID: projectID, base: base, sha: sha, from: host.identity.id)
    }

    func fanOut(homeProjectID: Int64, base: String?, sha: String, from source: DaemonID) async {
        guard let router = host.fleetServices.router else { return }
        let machines = ((try? host.database.activeMachineLinks(projectId: homeProjectID)) ?? []).filter { $0.daemon != source }
        var targets = machines.compactMap { link in link.daemon.map { (daemon: $0, projectID: link.memberProjectId, name: link.name) } }
        if source != host.identity.id { targets.append((host.identity.id, homeProjectID, host.identity.name)) }
        for target in targets {
            let outcome: PullOutcome
            do {
                if target.daemon == host.identity.id {
                    outcome = try await pull(projectID: target.projectID, base: base, sha: sha)
                } else {
                    outcome = try await router.send(ProjectMachineCommands.PullBase(projectID: target.projectID, sha: sha, base: base), to: target.daemon)
                }
            } catch let failure as CommandFailure {
                outcome = PullOutcome(pulled: false, reason: failure.message)
            } catch {
                outcome = PullOutcome(pulled: false, reason: error.localizedDescription)
            }
            guard !outcome.pulled else { continue }
            postLocally("Couldn’t update \(target.name): \(outcome.reason ?? "it didn’t say why.")", projectId: homeProjectID)
        }
    }

    func pull(projectID: Int64, base preferred: String?, sha: String) async throws -> PullOutcome {
        let project = try host.requireProject(projectID)
        let git = try host.requireGit(for: project)
        let repository = project.url
        guard try await git.execute(["remote", "get-url", "origin"], in: repository).succeeded else {
            return PullOutcome(pulled: false, reason: "\(project.path) has no origin remote.")
        }
        var base = preferred ?? "main"
        if preferred == nil { base = try await git.baseBranch(of: repository) ?? "main" }
        guard let current = try await git.currentBranch(in: repository), current == base else {
            return PullOutcome(pulled: false, reason: "\(project.path) isn’t on \(base).")
        }
        let status = try await git.run(["status", "--porcelain", "--untracked-files=no"], in: repository)
        guard status.trimmed.isEmpty else {
            return PullOutcome(pulled: false, reason: "\(project.path) has uncommitted changes on \(base).")
        }
        let fetch = try await git.execute(["fetch", "origin", base], in: repository)
        guard fetch.succeeded else { return PullOutcome(pulled: false, reason: "git fetch failed: \(fetch.standardError.trimmed)") }
        let merge = try await git.execute(["merge", "--ff-only", "origin/\(base)"], in: repository)
        guard merge.succeeded else {
            return PullOutcome(pulled: false, reason: "\(base) has commits that aren’t on origin, so it can’t fast-forward.")
        }
        return PullOutcome(pulled: true)
    }

    func note(_ text: String, project: Project) {
        guard let id = project.id else { return }
        if let home = try? host.database.activeHomeLink(projectId: id), let daemon = home.homeDaemon, let router = host.fleetServices.router {
            track(Task { [weak self] in
                do {
                    _ = try await router.send(ProjectMachineCommands.SyncNote(homeProjectID: home.homeProjectId, text: text), to: daemon)
                } catch {
                    self?.postLocally(text, projectId: id)
                }
            })
            return
        }
        postLocally(text, projectId: id)
    }

    func postLocally(_ text: String, projectId: Int64) {
        FailureLog.attempt("post a base sync note") {
            guard let chatId = try host.database.ensureMainChat(projectId: projectId).id else { return }
            try host.database.insert(ChatMessage(projectId: projectId, taskId: chatId, kind: .note, text: text, createdAt: .now))
        }
    }
}
