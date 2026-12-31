import Foundation

public enum AppCommands {
    public struct List: DaemonCommand {
        public static let name = "app.list"
        public typealias Response = [AppInstance]
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct Start: DaemonCommand {
        public static let name = "app.start"
        public typealias Response = AppInstance
        public var projectID: Int64
        public var name: String
        public var command: String?
        public var directory: String?
        public var port: Int?
        public init(projectID: Int64, name: String, command: String? = nil, directory: String? = nil, port: Int? = nil) {
            self.projectID = projectID
            self.name = name
            self.command = command
            self.directory = directory
            self.port = port
        }
    }

    public struct Stop: DaemonCommand {
        public static let name = "app.stop"
        public typealias Response = AppInstance
        public var projectID: Int64
        public var name: String
        public init(projectID: Int64, name: String) {
            self.projectID = projectID
            self.name = name
        }
    }

    public struct Restart: DaemonCommand {
        public static let name = "app.restart"
        public typealias Response = AppInstance
        public var projectID: Int64
        public var name: String
        public init(projectID: Int64, name: String) {
            self.projectID = projectID
            self.name = name
        }
    }

    public struct Logs: DaemonCommand {
        public static let name = "app.logs"
        public typealias Response = [AppLogLine]
        public var projectID: Int64
        public var name: String
        public var limit: Int?
        public init(projectID: Int64, name: String, limit: Int? = nil) {
            self.projectID = projectID
            self.name = name
            self.limit = limit
        }
    }
}
