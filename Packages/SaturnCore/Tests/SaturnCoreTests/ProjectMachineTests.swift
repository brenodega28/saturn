import Foundation
import Testing
@testable import SaturnCore

@MainActor
func commandFailure(_ body: () async throws -> Void) async -> CommandFailure? {
    do {
        try await body()
        return nil
    } catch let failure as CommandFailure {
        return failure
    } catch {
        return CommandFailure(code: .failed, message: "\(error)")
    }
}

@MainActor
@Suite(.serialized) struct ProjectMachineTests {
    @Test func openingAProjectRecordsItsOldestRootCommit() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let root = try await trio.home.repo.git.run(["rev-list", "--max-parents=0", "HEAD"], in: trio.home.repo.root).trimmed
        #expect(trio.homeProject.rootCommit == root)
        #expect(try trio.home.host.database.project(id: trio.homeProject.id!)?.rootCommit == root)
        #expect(try await trio.home.repo.git.rootCommit(at: trio.home.repo.root) == root)
    }

    @Test func addingAMachineWithTheSameHistoryLinksBothDaemons() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }

        let machine = try await trio.addMachine(trio.member)

        #expect(machine.daemonID == trio.memberID.uuidString.lowercased())
        #expect(machine.isHome == false && machine.isReachable)
        #expect(machine.path == trio.member.repo.root.standardizedFileURL.path)
        let link = try #require(try trio.home.host.database.activeMachineLink(projectId: trio.homeProject.id!, daemon: trio.memberID))
        #expect(link.memberProjectId == machine.memberProjectID)
        let home = try #require(try trio.member.host.database.activeHomeLink(projectId: machine.memberProjectID))
        #expect(home.homeDaemon == trio.homeID && home.homeProjectId == trio.homeProject.id!)

        let directory = try #require(trio.home.host.fleetServices.machines)
        #expect(directory.machines(projectID: trio.homeProject.id!).map(\.isHome) == [true, false])
        #expect(directory.home(ofLocalProject: trio.homeProject.id!) == nil)
        let memberDirectory = try #require(trio.member.host.fleetServices.machines)
        #expect(memberDirectory.home(ofLocalProject: machine.memberProjectID)?.daemon == trio.homeID)
        #expect(memberDirectory.machines(projectID: machine.memberProjectID).isEmpty)

        let listed = try await trio.home.host.perform(ProjectMachineCommands.Machines(projectID: trio.homeProject.id!))
        #expect(listed.home.daemonID == trio.homeID.uuidString.lowercased() && listed.home.isHome)
        #expect(listed.machines.map(\.daemonID) == [machine.daemonID])
        let fromMember = try await trio.member.host.perform(ProjectMachineCommands.Machines(projectID: machine.memberProjectID))
        #expect(fromMember == listed)
    }

    @Test func aMachineWithADifferentHistoryIsRefusedAndNothingIsLinked() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let other = DaemonTestPaths.shortDirectory("eh")
        let git = trio.member.repo.git
        try await git.run(["init", "-b", "main"], in: other)
        try "other\n".write(to: other.appending(path: "OTHER.md"), atomically: true, encoding: .utf8)
        try await git.run(["add", "OTHER.md"], in: other)
        try await git.run(["commit", "-m", "Unrelated start"], in: other)
        defer { try? FileManager.default.removeItem(at: other) }
        let otherRoot = try await git.rootCommit(at: other)

        let failure = await commandFailure { _ = try await trio.addMachine(trio.member, path: other) }

        #expect(failure?.code == .differentHistory)
        #expect(failure?.message.contains(otherRoot) == true)
        #expect(failure?.message.contains(trio.homeProject.rootCommit!) == true)
        #expect(try trio.home.host.database.machineLinks(projectId: trio.homeProject.id!).isEmpty)
        #expect(try trio.member.host.database.activeHomeLinks().isEmpty)
        #expect(try trio.member.host.database.localProject(path: other.standardizedFileURL.path) == nil)
    }

    @Test func aPathThatIsNotARepositoryIsRefused() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let empty = DaemonTestPaths.shortDirectory("en")
        defer { try? FileManager.default.removeItem(at: empty) }

        let failure = await commandFailure { _ = try await trio.addMachine(trio.member, path: empty) }

        #expect(failure?.code == .notARepository)
        #expect(try trio.home.host.database.machineLinks(projectId: trio.homeProject.id!).isEmpty)
        #expect(try trio.member.host.database.activeHomeLinks().isEmpty)
    }

    @Test func addingTheSameMachineTwiceOrTheHomeItselfIsRefused() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        _ = try await trio.addMachine(trio.member)

        let twice = await commandFailure { _ = try await trio.addMachine(trio.member) }
        let itself = await commandFailure {
            _ = try await trio.home.host.perform(ProjectMachineCommands.AddMachine(
                projectID: trio.homeProject.id!, machine: .thisMac, path: trio.home.repo.root.path
            ))
        }

        #expect(twice?.code == .alreadyLinked)
        #expect(itself?.code == .alreadyLinked)
        #expect(try trio.home.host.database.machineLinks(projectId: trio.homeProject.id!).count == 1)
        #expect(try trio.member.host.database.activeHomeLinks().count == 1)
    }

    @Test func anUnreachableMachineIsRefusedWithoutLinking() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }

        let failure = await commandFailure {
            _ = try await trio.home.host.perform(ProjectMachineCommands.AddMachine(
                projectID: trio.homeProject.id!, machine: .init(daemonID: DaemonID()), path: "/tmp"
            ))
        }

        #expect(failure?.code == .unreachable)
        #expect(try trio.home.host.database.machineLinks(projectId: trio.homeProject.id!).isEmpty)
    }

    @Test func aMachineReachableOnlyThroughAnotherMachineLinksThroughTheRelay() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        #expect(trio.home.host.fleet.connectedClient(daemon: trio.relayID) == nil)

        let machine = try await trio.addMachine(trio.relay)

        #expect(machine.daemonID == trio.relayID.uuidString.lowercased())
        let home = try #require(try trio.relay.host.database.activeHomeLink(projectId: machine.memberProjectID))
        #expect(home.homeDaemon == trio.homeID)
    }

    @Test func removingAMachineUnlinksBothSidesAndMovesItsChatsHome() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let machine = try await trio.addMachine(trio.member)
        let chat = try trio.home.host.database.insert(Chat(
            projectId: trio.homeProject.id!, title: "On the member", body: "", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now
        ))
        let directory = try #require(trio.home.host.fleetServices.machines)
        try directory.setChatMachine(chatID: chat.id!, daemon: trio.memberID)
        #expect(directory.chatMachine(chatID: chat.id!) == trio.memberID)

        let homeRemoval = await commandFailure {
            _ = try await trio.home.host.perform(ProjectMachineCommands.RemoveMachine(
                projectID: trio.homeProject.id!, daemonID: trio.homeID.uuidString
            ))
        }
        #expect(homeRemoval?.code == .isHome)

        _ = try await trio.home.host.perform(ProjectMachineCommands.RemoveMachine(projectID: trio.homeProject.id!, daemonID: machine.daemonID))

        #expect(try trio.home.host.database.activeMachineLinks(projectId: trio.homeProject.id!).isEmpty)
        #expect(try trio.home.host.database.machineLinks(projectId: trio.homeProject.id!).first?.removedAt != nil)
        #expect(try trio.member.host.database.activeHomeLink(projectId: machine.memberProjectID) == nil)
        #expect(directory.chatMachine(chatID: chat.id!) == nil)
        #expect(directory.machines(projectID: trio.homeProject.id!).isEmpty)
        let listed = try await trio.home.host.perform(ProjectMachineCommands.Machines(projectID: trio.homeProject.id!))
        #expect(listed.machines.map { $0.removedAt != nil } == [true])
        #expect(listed.machines.first?.isReachable == false)

        let again = try await trio.addMachine(trio.member)
        #expect(again.memberProjectID == machine.memberProjectID)
        #expect(try trio.home.host.database.activeMachineLinks(projectId: trio.homeProject.id!).count == 1)
    }

    @Test func linksSurviveRestartingEveryDaemon() async throws {
        var trio = try await FleetTrio.make()
        let member = try await trio.addMachine(trio.member)
        let relay = try await trio.addMachine(trio.relay)

        try await trio.restartAll()

        let listed = try await trio.home.host.perform(ProjectMachineCommands.Machines(projectID: trio.homeProject.id!))
        #expect(listed.machines.map(\.daemonID) == [member.daemonID, relay.daemonID])
        #expect(listed.machines.allSatisfy { $0.isReachable })
        #expect(trio.member.host.fleetServices.machines?.home(ofLocalProject: member.memberProjectID)?.daemon == trio.homeID)
        #expect(trio.relay.host.fleetServices.machines?.home(ofLocalProject: relay.memberProjectID)?.daemon == trio.homeID)
        await trio.cleanUp()
    }
}
