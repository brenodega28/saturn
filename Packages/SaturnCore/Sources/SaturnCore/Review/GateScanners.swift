import Foundation

struct ScannedLine: Sendable, Hashable {
    let file: String
    let line: Int
    let text: String
}

struct ScannedDiff: Sendable {
    var added: [ScannedLine] = []
    var removed: [ScannedLine] = []

    static func parse(_ diff: String) -> ScannedDiff {
        var scanned = ScannedDiff()
        var file: String?
        var oldLine = 0
        var newLine = 0
        for raw in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("+++ ") {
                let path = String(line.dropFirst(4))
                file = path == "/dev/null" ? nil : (path.hasPrefix("b/") ? String(path.dropFirst(2)) : path)
            } else if line.hasPrefix("--- ") {
                continue
            } else if line.hasPrefix("@@") {
                let parts = line.split(separator: " ")
                if parts.count > 2 {
                    oldLine = parts[1].dropFirst().split(separator: ",").first.flatMap { Int($0) } ?? 0
                    newLine = parts[2].dropFirst().split(separator: ",").first.flatMap { Int($0) } ?? 0
                }
            } else if line.hasPrefix("+"), let file {
                scanned.added.append(ScannedLine(file: file, line: newLine, text: String(line.dropFirst())))
                newLine += 1
            } else if line.hasPrefix("-"), let file {
                scanned.removed.append(ScannedLine(file: file, line: oldLine, text: String(line.dropFirst())))
                oldLine += 1
            }
        }
        return scanned
    }
}

enum SecretScanner {
    static let patterns: [(name: String, expression: NSRegularExpression)] = [
        ("an AWS access key", #"\b(AKIA|ASIA)[0-9A-Z]{16}\b"#),
        ("a private key", #"-----BEGIN (RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY"#),
        ("a GitHub token", #"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b|\bgithub_pat_[A-Za-z0-9_]{40,}\b"#),
        ("an Anthropic API key", #"\bsk-ant-[A-Za-z0-9_\-]{20,}"#),
        ("an OpenAI API key", #"\bsk-(proj-)?[A-Za-z0-9]{32,}\b"#),
        ("a Stripe live key", #"\b(sk|rk)_live_[A-Za-z0-9]{20,}\b"#),
        ("a Slack token", #"\bxox[abprs]-[A-Za-z0-9-]{10,}"#),
        ("a Google API key", #"\bAIza[0-9A-Za-z\-_]{35}\b"#),
        ("a hard-coded secret", #"(?i)\b(api[_-]?key|secret|password|passwd|access[_-]?token|auth[_-]?token)\b["']?\s*[:=]\s*["'][^"'\s$<{]{12,}["']"#),
    ].compactMap { name, pattern in (try? NSRegularExpression(pattern: pattern)).map { (name, $0) } }

    static func scan(_ lines: [ScannedLine], agentName: String?) -> [GateFinding] {
        lines.compactMap { line in
            guard !GeneratedFiles.isGenerated(line.file), line.text.count < 2000 else { return nil }
            let range = NSRange(line.text.startIndex..., in: line.text)
            guard let match = patterns.first(where: { $0.expression.firstMatch(in: line.text, range: range) != nil }) else { return nil }
            return GateFinding(
                kind: .secret, severity: .blocking, title: "Possible secret: \(match.name)",
                detail: "An added line looks like it contains \(match.name). Move it to an environment variable or secret store, and rotate it if it’s real.",
                file: line.file, line: line.line, agentName: agentName
            )
        }
    }
}

struct SizedChange: Sendable, Hashable {
    let path: String
    let lines: Int
}

enum SizeScanner {
    static let listedFiles = 2

    static func scan(_ changes: [SizedChange], maxLines: Int, maxFiles: Int, agentName: String?) -> GateFinding? {
        let lines = changes.reduce(0) { $0 + $1.lines }
        guard lines > maxLines || changes.count > maxFiles else { return nil }
        return GateFinding(
            kind: .size, severity: .blocking, title: "Large change: \(lines) lines in \(changes.count) files",
            detail: "That’s more than the \(maxLines)-line, \(maxFiles)-file limit for one reviewable unit. Send it back to be split into smaller tasks, or continue if it has to land together.",
            agentName: agentName, value: lines, limit: maxLines, files: largestFiles(changes)
        )
    }

    static func largestFiles(_ changes: [SizedChange]) -> [GateFindingFile] {
        let largest = changes.sorted { ($0.lines, $1.path) > ($1.lines, $0.path) }.prefix(listedFiles)
        let listed = largest.map { GateFindingFile(path: $0.path, note: "+\($0.lines)") }
        let rest = changes.count - listed.count
        return rest > 0 ? listed + [GateFindingFile(path: "+\(rest) more file\(rest == 1 ? "" : "s")")] : listed
    }
}

enum ComplexityScanner {
    static let branch = try? NSRegularExpression(pattern: #"\b(if|elif|else if|for|foreach|while|case|catch|except|guard|switch|when)\b|&&|\|\||\?\?|\s\?\s"#)

    static func count(_ text: String) -> Int {
        guard let branch else { return 0 }
        return branch.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    static func scan(_ diff: ScannedDiff, limit: Int, agentName: String?) -> [GateFinding] {
        var growth: [String: Int] = [:]
        var firstBranch: [String: Int] = [:]
        for line in diff.added where !GeneratedFiles.isGenerated(line.file) {
            let branches = count(line.text)
            growth[line.file, default: 0] += branches
            if branches > 0 { firstBranch[line.file] = min(firstBranch[line.file] ?? line.line, line.line) }
        }
        for line in diff.removed where !GeneratedFiles.isGenerated(line.file) { growth[line.file, default: 0] -= count(line.text) }
        return growth.filter { $0.value > limit }.sorted { $0.key < $1.key }.map { file, added in
            GateFinding(
                kind: .complexity, severity: .warning, title: "Complexity grew by \(added) branches",
                detail: "This change adds \(added) decision points to \(file), more than the limit of \(limit). Consider splitting the logic into smaller functions.",
                file: file, agentName: agentName, value: added, limit: limit, files: [located(file, line: firstBranch[file])]
            )
        }
    }
}

enum DuplicationScanner {
    static let window = 6

    static func normalize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 4, !["//", "#", "/*", "*", "--"].contains(where: trimmed.hasPrefix) else { return nil }
        return trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func windows(_ lines: [(number: Int, text: String)]) -> [(key: String, numbers: [Int])] {
        let meaningful = lines.compactMap { line in normalize(line.text).map { (line.number, $0) } }
        guard meaningful.count >= window else { return [] }
        return (0...(meaningful.count - window)).map { start in
            let slice = meaningful[start..<(start + window)]
            return (slice.map(\.1).joined(separator: "\n"), slice.map(\.0))
        }
    }

    static let maximumFileBytes = 300_000

    static func candidates(_ diff: ScannedDiff, trackedFiles: [String]) -> [String] {
        let extensions = Set(diff.added.filter { !GeneratedFiles.isGenerated($0.file) }.map { ($0.file as NSString).pathExtension.lowercased() }.filter { !$0.isEmpty })
        return trackedFiles.filter { extensions.contains(($0 as NSString).pathExtension.lowercased()) && !GeneratedFiles.isGenerated($0) }
    }

    static func scan(_ diff: ScannedDiff, worktree: URL, trackedFiles: [String], limit: Int, agentName: String?, contents: [String: String]? = nil) -> [GateFinding] {
        let addedByFile = Dictionary(grouping: diff.added.filter { !GeneratedFiles.isGenerated($0.file) }, by: \.file)
        guard !addedByFile.isEmpty else { return [] }

        var addedCounts: [String: Int] = [:]
        var addedWindows: [(file: String, key: String, numbers: [Int])] = []
        var maxPossibleByFile: [String: Set<Int>] = [:]
        for (file, lines) in addedByFile {
            for block in contiguousBlocks(lines) {
                for entry in windows(block.map { (number: $0.line, text: $0.text) }) {
                    addedWindows.append((file, entry.key, entry.numbers))
                    addedCounts[entry.key, default: 0] += 1
                    maxPossibleByFile[file, default: []].formUnion(entry.numbers)
                }
            }
        }
        guard !addedWindows.isEmpty else { return [] }
        let maxPossibleTotal = maxPossibleByFile.values.reduce(0) { $0 + $1.count }
        guard maxPossibleTotal > limit else { return [] }

        var remainingTargets: Set<String> = []
        for (key, count) in addedCounts where count <= 1 {
            remainingTargets.insert(key)
        }

        var matchedExisting: Set<String> = []
        if !remainingTargets.isEmpty {
            var neededLines: Set<String> = []
            for key in remainingTargets {
                for line in key.split(separator: "\n", omittingEmptySubsequences: false) {
                    neededLines.insert(String(line))
                }
            }

            let extensions = Set(addedByFile.keys.map { ($0 as NSString).pathExtension.lowercased() }.filter { !$0.isEmpty })
            let filesToScan: [String]
            if contents == nil, trackedFiles.count > 16, !extensions.isEmpty,
               let prefiltered = prefilterCandidatesWithGitGrep(
                remainingTargets: remainingTargets, extensions: extensions, trackedFiles: trackedFiles, worktree: worktree
               ) {
                filesToScan = prefiltered
            } else {
                filesToScan = candidates(diff, trackedFiles: trackedFiles)
            }

            for path in filesToScan {
                if matchedExisting.count == remainingTargets.count { break }
                let text: String
                if let contents {
                    guard let fetched = contents[path] else { continue }
                    text = fetched
                } else {
                    let url = worktree.appending(path: path)
                    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                          (attributes[.size] as? Int ?? 0) < maximumFileBytes,
                          let local = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    text = local
                }
                let addedNumbers = Set(addedByFile[path]?.map(\.line) ?? [])
                matchWindows(
                    in: text,
                    addedNumbers: addedNumbers,
                    neededLines: neededLines,
                    targets: remainingTargets,
                    matched: &matchedExisting
                )
            }
        }

        var duplicated: [String: Set<Int>] = [:]
        for entry in addedWindows where matchedExisting.contains(entry.key) || (addedCounts[entry.key] ?? 0) > 1 {
            duplicated[entry.file, default: []].formUnion(entry.numbers)
        }
        let total = duplicated.values.reduce(0) { $0 + $1.count }
        guard total > limit else { return [] }
        return duplicated.sorted { $0.key < $1.key }.map { file, numbers in
            GateFinding(
                kind: .duplication, severity: .warning, title: "\(numbers.count) duplicated lines",
                detail: "Added code in \(file) repeats code that already exists (\(total) duplicated lines in this change, limit \(limit)). Reuse or extract the shared logic instead of copying it.",
                file: file, line: numbers.min(), agentName: agentName, value: total, limit: limit, files: [located(file, line: numbers.min())]
            )
        }
    }

    private static func matchWindows(
        in text: String,
        addedNumbers: Set<Int>,
        neededLines: Set<String>,
        targets: Set<String>,
        matched: inout Set<String>
    ) {
        var run: [(number: Int, text: String)] = []
        run.reserveCapacity(window * 2)
        var lineNumber = 0
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNumber += 1
            guard let norm = normalize(String(raw)) else { continue }
            guard neededLines.contains(norm) else {
                if !run.isEmpty { run.removeAll(keepingCapacity: true) }
                continue
            }
            run.append((lineNumber, norm))
            if run.count >= window {
                let start = run.count - window
                let slice = run[start..<run.count]
                if addedNumbers.isEmpty || slice.allSatisfy({ !addedNumbers.contains($0.number) }) {
                    let key = slice.map(\.text).joined(separator: "\n")
                    if targets.contains(key) {
                        matched.insert(key)
                        if matched.count == targets.count { return }
                    }
                }
            }
        }
    }

    private static func prefilterCandidatesWithGitGrep(
        remainingTargets: Set<String>, extensions: Set<String>, trackedFiles: [String], worktree: URL
    ) -> [String]? {
        guard FileManager.default.fileExists(atPath: worktree.appending(path: ".git").path) else {
            return nil
        }
        // Compute a compact hitting set of tokens: greedily cover remainingTargets by picking
        // the longest token that appears in the most uncovered windows.
        var windowTokens: [(key: String, tokens: [String])] = []
        windowTokens.reserveCapacity(remainingTargets.count)
        for key in remainingTargets {
            var unique: Set<String> = []
            for line in key.split(separator: "\n") {
                var bestInLine: Substring = ""
                for part in line.split(whereSeparator: \.isWhitespace) where part.count > bestInLine.count {
                    bestInLine = part
                }
                if !bestInLine.isEmpty { unique.insert(String(bestInLine)) }
            }
            let list = Array(unique)
            guard !list.isEmpty else { return nil }
            windowTokens.append((key, list))
        }

        var uncovered = remainingTargets
        var selectedTokens: [String] = []
        while !uncovered.isEmpty {
            var bestTok: String?
            var bestScore = (count: 0, length: 0)
            var counts: [String: Int] = [:]
            for entry in windowTokens where uncovered.contains(entry.key) {
                for tok in entry.tokens { counts[tok, default: 0] += 1 }
            }
            for (tok, count) in counts {
                if tok.count >= 6 {
                    let score = (count, tok.count)
                    if score > bestScore { bestScore = score; bestTok = tok }
                } else if bestTok == nil || (bestScore.length < 6 && (count, tok.count) > bestScore) {
                    bestScore = (count, tok.count)
                    bestTok = tok
                }
            }
            guard let chosen = bestTok else { return nil }
            selectedTokens.append(chosen)
            if selectedTokens.count > 32 { return nil }
            for entry in windowTokens where uncovered.contains(entry.key) && entry.tokens.contains(chosen) {
                uncovered.remove(entry.key)
            }
        }
        guard !selectedTokens.isEmpty, selectedTokens.allSatisfy({ $0.utf8.allSatisfy { $0 < 0x80 } }) else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        var args = ["-C", worktree.path, "grep", "-F", "-l", "-z", "--text", "--no-color"]
        for token in selectedTokens {
            args.append("-e")
            args.append(token)
        }
        let sortedExtensions = extensions.sorted()
        let canUsePathspecs = sortedExtensions.count <= 16 && sortedExtensions.allSatisfy { ext in
            !ext.isEmpty && ext.utf8.allSatisfy { b in
                (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x2D
            }
        }
        if canUsePathspecs {
            args.append("--")
            for ext in sortedExtensions {
                args.append(":(icase)*.\(ext)")
            }
        }
        process.arguments = args
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 1 { return [] }
        guard process.terminationStatus == 0 else { return nil }
        guard let output = String(data: outData, encoding: .utf8) else { return nil }
        let trackedSet = Set(trackedFiles)
        return output.split(separator: "\0").map(String.init).filter { path in
            trackedSet.contains(path)
                && extensions.contains((path as NSString).pathExtension.lowercased())
                && !GeneratedFiles.isGenerated(path)
        }
    }

    static func contiguousBlocks(_ lines: [ScannedLine]) -> [[ScannedLine]] {
        var blocks: [[ScannedLine]] = []
        for line in lines.sorted(by: { $0.line < $1.line }) {
            if let last = blocks.last?.last, last.line + 1 == line.line {
                blocks[blocks.count - 1].append(line)
            } else {
                blocks.append([line])
            }
        }
        return blocks
    }
}

func located(_ path: String, line: Int?) -> GateFindingFile {
    GateFindingFile(path: path, note: line.map { ":\($0)" })
}

public enum PackageEcosystem: String, Sendable, Hashable, Codable {
    case npm
    case pypi
    case crates
    case go

    public var registryName: String {
        switch self {
        case .npm: "npm"
        case .pypi: "PyPI"
        case .crates: "crates.io"
        case .go: "the Go module proxy"
        }
    }
}

public struct NewDependency: Sendable, Hashable {
    public let name: String
    public let ecosystem: PackageEcosystem
    public let file: String
}

public protocol PackageRegistry: Sendable {
    func exists(_ name: String, in ecosystem: PackageEcosystem) async -> Bool?
}

public struct PublicPackageRegistry: PackageRegistry {
    public init() {}

    public func exists(_ name: String, in ecosystem: PackageEcosystem) async -> Bool? {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let address = switch ecosystem {
        case .npm: "https://registry.npmjs.org/\(encoded.replacingOccurrences(of: "/", with: "%2F"))"
        case .pypi: "https://pypi.org/pypi/\(encoded)/json"
        case .crates: "https://crates.io/api/v1/crates/\(encoded)"
        case .go: "https://proxy.golang.org/\(encoded.lowercased())/@v/list"
        }
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = ecosystem == .crates ? "GET" : "HEAD"
        request.setValue("Saturn (dependency check)", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 || http.statusCode == 410 { return false }
        return (200..<300).contains(http.statusCode) ? true : nil
    }
}

enum DependencyScanner {
    static let manifests = ["package.json", "requirements.txt", "requirements-dev.txt", "pyproject.toml", "Cargo.toml", "go.mod"]

    static func isManifest(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return manifests.contains(name) || (name.hasPrefix("requirements") && name.hasSuffix(".txt"))
    }

    static func newDependencies(file: String, base: String?, head: String) -> [NewDependency] {
        let name = (file as NSString).lastPathComponent
        let ecosystem: PackageEcosystem
        let names: (String) -> Set<String>
        switch name {
        case "package.json":
            ecosystem = .npm
            names = npmDependencies
        case "Cargo.toml":
            ecosystem = .crates
            names = cargoDependencies
        case "go.mod":
            ecosystem = .go
            names = goDependencies
        case "pyproject.toml":
            ecosystem = .pypi
            names = pyprojectDependencies
        default:
            ecosystem = .pypi
            names = requirementNames
        }
        let added = names(head).subtracting(base.map(names) ?? [])
        return added.sorted().map { NewDependency(name: $0, ecosystem: ecosystem, file: file) }
    }

    static func npmDependencies(_ text: String) -> Set<String> {
        guard let json = JSONValue.parse(text) else { return [] }
        var names: Set<String> = []
        for key in ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"] {
            if case .object(let entries)? = json[key] { names.formUnion(entries.keys) }
        }
        return names
    }

    static func requirementNames(_ text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("-") else { return nil }
            return packageName(trimmed)
        })
    }

    static func pyprojectDependencies(_ text: String) -> Set<String> {
        var names: Set<String> = []
        var inArray = false
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("dependencies") && line.contains("[") { inArray = true }
            if inArray {
                for quoted in line.split(separator: "\"", omittingEmptySubsequences: false).enumerated() where quoted.offset % 2 == 1 {
                    if let name = packageName(String(quoted.element)) { names.insert(name) }
                }
                if line.contains("]") { inArray = false }
            }
        }
        return names
    }

    static func packageName(_ requirement: String) -> String? {
        let name = requirement.prefix { $0.isLetter || $0.isNumber || "-_.".contains($0) }
        return name.isEmpty ? nil : name.lowercased()
    }

    static func cargoDependencies(_ text: String) -> Set<String> {
        var names: Set<String> = []
        var inSection = false
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") {
                inSection = ["[dependencies]", "[dev-dependencies]", "[build-dependencies]"].contains(line)
                continue
            }
            guard inSection, let equals = line.firstIndex(of: "="), !line.hasPrefix("#") else { continue }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { names.insert(name) }
        }
        return names
    }

    static func goDependencies(_ text: String) -> Set<String> {
        var names: Set<String> = []
        var inBlock = false
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("require (") { inBlock = true; continue }
            if inBlock && line == ")" { inBlock = false; continue }
            let entry = inBlock ? line : (line.hasPrefix("require ") ? String(line.dropFirst(8)) : "")
            if let module = entry.split(separator: " ").first, module.contains("."), !entry.contains("// indirect") {
                names.insert(String(module))
            }
        }
        return names
    }
}
