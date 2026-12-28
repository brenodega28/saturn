import Foundation
import SaturnCore

struct ProjectMachine: Codable, Hashable, Sendable, Identifiable {
    var daemonID: String
    var name: String
    var path: String
    var memberProjectID: Int64
    var isHome: Bool
    var isReachable: Bool
    var removedAt: Date?

    var id: String { daemonID }
    var isActive: Bool { removedAt == nil }
}

struct ProjectMachineList: Codable, Hashable, Sendable {
    var home: ProjectMachine
    var machines: [ProjectMachine]

    var active: [ProjectMachine] { machines.filter(\.isActive) }
    var hasChoice: Bool { active.count >= 2 }

    func machine(_ daemonID: String?) -> ProjectMachine? {
        guard let daemonID else { return nil }
        return active.first { $0.daemonID.caseInsensitiveCompare(daemonID) == .orderedSame }
    }

    func awayMachine(_ daemonID: String?) -> ProjectMachine? {
        guard let machine = machine(daemonID), !machine.isHome else { return nil }
        return machine
    }
}

enum MachineTarget: Codable, Hashable, Sendable {
    case local
    case destination(String)

    private enum Keys: String, CodingKey { case local, destination }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .local: try container.encode(true, forKey: .local)
        case .destination(let value): try container.encode(value, forKey: .destination)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        if let value = try container.decodeIfPresent(String.self, forKey: .destination) {
            self = .destination(value)
        } else {
            self = .local
        }
    }
}

enum ProjectMachineCommands {
    struct Add: DaemonCommand {
        static let name = "project.addMachine"
        struct Response: Codable, Sendable { var machine: ProjectMachine }
        var projectID: Int64
        var machine: MachineTarget
        var path: String
    }

    struct Remove: DaemonCommand {
        static let name = "project.removeMachine"
        var projectID: Int64
        var daemonID: String
    }

    struct List: DaemonCommand {
        static let name = "project.machines"
        typealias Response = ProjectMachineList
        var projectID: Int64
    }

    struct SetChatMachine: DaemonCommand {
        static let name = "chat.setMachine"
        var chatID: Int64
        var daemonID: String?

        private enum Keys: String, CodingKey { case chatID, daemonID }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(chatID, forKey: .chatID)
            try container.encode(daemonID, forKey: .daemonID)
        }
    }
}
