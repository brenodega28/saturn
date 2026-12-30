import SaturnCore
import Foundation

enum ExplorerLevel: String, Codable, Sendable, Hashable {
    case root
    case group
    case item
    case external
}

enum ExplorerTone: String, Codable, Sendable, Hashable {
    case accent
    case build
    case done
    case review
    case need
    case neutral
}

enum ExplorerSectionKind: String, Codable, Sendable, Hashable {
    case table
    case list
    case text
    case code
}

enum ExplorerChange: String, Codable, Sendable, Hashable {
    case new
    case changed
}

enum ExplorerPhase: String, Codable, Sendable, Hashable {
    case mapping
    case writing
    case saving
}

struct ExplorerLink: Codable, Sendable, Hashable {
    var to: String
    var label: String?
}

struct ExplorerStat: Codable, Sendable, Hashable {
    var k: String
    var v: String
}

struct ExplorerSection: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var title: String
    var kind: ExplorerSectionKind
    var columns: [String]?
    var rows: [[String]]?
    var items: [String]?
    var text: String?
}

struct ExplorerUse: Codable, Sendable, Hashable {
    var itemId: String
    var how: String
}

struct ExplorerStorage: Codable, Sendable, Hashable {
    var name: String
    var detail: String
}

struct ExplorerPage: Codable, Sendable, Hashable {
    var about: String
    var stats: [ExplorerStat]
    var sections: [ExplorerSection]
    var usedBy: [ExplorerUse]
    var storedIn: ExplorerStorage?
}

struct ExplorerItemWork: Codable, Sendable, Hashable, Identifiable {
    var taskId: Int64
    var title: String
    var status: ChatStatus
    var stage: String
    var change: ExplorerChange
    var at: Date

    var id: Int64 { taskId }
}

struct ExplorerItemInfo: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var parentId: String?
    var part: String
    var level: ExplorerLevel
    var kind: String
    var kindLabel: String
    var tone: ExplorerTone
    var name: String
    var sub: String?
    var path: String?
    var line: Int?
    var files: [String]
    var fileHashes: [String: String]
    var notes: String
    var page: ExplorerPage
    var links: [ExplorerLink]
    var updatedAt: Date
    var work: [ExplorerItemWork]
}

struct ExplorerSnapshotInfo: Codable, Sendable, Hashable {
    var commit: String?
    var generatedAt: Date?
    var model: String?
    var baseHead: String
    var outOfDate: Bool
    var items: [ExplorerItemInfo]
}

struct LiveExplorerRun: Codable, Sendable, Hashable {
    var phase: ExplorerPhase
    var done: Int
    var total: Int
    var startedAt: Date
    var error: String?
    var recent: [ExplorerActivity] = []
}

extension LiveExplorerRun {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decode(ExplorerPhase.self, forKey: .phase)
        done = try container.decode(Int.self, forKey: .done)
        total = try container.decode(Int.self, forKey: .total)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        recent = try container.decodeIfPresent([ExplorerActivity].self, forKey: .recent) ?? []
    }
}

struct ExplorerActivity: Codable, Sendable, Hashable {
    var at: Date
    var tool: String
    var detail: String
}

struct ExplorerGenerateStarted: Codable, Sendable, Hashable {
    var started: Bool
}

enum ExplorerCommands {
    struct Get: DaemonCommand {
        static let name = "explorer.get"
        typealias Response = ExplorerSnapshotInfo
        var projectID: Int64
    }

    struct Generate: DaemonCommand {
        static let name = "explorer.generate"
        typealias Response = ExplorerGenerateStarted
        var projectID: Int64
    }

    struct Cancel: DaemonCommand {
        static let name = "explorer.cancel"
        var projectID: Int64
    }
}
