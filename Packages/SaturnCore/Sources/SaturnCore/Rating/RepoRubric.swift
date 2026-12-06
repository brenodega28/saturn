import Foundation

public struct RubricCategory: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let max: Int
}

public enum RepoRubric {
    public static let categories = [
        RubricCategory(id: "instructions", name: "Instructions and docs", max: 20),
        RubricCategory(id: "tests", name: "Tests", max: 20),
        RubricCategory(id: "build", name: "Build and run", max: 15),
        RubricCategory(id: "types", name: "Type safety", max: 15),
        RubricCategory(id: "structure", name: "Code structure", max: 15),
        RubricCategory(id: "tooling", name: "Agent tooling", max: 15),
    ]

    public static let maxScore = 100

    public static func category(_ id: String) -> RubricCategory? {
        categories.first { $0.id == id }
    }

    public static var ids: [String] { categories.map(\.id) }
}

public enum RatingBand: String, Sendable, Hashable, Codable, CaseIterable {
    case excellent
    case good
    case fair
    case hard

    public init(score: Int) {
        switch score {
        case 85...: self = .excellent
        case 70...: self = .good
        case 40...: self = .fair
        default: self = .hard
        }
    }

    public init?(title: String) {
        guard let band = Self.allCases.first(where: { $0.title == title }) else { return nil }
        self = band
    }

    public var title: String {
        switch self {
        case .excellent: "Excellent"
        case .good: "Good"
        case .fair: "Fair"
        case .hard: "Hard for agents"
        }
    }
}

public struct RatedCategory: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var points: Int
    public var max: Int

    public init(id: String, name: String, points: Int, max: Int) {
        self.id = id
        self.name = name
        self.points = points
        self.max = max
    }

    public var missing: Int { Swift.max(0, max - points) }
}

public struct RatingProjection: Sendable, Hashable {
    public var score: Int
    public var gains: [String: Int]
    public var pickedCount: Int

    public var gain: Int { gains.values.reduce(0, +) }
    public var potential: Int { min(RepoRubric.maxScore, score + gain) }

    public func gain(in category: String) -> Int { gains[category] ?? 0 }
}

public enum RepoScore {
    public static func score(_ categories: [RatedCategory]) -> Int {
        categories.reduce(0) { $0 + $1.points }
    }

    public static func delta(score: Int, previous: Int?) -> Int? {
        previous.map { score - $0 }
    }

    public static func project(categories: [RatedCategory], fixes: [(category: String, points: Int)], picked: [Bool]) -> RatingProjection {
        var wanted: [String: Int] = [:]
        for (fix, isPicked) in zip(fixes, picked) where isPicked {
            wanted[fix.category, default: 0] += fix.points
        }
        var gains: [String: Int] = [:]
        for category in categories {
            let gain = min(category.missing, wanted[category.id] ?? 0)
            if gain > 0 { gains[category.id] = gain }
        }
        return RatingProjection(score: score(categories), gains: gains, pickedCount: picked.filter(\.self).count)
    }

    public static func ordered<Fix>(_ fixes: [Fix], points: (Fix) -> Int) -> [Fix] {
        fixes.enumerated()
            .sorted { points($0.element) != points($1.element) ? points($0.element) > points($1.element) : $0.offset < $1.offset }
            .map(\.element)
    }
}
