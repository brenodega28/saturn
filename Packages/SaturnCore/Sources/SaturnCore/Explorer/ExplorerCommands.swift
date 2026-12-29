import Foundation

public enum ExplorerCommands {
    public struct Get: DaemonCommand {
        public static let name = "explorer.get"
        public typealias Response = ExplorerSnapshotInfo
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct Generate: DaemonCommand {
        public static let name = "explorer.generate"
        public typealias Response = Started
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct Cancel: DaemonCommand {
        public static let name = "explorer.cancel"
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct Started: Codable, Sendable, Hashable {
        public var started: Bool
        public init(started: Bool = true) { self.started = started }
    }
}
