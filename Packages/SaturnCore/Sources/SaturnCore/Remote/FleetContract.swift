import Foundation

public struct ProjectMachine: Codable, Sendable, Hashable {
    public var daemonID: String
    public var name: String
    public var path: String
    public var memberProjectID: Int64
    public var isHome: Bool
    public var isReachable: Bool
    public var removedAt: Date?

    public init(daemonID: String, name: String, path: String, memberProjectID: Int64, isHome: Bool, isReachable: Bool, removedAt: Date? = nil) {
        self.daemonID = daemonID
        self.name = name
        self.path = path
        self.memberProjectID = memberProjectID
        self.isHome = isHome
        self.isReachable = isReachable
        self.removedAt = removedAt
    }
}

@MainActor
public protocol FleetRouting: AnyObject {
    func send<C: DaemonCommand>(_ command: C, to daemon: DaemonID) async throws -> C.Response
}

@MainActor
public protocol ProjectMachineDirectory: AnyObject {
    func machines(projectID: Int64) -> [ProjectMachine]
    func home(ofLocalProject projectID: Int64) -> (daemon: DaemonID, projectID: Int64)?
    func chatMachine(chatID: Int64) -> DaemonID?
    func setChatMachine(chatID: Int64, daemon: DaemonID?) throws
}

@MainActor
public final class FleetServices {
    public var router: (any FleetRouting)?
    public var machines: (any ProjectMachineDirectory)?

    public init() {}
}
