import Foundation

public enum WriteGuard: Sendable, Hashable {
    case allFiles
    case sourceFiles(repo: String)
    case worktree

    public static func `for`(_ kind: AgentKind?, readOnly: Bool, repository: String?) -> WriteGuard {
        guard readOnly, kind?.editsInPlace != true else { return .worktree }
        guard kind?.ownsChat == true, let repository else { return .allFiles }
        return .sourceFiles(repo: repository)
    }

    public var guardsSourceOnly: Bool {
        if case .sourceFiles = self { true } else { false }
    }
}

struct GitRunner: Sendable {
    var run: @Sendable (_ arguments: [String], _ input: String, _ directory: String) -> String?

    static let live = GitRunner { arguments, input, directory in
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["git", "-C", directory] + arguments
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard [0, 1].contains(process.terminationStatus) else { return nil }
        return String(decoding: output, as: UTF8.self)
    }

    func ignored(_ paths: [String], in repo: String) -> Set<String> {
        let input = paths.map { $0 + "\0" }.joined()
        guard let output = run(["check-ignore", "-z", "--stdin"], input, repo) else { return [] }
        return Set(output.split(separator: "\0").map(String.init))
    }
}

enum WriteCheck {
    case allFiles
    case sourceFiles(SourceTargets)
    case worktree

    var guardsFiles: Bool {
        if case .worktree = self { false } else { true }
    }

    var repo: String? {
        if case .sourceFiles(let targets) = self { targets.repo } else { nil }
    }
}

final class SourceTargets {
    let repo: String
    private let realRepo: String
    private(set) var asked: Set<String> = []
    var ignored: Set<String>?

    init(repo: String) {
        self.repo = TempPaths.standardized(repo)
        self.realRepo = realPath(of: URL(filePath: repo))
    }

    func allowsWrites(to paths: [String], directories: Bool = false, context: ShellContext) -> Bool {
        guard !context.receivesArguments, !paths.isEmpty else { return false }
        return paths.map { allowsWrite(to: $0, directory: directories || $0.hasSuffix("/"), context: context) }.allSatisfy(\.self)
    }

    func allowsWrite(to path: String, directory: Bool = false, context: ShellContext) -> Bool {
        if context.isTemp(path) { return true }
        guard let absolute = context.absolutePath(path) else { return false }
        let resolved = Self.resolvingLinks(absolute)
        let candidates = [relative(absolute), resolved.flatMap(relative)]
        let nested = [absolute, resolved].contains { $0.map(insideNestedCheckout) ?? true }
        return candidates.map { isIgnored($0, directory: directory) }.allSatisfy(\.self) && !nested
    }

    func shellDirectory(_ cwd: String?) -> String? {
        guard let cwd, cwd.hasPrefix("/") else { return nil }
        let path = TempPaths.standardized(cwd)
        return relative(path) != nil || Self.resolvingLinks(path).flatMap(relative) != nil ? path : nil
    }

    private func insideNestedCheckout(_ absolute: String) -> Bool {
        guard let relative = relative(absolute), !relative.isEmpty else { return false }
        var parts = relative.split(separator: "/")
        let base = String(absolute.dropLast(relative.count + 1))
        while !parts.isEmpty {
            let directory = base + "/" + parts.joined(separator: "/")
            if (try? FileManager.default.attributesOfItem(atPath: directory + "/.git")) != nil { return true }
            parts.removeLast()
        }
        return false
    }

    private func isIgnored(_ relative: String?, directory: Bool) -> Bool {
        guard let relative, !relative.isEmpty, !relative.split(separator: "/").contains(".git") else { return false }
        let key = directory ? relative + "/" : relative
        guard let ignored else {
            asked.insert(key)
            return false
        }
        return ignored.contains(key)
    }

    private func relative(_ absolute: String) -> String? {
        let path = TempPaths.withoutPrivate(absolute)
        for root in [repo, realRepo].map(TempPaths.withoutPrivate) {
            if path == root { return "" }
            if path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        }
        return nil
    }

    static func resolvingLinks(_ path: String) -> String? {
        var existing = path
        var rest: [String] = []
        while existing != "/", (try? FileManager.default.attributesOfItem(atPath: existing)) == nil {
            rest.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        guard let resolved = realpath(existing, nil) else { return nil }
        defer { free(resolved) }
        let base = String(cString: resolved)
        return rest.isEmpty ? base : (base == "/" ? "" : base) + "/" + rest.joined(separator: "/")
    }
}
