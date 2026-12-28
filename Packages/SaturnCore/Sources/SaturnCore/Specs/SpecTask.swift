import Foundation

public struct SpecTask: Sendable, Hashable, Codable {
    public var key: String
    public var title: String
    public var brief: String
    public var summary: String
    public var interfaces: [String]
    public var outOfScope: [String]
    public var acceptanceCriteria: [String]
    public var verification: String
    public var workers: [SpecWorker]
    public var dependsOn: [String]

    public init(
        key: String, title: String, brief: String = "", summary: String = "", interfaces: [String] = [], outOfScope: [String] = [],
        acceptanceCriteria: [String] = [], verification: String = "", workers: [SpecWorker] = [], dependsOn: [String] = []
    ) {
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.brief = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        self.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.interfaces = Self.clean(interfaces)
        self.outOfScope = Self.clean(outOfScope)
        self.acceptanceCriteria = Self.clean(acceptanceCriteria)
        self.verification = verification.trimmingCharacters(in: .whitespacesAndNewlines)
        self.workers = workers.filter { !$0.name.isEmpty }
        self.dependsOn = Self.clean(dependsOn)
    }

    enum CodingKeys: String, CodingKey {
        case key, title, brief, summary, interfaces, verification, workers
        case outOfScope = "out_of_scope"
        case acceptanceCriteria = "acceptance_criteria"
        case dependsOn = "depends_on"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            key: try container.decode(String.self, forKey: .key),
            title: try container.decode(String.self, forKey: .title),
            brief: try container.decodeIfPresent(String.self, forKey: .brief) ?? "",
            summary: try container.decodeIfPresent(String.self, forKey: .summary) ?? "",
            interfaces: try container.decodeIfPresent([String].self, forKey: .interfaces) ?? [],
            outOfScope: try container.decodeIfPresent([String].self, forKey: .outOfScope) ?? [],
            acceptanceCriteria: try container.decodeIfPresent([String].self, forKey: .acceptanceCriteria) ?? [],
            verification: try container.decodeIfPresent(String.self, forKey: .verification) ?? "",
            workers: try container.decodeIfPresent([SpecWorker].self, forKey: .workers) ?? [],
            dependsOn: try container.decodeIfPresent([String].self, forKey: .dependsOn) ?? []
        )
    }

    public static func validate(_ tasks: [SpecTask]) throws {
        if let untitled = tasks.first(where: { $0.title.isEmpty }) {
            throw HandoffError.notAllowed("Every task needs a title; “\(untitled.key)” has none.")
        }
        let badKeys = tasks.map(\.key).filter { !isKebabCase($0) }
        if !badKeys.isEmpty {
            throw HandoffError.notAllowed("Task keys must be kebab-case (like “add-login”): \(list(badKeys)).")
        }
        let duplicates = Dictionary(grouping: tasks.map(\.key), by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        if !duplicates.isEmpty {
            throw HandoffError.notAllowed("Task keys must be unique; these repeat: \(list(duplicates)).")
        }
        let withoutWorkers = tasks.filter(\.workers.isEmpty).map(\.key)
        if !withoutWorkers.isEmpty {
            throw HandoffError.notAllowed("Every task needs its own workers; these have none: \(list(withoutWorkers)).")
        }
        let keys = Set(tasks.map(\.key))
        let unknown = tasks.flatMap { task in task.dependsOn.filter { !keys.contains($0) }.map { "\($0) (in \(task.key))" } }
        if !unknown.isEmpty {
            throw HandoffError.notAllowed("depends_on names tasks that aren’t in this roadmap: \(list(unknown)).")
        }
        let selfDependent = tasks.filter { $0.dependsOn.contains($0.key) }.map(\.key)
        if !selfDependent.isEmpty {
            throw HandoffError.notAllowed("A task can’t depend on itself: \(list(selfDependent)).")
        }
        if let cycle = cycle(in: tasks) {
            throw HandoffError.notAllowed("These tasks depend on each other in a cycle: \(cycle.joined(separator: " → ")).")
        }
    }

    public static func isKebabCase(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        return !key.isEmpty && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
        }
    }

    static func cycle(in tasks: [SpecTask]) -> [String]? {
        let edges = Dictionary(tasks.map { ($0.key, $0.dependsOn) }, uniquingKeysWith: { first, _ in first })
        var finished: Set<String> = []
        var path: [String] = []
        func visit(_ key: String) -> [String]? {
            if let start = path.firstIndex(of: key) { return Array(path[start...]) + [key] }
            if finished.contains(key) { return nil }
            path.append(key)
            for next in edges[key] ?? [] {
                if let found = visit(next) { return found }
            }
            path.removeLast()
            finished.insert(key)
            return nil
        }
        for task in tasks {
            if let found = visit(task.key) { return found }
        }
        return nil
    }

    public func document(in roadmap: SpecDocument) -> SpecDocument {
        SpecDocument(
            title: title, status: roadmap.status, workers: workers, owner: roadmap.owner, created: roadmap.created,
            summary: summary, brief: brief, interfaces: interfaces, outOfScope: outOfScope,
            acceptanceCriteria: acceptanceCriteria.map { SpecCriterion(text: $0) }, verification: verification,
            preamble: "Part of the roadmap “\(roadmap.title)”."
        )
    }

    private static func list(_ items: [String]) -> String {
        items.joined(separator: ", ")
    }

    private static func clean(_ items: [String]) -> [String] {
        items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
