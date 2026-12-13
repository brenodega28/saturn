import Foundation

public struct OriginCommit: Codable, Sendable, Hashable {
    public var sha: String
    public var subject: String
    public var date: Date

    public init(sha: String, subject: String, date: Date) {
        self.sha = sha
        self.subject = subject
        self.date = date
    }
}

public struct OriginStatus: Codable, Sendable, Hashable {
    public var branch: String
    public var upstream: String?
    public var ahead: Int
    public var behind: Int
    public var recent: [OriginCommit]
    public var checkedAt: Date
    public var error: String?

    public init(
        branch: String, upstream: String? = nil, ahead: Int = 0, behind: Int = 0,
        recent: [OriginCommit] = [], checkedAt: Date, error: String? = nil
    ) {
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.recent = recent
        self.checkedAt = checkedAt
        self.error = error
    }
}

public struct PushResult: Codable, Sendable, Hashable {
    public var ok: Bool
    public var output: String

    public init(ok: Bool, output: String) {
        self.ok = ok
        self.output = output
    }
}

public struct Upstream: Sendable, Hashable {
    public var remote: String
    public var mergeRef: String
    public var name: String
}

extension GitClient {
    static let nonInteractive = ["-c", "credential.interactive=never"]

    public func upstream(of branch: String, in repository: URL) async throws -> Upstream? {
        let remote = try await execute(["config", "--get", "branch.\(branch).remote"], in: repository).standardOutput.trimmed
        let merge = try await execute(["config", "--get", "branch.\(branch).merge"], in: repository).standardOutput.trimmed
        guard !remote.isEmpty, !merge.isEmpty else { return nil }
        let name = try await execute(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "\(branch)@{upstream}"], in: repository)
        let shortMerge = merge.hasPrefix("refs/heads/") ? String(merge.dropFirst("refs/heads/".count)) : merge
        return Upstream(remote: remote, mergeRef: merge, name: name.succeeded ? name.standardOutput.trimmed : "\(remote)/\(shortMerge)")
    }

    public func fetch(_ remote: String, in repository: URL) async -> String? {
        do {
            let result = try await execute(Self.nonInteractive + ["fetch", "--quiet", remote], in: repository)
            guard !result.succeeded else { return nil }
            return "Couldn’t fetch \(remote): \(result.standardError.trimmed.nilIfBlank ?? "git fetch failed.")"
        } catch {
            return "Couldn’t fetch \(remote): \(error.localizedDescription)"
        }
    }

    public func aheadBehind(_ branch: String, upstream: String, in repository: URL) async throws -> (ahead: Int, behind: Int)? {
        let result = try await execute(["rev-list", "--left-right", "--count", "\(branch)...\(upstream)"], in: repository)
        guard result.succeeded else { return nil }
        let counts = result.standardOutput.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.count == 2 else { return nil }
        return (counts[0], counts[1])
    }

    public func recentCommits(on branch: String, count: Int = 5, in repository: URL) async throws -> [OriginCommit] {
        let result = try await execute(["log", "-\(count)", "--format=%H%x1f%s%x1f%ct", branch, "--"], in: repository)
        guard result.succeeded else { return [] }
        return result.standardOutput.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3, let seconds = TimeInterval(fields[2]) else { return nil }
            return OriginCommit(sha: fields[0], subject: fields[1], date: Date(timeIntervalSince1970: seconds))
        }
    }

    public func push(_ branch: String, in repository: URL) async throws -> PushResult {
        guard let upstream = try await upstream(of: branch, in: repository) else {
            return PushResult(ok: false, output: Self.noUpstreamMessage(branch))
        }
        let result = try await execute(Self.nonInteractive + ["push", upstream.remote, "refs/heads/\(branch):\(upstream.mergeRef)"], in: repository)
        let output = [result.standardOutput.trimmed, result.standardError.trimmed].filter { !$0.isEmpty }.joined(separator: "\n")
        return PushResult(ok: result.succeeded, output: output)
    }

    static func noUpstreamMessage(_ branch: String) -> String {
        "\(branch) has no upstream branch. Set one with `git push -u origin \(branch)`."
    }
}
