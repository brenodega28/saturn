import Foundation
import Testing
@testable import Saturn

@Suite struct ProjectMachinesTests {
    private func machine(_ id: String, home: Bool = false, removed: Bool = false) -> ProjectMachine {
        ProjectMachine(daemonID: id, name: id, path: "/\(id)", memberProjectID: 1, isHome: home, isReachable: true, removedAt: removed ? Date() : nil)
    }

    private func json<C: Encodable>(_ value: C) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test func pickerNeedsTwoActiveMachines() {
        let home = machine("home", home: true)
        #expect(!ProjectMachineList(home: home, machines: [home]).hasChoice)
        #expect(!ProjectMachineList(home: home, machines: [home, machine("box", removed: true)]).hasChoice)
        #expect(ProjectMachineList(home: home, machines: [home, machine("box")]).hasChoice)
    }

    @Test func awayMachineIsNilForHomeAndRemoved() {
        let home = machine("home", home: true)
        let list = ProjectMachineList(home: home, machines: [home, machine("box"), machine("gone", removed: true)])
        #expect(list.awayMachine("box")?.name == "box")
        #expect(list.awayMachine("home") == nil)
        #expect(list.awayMachine("gone") == nil)
        #expect(list.awayMachine(nil) == nil)
    }

    @Test func addMachineEncodesTargets() throws {
        let local = try json(ProjectMachineCommands.Add(projectID: 3, machine: .local, path: "/a"))
        #expect((local["machine"] as? [String: Bool]) == ["local": true])
        let ssh = try json(ProjectMachineCommands.Add(projectID: 3, machine: .destination("me@box"), path: "/a"))
        #expect((ssh["machine"] as? [String: String]) == ["destination": "me@box"])
    }

    @Test func setMachineSendsNullForHome() throws {
        let object = try json(ProjectMachineCommands.SetChatMachine(chatID: 9, daemonID: nil))
        #expect(object["daemonID"] is NSNull)
    }
}
