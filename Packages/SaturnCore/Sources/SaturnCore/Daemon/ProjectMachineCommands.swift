import Foundation

public enum ProjectMachineCommands {
    public struct MachineSpec: Codable, Sendable, Hashable {
        public var local: Bool?
        public var destination: String?
        public var daemonID: DaemonID?

        public init(local: Bool? = nil, destination: String? = nil, daemonID: DaemonID? = nil) {
            self.local = local
            self.destination = destination
            self.daemonID = daemonID
        }

        public static let thisMac = MachineSpec(local: true)
    }

    public struct AddMachine: DaemonCommand {
        public static let name = "project.addMachine"
        public typealias Response = AddedMachine
        public var projectID: Int64
        public var machine: MachineSpec
        public var path: String

        public init(projectID: Int64, machine: MachineSpec, path: String) {
            self.projectID = projectID
            self.machine = machine
            self.path = path
        }
    }

    public struct RemoveMachine: DaemonCommand {
        public static let name = "project.removeMachine"
        public var projectID: Int64
        public var daemonID: String

        public init(projectID: Int64, daemonID: String) {
            self.projectID = projectID
            self.daemonID = daemonID
        }
    }

    public struct Machines: DaemonCommand {
        public static let name = "project.machines"
        public typealias Response = ProjectMachineList
        public var projectID: Int64

        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct InspectPath: DaemonCommand {
        public static let name = "project.inspectPath"
        public typealias Response = PathInspection
        public var path: String

        public init(path: String) { self.path = path }
    }

    public struct LinkHome: DaemonCommand {
        public static let name = "project.linkHome"
        public typealias Response = LinkedHome
        public var path: String
        public var homeDaemonID: DaemonID
        public var homeProjectID: Int64
        public var rootCommit: String

        public init(path: String, homeDaemonID: DaemonID, homeProjectID: Int64, rootCommit: String) {
            self.path = path
            self.homeDaemonID = homeDaemonID
            self.homeProjectID = homeProjectID
            self.rootCommit = rootCommit
        }
    }

    public struct UnlinkHome: DaemonCommand {
        public static let name = "project.unlinkHome"
        public var memberProjectID: Int64
        public var homeProjectID: Int64

        public init(memberProjectID: Int64, homeProjectID: Int64) {
            self.memberProjectID = memberProjectID
            self.homeProjectID = homeProjectID
        }
    }

    public struct BaseAdvanced: DaemonCommand {
        public static let name = "project.baseAdvanced"
        public var homeProjectID: Int64
        public var sha: String
        public var base: String?

        public init(homeProjectID: Int64, sha: String, base: String? = nil) {
            self.homeProjectID = homeProjectID
            self.sha = sha
            self.base = base
        }
    }

    public struct PullBase: DaemonCommand {
        public static let name = "project.pullBase"
        public typealias Response = PullOutcome
        public var projectID: Int64
        public var sha: String
        public var base: String?

        public init(projectID: Int64, sha: String, base: String? = nil) {
            self.projectID = projectID
            self.sha = sha
            self.base = base
        }
    }

    public struct SyncNote: DaemonCommand {
        public static let name = "project.syncNote"
        public var homeProjectID: Int64
        public var text: String

        public init(homeProjectID: Int64, text: String) {
            self.homeProjectID = homeProjectID
            self.text = text
        }
    }
}

public struct AddedMachine: Codable, Sendable, Hashable {
    public var machine: ProjectMachine

    public init(machine: ProjectMachine) { self.machine = machine }
}

public struct ProjectMachineList: Codable, Sendable, Hashable {
    public var home: ProjectMachine
    public var machines: [ProjectMachine]

    public init(home: ProjectMachine, machines: [ProjectMachine]) {
        self.home = home
        self.machines = machines
    }
}

public struct PathInspection: Codable, Sendable, Hashable {
    public var path: String
    public var rootCommit: String
    public var machineName: String
    public var linkedHome: DaemonID?
    public var linkedHomeProjectID: Int64?
    public var hasMachines: Bool

    public init(path: String, rootCommit: String, machineName: String, linkedHome: DaemonID? = nil, linkedHomeProjectID: Int64? = nil, hasMachines: Bool = false) {
        self.path = path
        self.rootCommit = rootCommit
        self.machineName = machineName
        self.linkedHome = linkedHome
        self.linkedHomeProjectID = linkedHomeProjectID
        self.hasMachines = hasMachines
    }
}

public struct LinkedHome: Codable, Sendable, Hashable {
    public var memberProjectID: Int64
    public var path: String

    public init(memberProjectID: Int64, path: String) {
        self.memberProjectID = memberProjectID
        self.path = path
    }
}

public struct PullOutcome: Codable, Sendable, Hashable {
    public var pulled: Bool
    public var reason: String?

    public init(pulled: Bool, reason: String? = nil) {
        self.pulled = pulled
        self.reason = reason
    }
}
