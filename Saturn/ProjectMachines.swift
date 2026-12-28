import Foundation
import SaturnCore

extension ProjectMachine: @retroactive Identifiable {
    public var id: String { daemonID }
    var isActive: Bool { removedAt == nil }
}

extension ProjectMachineList {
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

enum ChatMachineCommands {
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
