import Foundation

public struct GateFindingFile: Sendable, Hashable, Codable {
    public var path: String
    public var note: String?

    public init(path: String, note: String? = nil) {
        self.path = path
        self.note = note
    }
}

public struct GateFinding: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case size
        case secret
        case dependency
        case duplication
        case complexity
        case evidence
        case criteria
    }

    public enum Severity: String, Sendable, Hashable, Codable {
        case blocking
        case warning
    }

    public var kind: Kind
    public var severity: Severity
    public var title: String
    public var detail: String
    public var file: String?
    public var line: Int?
    public var agentName: String?
    public var value: Int?
    public var limit: Int?
    public var files: [GateFindingFile]?

    public init(
        kind: Kind, severity: Severity, title: String, detail: String, file: String? = nil, line: Int? = nil, agentName: String? = nil,
        value: Int? = nil, limit: Int? = nil, files: [GateFindingFile]? = nil
    ) {
        self.value = value
        self.limit = limit
        self.files = files
        self.kind = kind
        self.severity = severity
        self.title = title
        self.detail = detail
        self.file = file
        self.line = line
        self.agentName = agentName
    }

    public var id: String { [kind.rawValue, agentName ?? "", file ?? "", line.map(String.init) ?? "", title].joined(separator: "|") }

    public var issue: ReviewIssue {
        ReviewIssue(description: "\(title). \(detail)", file: file, agent: agentName)
    }
}

extension GateFinding {
    var plainPhrase: String {
        let place = file.map { URL(fileURLWithPath: $0).lastPathComponent }
        switch kind {
        case .size:
            let owner = agentName.map { "\($0)’s change" } ?? "the change"
            guard let value, let limit else { return "\(owner) is big" }
            return "\(owner) is big (\(value) lines, limit \(limit))"
        case .complexity:
            return "\(place ?? "some code") got a lot of new branching"
        case .duplication:
            return place.map { "some code in \($0) is repeated" } ?? "some code is repeated"
        case .dependency:
            return "a new dependency was added"
        case .secret:
            return "what looks like a secret or key was committed" + (place.map { " in \($0)" } ?? "")
        case .evidence:
            return "screenshots or test evidence are missing"
        case .criteria:
            return "some acceptance criteria aren’t met"
        }
    }
}

public struct GateReport: Sendable, Hashable, Codable {
    public var findings: [GateFinding]
    public var criteria: [CriterionResult]

    public init(findings: [GateFinding] = [], criteria: [CriterionResult] = []) {
        self.findings = findings
        self.criteria = criteria
    }

    enum CodingKeys: String, CodingKey {
        case findings, criteria
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.findings = try container.decodeIfPresent([GateFinding].self, forKey: .findings) ?? []
        self.criteria = (try? container.decodeIfPresent([CriterionResult].self, forKey: .criteria)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(findings, forKey: .findings)
        if !criteria.isEmpty { try container.encode(criteria, forKey: .criteria) }
    }

    public static func undecided(_ findings: [GateFinding], after outputs: [PreviousOutput], stepId: String) -> [GateFinding] {
        let decided = Set(outputs.filter { $0.stepId != stepId }.flatMap { $0.output.gates?.findings ?? [] }.map(\.id))
        return findings.filter { $0.kind == .criteria || !decided.contains($0.id) }
    }

    public var blocking: [GateFinding] { findings.filter { $0.severity == .blocking } }
    public var warnings: [GateFinding] { findings.filter { $0.severity == .warning } }
    public var passed: Bool { blocking.isEmpty }

    public var summary: String {
        if findings.isEmpty { return "All gates passed." }
        var parts: [String] = []
        if !blocking.isEmpty { parts.append("\(blocking.count) need\(blocking.count == 1 ? "s" : "") your decision") }
        if !warnings.isEmpty { parts.append("\(warnings.count) warning\(warnings.count == 1 ? "" : "s")") }
        return "Gates: " + parts.joined(separator: ", ") + "."
    }

    public var details: String {
        findings.map { finding in
            let place = [finding.agentName, finding.file.map { file in finding.line.map { "\(file):\($0)" } ?? file }].compactMap(\.self).joined(separator: " · ")
            return "• \(finding.severity == .blocking ? "Decide" : "Warning"): \(finding.title)\(place.isEmpty ? "" : " (\(place))")\n  \(finding.detail)"
        }.joined(separator: "\n")
    }

    public var plainSummary: String {
        guard !findings.isEmpty else { return "All gates passed." }
        let risky: Set<GateFinding.Kind> = [.secret, .criteria]
        let leading = blocking.isEmpty ? warnings : findings.filter { $0.severity == .blocking || risky.contains($0.kind) }
        return Self.sentence(Self.joined(leading.map(\.plainPhrase))) + " " + Self.advice(for: leading)
    }

    private static func advice(for leading: [GateFinding]) -> String {
        let kinds = Set(leading.map(\.kind))
        if !kinds.isDisjoint(with: [.secret, .criteria]) {
            return "Check this before continuing: send it back to fix it unless you’re sure it’s safe."
        }
        if kinds.isSubset(of: [.size, .complexity, .duplication]) {
            let subject = ["It isn’t a bug", "Neither is a bug"][min(leading.count, 2) - 1]
            let counted = leading.count > 2 ? "None of these is a bug" : subject
            return "\(counted): continue if the work belongs together, or send it back to split it up."
        }
        if kinds.isSubset(of: [.dependency, .evidence]) {
            return "Not a bug, but confirm it’s expected: continue if it is, or send it back to \(kinds.contains(.evidence) ? "add what’s missing" : "drop it")."
        }
        return "Check it before continuing: continue if it’s fine, or send it back to fix it."
    }

    private static func sentence(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    private static func joined(_ phrases: [String]) -> String {
        guard phrases.count > 1 else { return phrases.first ?? "" }
        return phrases.dropLast().joined(separator: ", ") + " and " + phrases[phrases.count - 1]
    }
}
