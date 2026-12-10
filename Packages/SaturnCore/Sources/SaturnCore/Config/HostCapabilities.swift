import Foundation
import GRDB

public enum HostCapability: String, Sendable, Hashable, Codable, CaseIterable, CodingKeyRepresentable {
    case display
    case headlessBrowser = "headless_browser"
    case xcodebuild
    case docker
    case networkEgress = "network_egress"
    case sudo

    public var title: String {
        switch self {
        case .display: "Display"
        case .headlessBrowser: "Headless browser"
        case .xcodebuild: "xcodebuild"
        case .docker: "Docker"
        case .networkEgress: "Network access"
        case .sudo: "Passwordless sudo"
        }
    }
}

public struct HostCapabilities: Sendable, Hashable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "hostCapabilities"

    public var host: String?
    public var available: Set<HostCapability>
    public var details: [HostCapability: String]
    public var checkedAt: Date

    public init(host: String? = nil, available: Set<HostCapability>, details: [HostCapability: String] = [:], checkedAt: Date) {
        self.host = host
        self.available = available
        self.details = details
        self.checkedAt = checkedAt
    }

    public static func all(host: String? = nil, checkedAt: Date = .now) -> HostCapabilities {
        HostCapabilities(host: host, available: Set(HostCapability.allCases), checkedAt: checkedAt)
    }

    public func has(_ capability: HostCapability) -> Bool { available.contains(capability) }

    public func detail(_ capability: HostCapability) -> String? { details[capability] }

    public func isFresh(at now: Date, within interval: TimeInterval) -> Bool {
        now.timeIntervalSince(checkedAt) < interval && checkedAt <= now
    }
}

extension AppDatabase {
    public func hostCapabilities(host: String?) throws -> HostCapabilities? {
        try writer.read { db in
            try HostCapabilities.fetchOne(db, sql: "SELECT * FROM hostCapabilities WHERE ifnull(host, '') = ?", arguments: [host ?? ""])
        }
    }

    public func saveHostCapabilities(_ capabilities: HostCapabilities) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM hostCapabilities WHERE ifnull(host, '') = ?", arguments: [capabilities.host ?? ""])
            try capabilities.insert(db)
        }
    }
}
