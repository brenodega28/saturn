import Foundation
import Yams

public enum LegacyAgentNames {
    public static func files(in repository: URL) -> [String] {
        edits(in: repository).map(\.path)
    }

    static func files(preferencesText: String?, permissionsText: String?, docsText: String?) -> [String] {
        let folder = ProjectConfig.directoryName
        var found: [String] = []
        if let preferencesText, preferencesText.contains("lead"), preferences(preferencesText) != preferencesText {
            found.append("\(folder)/\(ProjectPreferences.fileName)")
        }
        if let permissionsText, permissionsText.contains("lead"), permissions(permissionsText) != permissionsText {
            found.append("\(folder)/\(PermissionsConfig.fileName)")
        }
        if let docsText, docsText.contains("lead"), docReaders(docsText) != docsText {
            found.append("\(folder)/docs.yaml")
        }
        return found
    }

    @discardableResult
    public static func rewrite(in repository: URL) throws -> [String] {
        let edits = edits(in: repository)
        for edit in edits {
            try edit.text.write(to: repository.appending(path: edit.path), atomically: true, encoding: .utf8)
        }
        if !edits.isEmpty { ProjectConfigLoader.invalidateCache(for: repository) }
        return edits.map(\.path)
    }

    struct Edit {
        let path: String
        let text: String
    }

    static func edits(in repository: URL) -> [Edit] {
        let folder = ProjectConfig.directoryName
        var edits: [Edit] = []
        edits += rewritten("\(folder)/\(ProjectPreferences.fileName)", in: repository, by: preferences)
        edits += rewritten("\(folder)/\(PermissionsConfig.fileName)", in: repository, by: permissions)
        edits += rewritten("\(folder)/docs.yaml", in: repository, by: docReaders)
        return edits
    }

    static func preferences(_ text: String) -> String {
        var lines: [String] = []
        var section: String?
        var seen: Set<String> = []
        for line in text.components(separatedBy: "\n") {
            if let key = topLevelKey(line) {
                section = key
                seen = []
            }
            guard ["role_models", "role_permission_modes"].contains(section ?? ""), let entry = mapEntry(line) else {
                lines.append(line)
                continue
            }
            let kinds = AgentKind.legacyAliases[entry.key].map(tiers(replacing:)) ?? []
            if kinds.isEmpty {
                seen.insert(entry.key)
                lines.append(line)
                continue
            }
            for kind in kinds where !seen.contains(kind.rawValue) && !sectionHasKey(kind.rawValue, after: line, in: text) {
                seen.insert(kind.rawValue)
                lines.append("\(entry.indent)\(kind.rawValue):\(entry.rest)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func permissions(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let ids = Set(lines.compactMap(profileID))
        var output: [String] = []
        var index = 0
        while index < lines.count {
            guard let indent = itemIndent(lines[index]) else {
                output.append(lines[index])
                index += 1
                continue
            }
            var end = index + 1
            while end < lines.count, !isItemEnd(lines[end], indent: indent) { end += 1 }
            let item = Array(lines[index..<end])
            let id = item.lazy.compactMap(profileID).first
            if let id, let kind = AgentKind.legacyAliases[id] {
                for tier in tiers(replacing: kind) where !ids.contains(tier.rawValue) {
                    output += item.map { renamed($0, id: id, to: tier) }
                }
            } else {
                output += item
            }
            index = end
        }
        return output.joined(separator: "\n")
    }

    static func tiers(replacing kind: AgentKind) -> [AgentKind] {
        kind == .general ? [.general] : [.commander, .pilot]
    }

    private static func topLevelKey(_ line: String) -> String? {
        line.firstMatch(of: /^([A-Za-z_][\w-]*)\s*:/).map { String($0.output.1) }
    }

    private static func mapEntry(_ line: String) -> (indent: String, key: String, rest: String)? {
        line.firstMatch(of: /^(\s+)["']?([\w-]+)["']?\s*:(.*)$/).map { (String($0.output.1), String($0.output.2), String($0.output.3)) }
    }

    private static func sectionHasKey(_ key: String, after line: String, in text: String) -> Bool {
        guard let start = text.range(of: line) else { return false }
        for next in text[start.upperBound...].components(separatedBy: "\n").dropFirst() {
            if topLevelKey(next) != nil { break }
            if mapEntry(next)?.key == key { return true }
        }
        return false
    }

    private static func profileID(_ line: String) -> String? {
        line.firstMatch(of: /^\s*(?:-\s+)?id:\s*["']?([\w-]+)["']?\s*$/).map { String($0.output.1) }
    }

    private static func itemIndent(_ line: String) -> Int? {
        line.firstMatch(of: /^(\s*)-\s/).map { $0.output.1.count }
    }

    private static func isItemEnd(_ line: String, indent: Int) -> Bool {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        let leading = line.prefix { $0 == " " }.count
        return leading < indent || (leading == indent && line.dropFirst(leading).hasPrefix("-")) || (leading == indent && indent == 0 && !line.hasPrefix("-"))
    }

    private static func renamed(_ line: String, id: String, to kind: AgentKind) -> String {
        if profileID(line) == id {
            return line.replacing(/id:\s*["']?[\w-]+["']?/) { _ in "id: \(kind.rawValue)" }
        }
        return line.replacing(/^(\s*(?:-\s+)?name:\s*)["']?(?:Global )?Lead["']?\s*$/) { "\($0.output.1)\(kind.name)" }
    }

    static func docReaders(_ text: String) -> String {
        text.replacing(/(?m)^(\s*readers:\s*)["']?leads?["']?\s*$/) { "\($0.output.1)commanders" }
    }

    private static func rewritten(_ path: String, in repository: URL, by transform: (String) -> String) -> [Edit] {
        guard let text = try? String(contentsOf: repository.appending(path: path), encoding: .utf8),
              text.contains("lead") else { return [] }
        let updated = transform(text)
        return updated == text ? [] : [Edit(path: path, text: updated)]
    }

    private static func yamlFiles(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { ["yaml", "yml"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
    }
}
