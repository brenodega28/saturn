import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct FleetRouterTests {
    @Test func aDiallerReachesTheDaemonItDialledDirectly() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let router = try #require(trio.home.host.fleetServices.router)

        let statuses = try await router.send(FleetCommands.List(), to: trio.memberID)

        #expect(statuses.map(\.destination) == [FleetTrio.relayDestination])
    }

    @Test func theDialledDaemonSendsCommandsBackOverTheSameConnection() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        #expect(trio.member.host.fleet.connectedClient(daemon: trio.homeID) == nil)
        let router = try #require(trio.member.host.fleetServices.router)

        let statuses = try await router.send(FleetCommands.List(), to: trio.homeID)

        #expect(statuses.map(\.destination) == [FleetTrio.memberDestination])
    }

    @Test func aDaemonWithoutADirectLinkIsReachedThroughARelayBothWays() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let homeRouter = try #require(trio.home.host.fleetServices.router as? FleetRouter)
        let relayRouter = try #require(trio.relay.host.fleetServices.router as? FleetRouter)
        #expect(!homeRouter.directPeers.contains { $0.id == trio.relayID })

        let fromHome = try await homeRouter.send(FleetCommands.List(), to: trio.relayID)
        let fromRelay = try await relayRouter.send(FleetCommands.List(), to: trio.homeID)

        #expect(fromHome.isEmpty)
        #expect(fromRelay.map(\.destination) == [FleetTrio.memberDestination])
        #expect(homeRouter.isReachable(trio.relayID))
    }

    @Test func aRelayedCommandCarriesTheOriginalCallerToTheTarget() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let router = try #require(trio.home.host.fleetServices.router)
        let root = try #require(trio.homeProject.rootCommit)

        let linked = try await router.send(
            ProjectMachineCommands.LinkHome(path: trio.relay.repo.root.path, homeDaemonID: trio.homeID, homeProjectID: trio.homeProject.id!, rootCommit: root),
            to: trio.relayID
        )

        #expect(try trio.relay.host.database.activeHomeLink(projectId: linked.memberProjectID)?.homeDaemon == trio.homeID)
    }

    @Test func aPlainClientCantForgeTheOriginOfARelayedCommand() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let client = try await trio.relay.connectedClient()
        defer { client.stop() }
        let root = try #require(trio.homeProject.rootCommit)
        let link = ProjectMachineCommands.LinkHome(
            path: trio.relay.repo.root.path, homeDaemonID: trio.homeID, homeProjectID: trio.homeProject.id!, rootCommit: root
        )

        let result = try await client.send(FleetCommands.Relay(
            target: trio.relayID, command: ProjectMachineCommands.LinkHome.name, args: try JSONValue.decoding(CommandCoding.encoder.encode(link)),
            origin: trio.homeID
        ))

        #expect(result.error?.code == .forbidden)
        #expect(try trio.relay.host.database.activeHomeLinks().isEmpty)
    }

    @Test func anUnknownDaemonIsUnreachable() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let router = try #require(trio.home.host.fleetServices.router)
        let stranger = DaemonID()

        await #expect(throws: FleetUnreachable(daemon: stranger)) {
            _ = try await router.send(FleetCommands.List(), to: stranger)
        }
    }

    @Test func aStoppedDaemonBecomesUnreachable() async throws {
        let trio = try await FleetTrio.make()
        defer { Task { await trio.cleanUp() } }
        let router = try #require(trio.home.host.fleetServices.router)
        await trio.relay.host.stop()
        try await waitUntil(timeout: .seconds(10)) { !trio.member.host.fleet.connectedIdentities.contains { $0.id == trio.relayID } }

        await #expect(throws: FleetUnreachable.self) {
            _ = try await router.send(FleetCommands.List(), to: trio.relayID)
        }
    }
}
