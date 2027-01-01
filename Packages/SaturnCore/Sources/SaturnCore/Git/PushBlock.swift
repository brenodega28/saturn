import Foundation

struct PushBlock {
    static let settings = """
    [url "saturn-never-lets-agents-push://"]
    \tpushInsteadOf = ""
    [hook "saturn-never-lets-agents-push"]
    \tevent = pre-push
    \tcommand = "echo 'Saturn never lets agents push. Commit to your branch; the user merges it after review.' >&2; exit 1"

    """

    let settingsFile: URL

    func environment(blocking repository: URL, in environment: [String: String]) throws -> [String: String] {
        guard let gitDirectory = Self.commonGitDirectory(of: repository) else { return environment }
        try writeSettings()
        var blocked = environment
        var count = environment["GIT_CONFIG_COUNT"].flatMap { Int($0) } ?? 0
        let pattern = Self.escapingWildcards(gitDirectory)
        for scope in [pattern, pattern + "/"] {
            blocked["GIT_CONFIG_KEY_\(count)"] = "includeIf.gitdir:\(scope).path"
            blocked["GIT_CONFIG_VALUE_\(count)"] = settingsFile.path
            count += 1
        }
        blocked["GIT_CONFIG_COUNT"] = String(count)
        return blocked
    }

    private func writeSettings() throws {
        guard (try? String(contentsOf: settingsFile, encoding: .utf8)) != Self.settings else { return }
        try FileManager.default.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.settings.write(to: settingsFile, atomically: true, encoding: .utf8)
    }

    static func commonGitDirectory(of repository: URL) -> String? {
        let dotGit = repository.appending(path: ".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else { return nil }
        guard !isDirectory.boolValue else { return realPath(of: dotGit) }
        guard let pointer = firstLine(of: dotGit), pointer.hasPrefix("gitdir: ") else { return nil }
        let linked = URL(filePath: String(pointer.dropFirst("gitdir: ".count)), relativeTo: repository)
        guard let common = firstLine(of: linked.appending(path: "commondir")) else { return realPath(of: linked) }
        return realPath(of: URL(filePath: common, directoryHint: .isDirectory, relativeTo: URL(filePath: linked.path, directoryHint: .isDirectory)))
    }

    private static func firstLine(of file: URL) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").first.map(String.init)
    }

    private static func escapingWildcards(_ path: String) -> String {
        path.reduce(into: "") { escaped, character in
            if "\\*?[".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
    }
}
