import Foundation
import GRDB

public protocol ScoredFix: Sendable, Hashable, Codable, Identifiable where ID == String {
    var category: String { get }
    var points: Int { get }
}

public struct RepoRatingFix: ScoredFix {
    public var id: String
    public var title: String
    public var detail: String
    public var category: String
    public var points: Int
    public var effort: String
    public var `where`: String
    public var prompt: String

    public init(id: String, title: String, detail: String = "", category: String, points: Int, effort: String = "", where: String = "", prompt: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.category = category
        self.points = points
        self.effort = effort
        self.where = `where`
        self.prompt = prompt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String {
            (try container.decodeIfPresent(String.self, forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        id = try text(.id)
        title = try text(.title)
        detail = try text(.detail)
        category = try text(.category)
        points = try container.decode(Int.self, forKey: .points)
        effort = try text(.effort)
        self.where = try text(.where)
        prompt = try text(.prompt)
    }

    public var summary: Summary {
        Summary(id: id, title: title, detail: detail, category: category, points: points, effort: effort, where: `where`)
    }

    public struct Summary: ScoredFix {
        public var id: String
        public var title: String
        public var detail: String
        public var category: String
        public var points: Int
        public var effort: String
        public var `where`: String
    }
}

public struct RepoRatingDraft: Sendable, Hashable, Codable {
    public struct CategoryPoints: Sendable, Hashable, Codable {
        public var id: String
        public var points: Int

        public init(id: String, points: Int) {
            self.id = id
            self.points = points
        }
    }

    public var categories: [CategoryPoints]
    public var fixes: [RepoRatingFix]
    public var report: String
    public var summary: String

    public init(categories: [CategoryPoints], fixes: [RepoRatingFix], report: String, summary: String) {
        self.categories = categories
        self.fixes = fixes
        self.report = report
        self.summary = summary
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = try container.decode([CategoryPoints].self, forKey: .categories)
        fixes = try container.decodeIfPresent([RepoRatingFix].self, forKey: .fixes) ?? []
        report = (try container.decodeIfPresent(String.self, forKey: .report) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        summary = (try container.decodeIfPresent(String.self, forKey: .summary) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var ratedCategories: [RatedCategory] {
        RepoRubric.categories.map { category in
            RatedCategory(id: category.id, name: category.name, points: categories.first { $0.id == category.id }?.points ?? 0, max: category.max)
        }
    }

    public var orderedFixes: [RepoRatingFix] { RepoScore.ordered(fixes, points: \.points) }

    public func validate() -> [String] {
        var errors: [String] = []
        let known = RepoRubric.ids.joined(separator: ", ")
        var seen = Set<String>()
        for entry in categories {
            guard let category = RepoRubric.category(entry.id) else {
                errors.append("category “\(entry.id)” isn’t one of \(known)")
                continue
            }
            if !seen.insert(entry.id).inserted { errors.append("category “\(entry.id)” is listed more than once") }
            if !(0...category.max).contains(entry.points) {
                errors.append("category “\(entry.id)”: \(entry.points) points is outside 0…\(category.max)")
            }
        }
        let missing = RepoRubric.ids.filter { !seen.contains($0) }
        if !missing.isEmpty { errors.append("categories must list all six; missing \(missing.joined(separator: ", "))") }
        if report.isEmpty { errors.append("report can’t be empty") }
        if summary.isEmpty { errors.append("summary can’t be empty") }
        var fixIDs = Set<String>()
        for (index, fix) in fixes.enumerated() {
            let label = fix.id.isEmpty ? "fixes[\(index)]" : "fix “\(fix.id)”"
            if fix.id.isEmpty { errors.append("\(label): needs an id") }
            if !fix.id.isEmpty, !fixIDs.insert(fix.id).inserted { errors.append("fix id “\(fix.id)” is used more than once") }
            if fix.title.isEmpty { errors.append("\(label): needs a title") }
            if fix.prompt.isEmpty { errors.append("\(label): needs a prompt a fresh Commander chat can act on alone") }
            guard let category = RepoRubric.category(fix.category) else {
                errors.append("\(label): category “\(fix.category)” isn’t one of \(known)")
                continue
            }
            if fix.points < 1 { errors.append("\(label): points must be at least 1") }
            let points = categories.first { $0.id == category.id }?.points ?? 0
            let room = max(0, category.max - points)
            if fix.points > room {
                errors.append("\(label): \(fix.points) points is more than the \(room) that “\(category.id)” is missing (\(points)/\(category.max))")
            }
        }
        return errors
    }
}

public struct RepoRating: Sendable, Hashable, Codable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "repoRating"

    public var id: Int64?
    public var projectId: Int64
    public var taskId: Int64
    public var branch: String
    public var commit: String
    public var score: Int
    public var categories: [RatedCategory]
    public var fixes: [RepoRatingFix]
    public var report: String
    public var summary: String
    public var durationSeconds: Int
    public var createdAt: Date
    public var startedChats: [String: Int64]

    public init(
        id: Int64? = nil, projectId: Int64, taskId: Int64, branch: String, commit: String, draft: RepoRatingDraft,
        durationSeconds: Int, createdAt: Date, startedChats: [String: Int64] = [:]
    ) {
        self.id = id
        self.projectId = projectId
        self.taskId = taskId
        self.branch = branch
        self.commit = commit
        self.categories = draft.ratedCategories
        self.score = RepoScore.score(categories)
        self.fixes = draft.orderedFixes
        self.report = draft.report
        self.summary = draft.summary
        self.durationSeconds = durationSeconds
        self.createdAt = createdAt
        self.startedChats = startedChats
    }

    public var band: RatingBand { RatingBand(score: score) }

    public func fix(_ id: String) -> RepoRatingFix? { fixes.first { $0.id == id } }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    public enum Columns {
        public static let projectId = Column(CodingKeys.projectId)
        public static let createdAt = Column(CodingKeys.createdAt)
    }

    public func card(previous: RepoRating?) -> RepoRatingPayload {
        RepoRatingPayload(self, previous: previous, fixes: fixes.map(\.summary), report: nil)
    }

    public func detail(previous: RepoRating?) -> RepoRatingDetail {
        RepoRatingDetail(self, previous: previous, fixes: fixes, report: report)
    }
}

public struct PreviousRating: Sendable, Hashable, Codable {
    public var score: Int
    public var createdAt: Date

    public init(score: Int, createdAt: Date) {
        self.score = score
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey { case score, createdAt }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        score = try container.decode(Int.self, forKey: .score)
        createdAt = try ISODate.decode(container, .createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(score, forKey: .score)
        try container.encode(ISODate.string(createdAt), forKey: .createdAt)
    }
}

enum ISODate {
    static func string(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: false))
    }

    static func decode<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) throws -> Date {
        if let text = try? container.decode(String.self, forKey: key) {
            if let date = try? Date(text, strategy: .iso8601) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "“\(text)” isn’t an ISO 8601 date")
        }
        return try container.decode(Date.self, forKey: key)
    }
}

public struct RatingPayload<Fix: ScoredFix>: Sendable, Hashable, Codable {
    public var ratingId: Int64
    public var score: Int
    public var band: String
    public var previous: PreviousRating?
    public var branch: String
    public var commit: String
    public var createdAt: Date
    public var durationSeconds: Int
    public var summary: String
    public var categories: [RatedCategory]
    public var fixes: [Fix]
    public var started: [String: Int64]
    public var report: String?

    init(_ rating: RepoRating, previous: RepoRating?, fixes: [Fix], report: String?) {
        ratingId = rating.id ?? 0
        score = rating.score
        band = rating.band.title
        self.previous = previous.map { PreviousRating(score: $0.score, createdAt: $0.createdAt) }
        branch = rating.branch
        commit = rating.commit
        createdAt = rating.createdAt
        durationSeconds = rating.durationSeconds
        summary = rating.summary
        categories = rating.categories
        self.fixes = fixes
        started = rating.startedChats
        self.report = report
    }

    enum CodingKeys: String, CodingKey {
        case ratingId, score, band, previous, branch, commit, createdAt, durationSeconds, summary, categories, fixes, started, report
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ratingId = try container.decode(Int64.self, forKey: .ratingId)
        score = try container.decode(Int.self, forKey: .score)
        band = try container.decode(String.self, forKey: .band)
        previous = try container.decodeIfPresent(PreviousRating.self, forKey: .previous)
        branch = try container.decodeIfPresent(String.self, forKey: .branch) ?? ""
        commit = try container.decodeIfPresent(String.self, forKey: .commit) ?? ""
        createdAt = try ISODate.decode(container, .createdAt)
        durationSeconds = try container.decodeIfPresent(Int.self, forKey: .durationSeconds) ?? 0
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        categories = try container.decode([RatedCategory].self, forKey: .categories)
        fixes = try container.decode([Fix].self, forKey: .fixes)
        started = try container.decodeIfPresent([String: Int64].self, forKey: .started) ?? [:]
        report = try container.decodeIfPresent(String.self, forKey: .report)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ratingId, forKey: .ratingId)
        try container.encode(score, forKey: .score)
        try container.encode(band, forKey: .band)
        if let previous { try container.encode(previous, forKey: .previous) } else { try container.encodeNil(forKey: .previous) }
        try container.encode(branch, forKey: .branch)
        try container.encode(commit, forKey: .commit)
        try container.encode(ISODate.string(createdAt), forKey: .createdAt)
        try container.encode(durationSeconds, forKey: .durationSeconds)
        try container.encode(summary, forKey: .summary)
        try container.encode(categories, forKey: .categories)
        try container.encode(fixes, forKey: .fixes)
        try container.encode(started, forKey: .started)
        try container.encodeIfPresent(report, forKey: .report)
    }

    public var delta: Int? { RepoScore.delta(score: score, previous: previous?.score) }

    public var shortCommit: String { String(commit.prefix(7)) }

    public func projection(picked: Set<String>) -> RatingProjection {
        RepoScore.project(
            categories: categories,
            fixes: fixes.map { (category: $0.category, points: $0.points) },
            picked: fixes.map { picked.contains($0.id) }
        )
    }

    public func categoryName(_ id: String) -> String {
        categories.first { $0.id == id }?.name ?? RepoRubric.category(id)?.name ?? id
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public static func decode(json: String) -> Self? {
        try? JSONDecoder().decode(Self.self, from: Data(json.utf8))
    }
}

public typealias RepoRatingPayload = RatingPayload<RepoRatingFix.Summary>
public typealias RepoRatingDetail = RatingPayload<RepoRatingFix>

extension AppDatabase {
    @discardableResult
    public func insertRepoRating(_ rating: RepoRating) throws -> (rating: RepoRating, message: ChatMessage) {
        try writer.write { db in
            var rating = rating
            try rating.insert(db)
            let previous = try Self.previousRating(before: rating, db)
            var message = ChatMessage(
                projectId: rating.projectId, taskId: rating.taskId, kind: .repoRating, text: rating.card(previous: previous).json,
                title: "Repo rating", createdAt: rating.createdAt
            )
            try message.insert(db)
            try db.execute(sql: "UPDATE task SET updatedAt = ? WHERE id = ?", arguments: [rating.createdAt, rating.taskId])
            return (rating, message)
        }
    }

    public func repoRating(id: Int64) throws -> RepoRating? {
        try writer.read { db in try RepoRating.fetchOne(db, key: id) }
    }

    public func previousRating(before rating: RepoRating) throws -> RepoRating? {
        try writer.read { db in try Self.previousRating(before: rating, db) }
    }

    public func repoRatings(projectId: Int64) throws -> [RepoRating] {
        try writer.read { db in
            try RepoRating.filter(RepoRating.Columns.projectId == projectId).order(RepoRating.Columns.createdAt, Column("id")).fetchAll(db)
        }
    }

    public func repoRatingMessage(ratingId: Int64) throws -> ChatMessage? {
        try writer.read { db in
            try ChatMessage
                .filter(Column("kind") == ChatMessageKind.repoRating.rawValue)
                .filter(sql: "json_extract(text, '$.ratingId') = ?", arguments: [ratingId])
                .fetchOne(db)
        }
    }

    @discardableResult
    public func recordStartedChats(_ started: [String: Int64], ratingId: Int64) throws -> RepoRating? {
        try writer.write { db in
            guard var rating = try RepoRating.fetchOne(db, key: ratingId) else { return nil }
            rating.startedChats.merge(started) { _, new in new }
            try rating.update(db)
            let previous = try Self.previousRating(before: rating, db)
            if var message = try ChatMessage
                .filter(Column("kind") == ChatMessageKind.repoRating.rawValue)
                .filter(sql: "json_extract(text, '$.ratingId') = ?", arguments: [ratingId])
                .fetchOne(db) {
                message.text = rating.card(previous: previous).json
                try message.update(db)
            }
            return rating
        }
    }

    static func previousRating(before rating: RepoRating, _ db: Database) throws -> RepoRating? {
        guard let id = rating.id else { return nil }
        return try RepoRating
            .filter(RepoRating.Columns.projectId == rating.projectId && Column("id") < id)
            .order(Column("id").desc)
            .fetchOne(db)
    }
}
