import Foundation
import GRDB

public enum CodeFileStatus: String, Sendable, Hashable {
    case added
    case modified

    public var mark: String {
        switch self {
        case .added: "A"
        case .modified: "M"
        }
    }
}

public struct CodeFileChange: Sendable, Hashable {
    public var status: CodeFileStatus
    public var lines: [ClosedRange<Int>]

    public init(status: CodeFileStatus, lines: [ClosedRange<Int>] = []) {
        self.status = status
        self.lines = lines
    }

    public var addedLineCount: Int {
        lines.reduce(0) { $0 + $1.count }
    }

    public func contains(line: Int) -> Bool {
        lines.contains { $0.contains(line) }
    }
}

public struct CodeSnapshot: Sendable, Hashable {
    public var files: [String]
    public var changes: [String: CodeFileChange]

    public init(files: [String], changes: [String: CodeFileChange]) {
        self.files = files
        self.changes = changes
    }
}

public enum CodeDocument: Sendable, Hashable {
    case text(lines: [String])
    case binary
    case tooLarge(bytes: Int)
    case missing
    case loading
}

public struct CodeSearchHit: Sendable, Hashable {
    public var path: String
    public var line: Int
    public var text: String
    public var matchStart: Int
    public var matchLength: Int
}

public struct CodeWorkspace: Sendable {
    public static let maxDocumentBytes = 2_000_000

    public let root: URL
    public let baseBranch: String?
    let git: GitClient

    public init(root: URL, baseBranch: String?, git: GitClient) {
        self.root = root
        self.baseBranch = baseBranch
        self.git = git
    }

    public func snapshot() async throws -> CodeSnapshot {
        async let trackedTask = lines(of: ["ls-files", "-z"], separator: "\0")
        async let untrackedTask = lines(of: ["ls-files", "--others", "--exclude-standard", "-z"], separator: "\0")
        async let deletedTask = lines(of: ["ls-files", "--deleted", "-z"], separator: "\0")
        async let referenceTask = comparisonReference()

        let tracked = try await trackedTask
        let untracked = try await untrackedTask
        let deleted = Set(try await deletedTask)
        let files = Array(Set(tracked + untracked).subtracting(deleted)).sorted()

        var changes: [String: CodeFileChange] = [:]
        if let reference = try await referenceTask {
            async let statusesTask = lines(of: ["diff", "--no-renames", "--name-status", "-z", reference], separator: "\0")
            async let diffTask = git.run(["diff", "--no-renames", "--no-color", "-U0", reference], in: root)
            let statuses = try await statusesTask
            let diff = try await diffTask
            var index = 0
            while index + 1 < statuses.count {
                let code = statuses[index]
                let path = statuses[index + 1]
                index += 2
                if code.hasPrefix("A") { changes[path] = CodeFileChange(status: .added) }
                if code.hasPrefix("M") { changes[path] = CodeFileChange(status: .modified) }
            }
            for (path, ranges) in Self.addedLines(inUnifiedDiff: diff) where changes[path] != nil {
                changes[path]?.lines = ranges
            }
        }
        for path in untracked {
            guard !git.isRemote, let lineCount = Self.textLineCount(at: root.appending(path: path)) else {
                changes[path] = CodeFileChange(status: .added)
                continue
            }
            changes[path] = CodeFileChange(status: .added, lines: lineCount == 0 ? [] : [1...lineCount])
        }
        return CodeSnapshot(files: files, changes: changes)
    }

    static func textLineCount(at url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int,
              size <= maxDocumentBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        guard !data.prefix(8000).contains(0) else { return nil }
        if data.isEmpty { return 1 }
        var hasNonASCII = false
        var newlines = 0
        data.withUnsafeBytes { raw in
            for byte in raw {
                if byte == 0x0A { newlines += 1 }
                if byte >= 0x80 { hasNonASCII = true }
            }
        }
        if hasNonASCII, String(data: data, encoding: .utf8) == nil { return nil }
        return data.last == 0x0A ? newlines : newlines + 1
    }

    public func document(_ path: String) -> CodeDocument {
        Self.document(at: root.appending(path: path))
    }

    public func loadDocument(_ path: String) async -> CodeDocument {
        guard let client = git.sshClient else { return document(path) }
        let script = #"""
        cd -- "$1" 2>/dev/null || exit 3
        [ -f "./$2" ] || exit 4
        size=$(wc -c < "./$2" | tr -d ' ')
        echo "$size"
        [ "$size" -le "$3" ] && base64 < "./$2"
        exit 0
        """#
        guard let result = try? await client.run(arguments: ["sh", "-c", script, "saturn", root.path, path, String(Self.maxDocumentBytes)]),
              result.succeeded else { return .missing }
        let output = result.standardOutput
        let firstLine = output.prefix { $0 != "\n" }
        guard let size = Int(firstLine.trimmingCharacters(in: .whitespaces)) else { return .missing }
        guard size <= Self.maxDocumentBytes else { return .tooLarge(bytes: size) }
        guard let data = Data(base64Encoded: String(output.dropFirst(firstLine.count)), options: .ignoreUnknownCharacters) else { return .missing }
        return Self.document(from: data)
    }

    public static func document(at url: URL) -> CodeDocument {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int else { return .missing }
        guard size <= maxDocumentBytes else { return .tooLarge(bytes: size) }
        guard let data = try? Data(contentsOf: url) else { return .missing }
        return document(from: data)
    }

    static func document(from data: Data) -> CodeDocument {
        guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) else { return .binary }
        var lines = text.components(separatedBy: "\n")
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        return .text(lines: lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 })
    }

    public func search(_ needle: String, in files: [String], limit: Int = 200) async -> [CodeSearchHit] {
        let query = needle.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty, limit > 0, !query.contains("\n") else { return [] }
        if git.isRemote { return await remoteSearch(query, limit: limit) }
        guard !files.isEmpty else { return [] }
        if query.utf8.allSatisfy({ $0 < 0x80 }),
           FileManager.default.fileExists(atPath: root.appending(path: ".git").path),
           let result = try? await git.execute(["grep", "--untracked", "-z", "-n", "-I", "-i", "-F", "-e", query], in: root) {
            if result.exitCode == 1 { return [] }
            if result.exitCode == 0 {
                return Self.parseGrep(result.standardOutput, query: query, limit: limit, allowedFiles: Set(files))
            }
        }
        let root = root
        return await Task.detached(priority: .userInitiated) {
            var hits: [CodeSearchHit] = []
            for path in files {
                if Task.isCancelled || hits.count >= limit { break }
                guard case .text(let lines) = Self.document(at: root.appending(path: path)) else { continue }
                for (offset, line) in lines.enumerated() where hits.count < limit {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    let lowered = trimmed.lowercased()
                    guard let range = lowered.range(of: query) else { continue }
                    let start = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
                    hits.append(CodeSearchHit(path: path, line: offset + 1, text: trimmed, matchStart: start, matchLength: query.count))
                }
            }
            return hits
        }.value
    }

    func remoteSearch(_ query: String, limit: Int) async -> [CodeSearchHit] {
        guard let result = try? await git.execute(["grep", "--untracked", "-z", "-n", "-I", "-i", "-F", "-e", query], in: root) else { return [] }
        return Self.parseGrep(result.standardOutput, query: query, limit: limit)
    }

    static func parseGrep(_ output: String, query: String, limit: Int, allowedFiles: Set<String>? = nil) -> [CodeSearchHit] {
        var hits: [CodeSearchHit] = []
        for record in output.unicodeScalars.split(separator: "\n") where hits.count < limit {
            let fields = Substring(record).split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let line = Int(fields[1]) else { continue }
            let path = String(fields[0])
            if let allowedFiles, !allowedFiles.contains(path) { continue }
            let rawLine = fields[2].hasSuffix("\r") ? fields[2].dropLast() : fields[2]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let lowered = trimmed.lowercased()
            guard let range = lowered.range(of: query) else { continue }
            let start = lowered.distance(from: lowered.startIndex, to: range.lowerBound)
            hits.append(CodeSearchHit(path: path, line: line, text: trimmed, matchStart: start, matchLength: query.count))
        }
        return hits
    }

    func comparisonReference() async throws -> String? {
        guard let baseBranch, !baseBranch.isEmpty else {
            return (try? await git.run(["rev-parse", "--verify", "HEAD"], in: root)) == nil ? nil : "HEAD"
        }
        let output = try? await git.run(["merge-base", baseBranch, "HEAD"], in: root)
        let base = output?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return base.isEmpty ? "HEAD" : base
    }

    private func lines(of arguments: [String], separator: Character) async throws -> [String] {
        try await git.run(arguments, in: root).split(separator: separator).map(String.init)
    }

    static func addedLines(inUnifiedDiff diff: String) -> [String: [ClosedRange<Int>]] {
        var result: [String: [ClosedRange<Int>]] = [:]
        var current: String?
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+++ ") {
                let target = line.dropFirst(4)
                current = target == "/dev/null" ? nil : String(target.hasPrefix("b/") ? target.dropFirst(2) : target)
            } else if line.hasPrefix("@@"), let current,
                      let match = line.firstMatch(of: /^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/),
                      let start = Int(match.1) {
                let count = match.2.flatMap { Int($0) } ?? 1
                if count > 0 { result[current, default: []].append(start...(start + count - 1)) }
            }
        }
        return result
    }
}

extension AppDatabase {
    public func pins(agentId: Int64) throws -> [Pin] {
        try writer.read { db in
            try Pin.filter(Column("agentId") == agentId).filter(Column("byUser") == false).order(Column("file"), Column("startLine")).fetchAll(db)
        }
    }
}

public struct CodeTreeRow: Sendable, Hashable, Identifiable {
    public let path: String
    public let name: String
    public let depth: Int
    public let isDirectory: Bool

    public init(path: String, name: String, depth: Int, isDirectory: Bool) {
        self.path = path
        self.name = name
        self.depth = depth
        self.isDirectory = isDirectory
    }

    public var id: String { (isDirectory ? "d:" : "f:") + path }
}

public struct CodeTree: Sendable {
    private final class Node: @unchecked Sendable {
        let path: String
        var directories: [String: Node] = [:]
        var files: [String] = []

        init(path: String) {
            self.path = path
        }
    }

    private let root: Node

    public init(files: [String]) {
        let root = Node(path: "")
        for path in files {
            var node = root
            let parts = path.split(separator: "/").map(String.init)
            for part in parts.dropLast() {
                let childPath = node.path.isEmpty ? part : node.path + "/" + part
                if let child = node.directories[part] {
                    node = child
                } else {
                    let child = Node(path: childPath)
                    node.directories[part] = child
                    node = child
                }
            }
            if let name = parts.last { node.files.append(name) }
        }
        self.root = root
    }

    public func rows(expanded: Set<String>) -> [CodeTreeRow] {
        var rows: [CodeTreeRow] = []
        func walk(_ node: Node, depth: Int) {
            for name in node.directories.keys.sorted(by: Self.order) {
                guard let child = node.directories[name] else { continue }
                rows.append(CodeTreeRow(path: child.path, name: name, depth: depth, isDirectory: true))
                if expanded.contains(child.path) { walk(child, depth: depth + 1) }
            }
            for name in node.files.sorted(by: Self.order) {
                rows.append(CodeTreeRow(path: node.path.isEmpty ? name : node.path + "/" + name, name: name, depth: depth, isDirectory: false))
            }
        }
        walk(root, depth: 0)
        return rows
    }

    private static func order(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
