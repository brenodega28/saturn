import Darwin
import Foundation
import GRDB
import NIOWebSocket
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized, .timeLimit(.minutes(3))) struct FleetRelayTests {
    @Test func relayCarriesHelloSnapshotAndCommandsToTheFleetHost() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let chat = try pair.remote.host.database.ensureMainChat(projectId: pair.remoteProject.id!)
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()

        let socket = pair.local.fleetSocket(port: port, daemonID: pair.remoteID.uuidString.lowercased(), token: token)
        let messages = try await socket.handshake()
        guard case .welcome(let welcome) = messages.first else { Issue.record("Expected welcome, got \(messages)"); return }
        #expect(welcome.daemon.id == pair.remoteID)
        #expect(try Self.projectNames(in: messages) == [pair.remoteProject.name])
        #expect(socket.frames.allSatisfy { !$0.contains("\n") })
        try await waitUntil { pair.remote.host.status().clients == 2 }

        let result = try await socket.perform(ChatCommands.Send(chatID: chat.id!, text: "hello through the relay"))
        #expect(result.error == nil)
        try await waitUntil {
            ((try? pair.remote.host.database.chatMessages(taskId: chat.id!)) ?? []).contains { $0.text == "hello through the relay" }
        }
        #expect(try pair.local.host.database.chatMessages(taskId: chat.id!).allSatisfy { $0.text != "hello through the relay" })

        socket.close()
        _ = try await socket.closeCode()
        try await waitUntil { pair.remote.host.status().clients == 1 }
        await pair.cleanUp()
    }

    @Test func pairedDeviceListsFleetHostsWithDaemonIDs() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()

        let socket = pair.local.remoteSocket(port: port, token: token)
        try await socket.handshake()
        let result = try await socket.perform(FleetCommands.List())
        #expect(result.error == nil)
        let hosts = try CommandCoding.decoder.decode([FleetHostStatus].self, from: try #require(result.ok))
        #expect(hosts.map(\.destination) == [FleetPair.destination])
        #expect(hosts.map(\.daemon) == [pair.remoteID])
        #expect(hosts.map(\.state) == [.connected])
        socket.close()
        _ = try await socket.closeCode()
        await pair.cleanUp()
    }

    @Test func relayRefusesWhatRemoteAccessPolicyForbids() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let chat = try pair.remote.host.database.ensureMainChat(projectId: pair.remoteProject.id!)
        let marker = pair.remote.repo.root.appending(path: "relay-exec-marker")
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()
        let socket = pair.local.fleetSocket(port: port, daemonID: pair.remoteID.uuidString.lowercased(), token: token)
        try await socket.handshake()

        let exec = try await socket.perform(CodeCommands.Exec(projectID: pair.remoteProject.id!, arguments: ["touch", marker.path], directory: nil))
        #expect(exec.error?.code == .forbidden)
        #expect(exec.error?.message.contains("code.exec") == true)
        let delete = try await socket.perform(ChatCommands.Delete(chatID: chat.id!))
        #expect(delete.error?.code == .forbidden)

        let request = FileRequest(kind: .agentFile, id: "1/notes.md")
        try socket.send(.file(request))
        var chunk: FileChunk?
        while chunk == nil {
            if case .fileChunk(let next) = try await socket.next(), next.requestID == request.requestID { chunk = next }
        }
        #expect(chunk?.end == true)
        #expect(chunk?.error == "A remote device can’t read this file.")

        #expect(try await socket.perform(SettingsCommands.Status()).error == nil)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(try pair.remote.host.database.task(id: chat.id!) != nil)
        socket.close()
        _ = try await socket.closeCode()
        await pair.cleanUp()
    }

    @Test func screeningForwardsAllowedMessagesAndDropsUnreadableOnes() throws {
        func screen(_ message: ProtocolMessage) throws -> RelayScreening {
            RemoteAccessGateway.screen(String(decoding: try ProtocolMessage.encode(message), as: UTF8.self))
        }
        let allowed = try CommandCoding.envelope(ChatCommands.Send(chatID: 1, text: "hi"))
        guard case .forward = try screen(.command(allowed)) else { Issue.record("Expected forward"); return }
        guard case .forward = try screen(.file(FileRequest(kind: .transcript, id: "1"))) else { Issue.record("Expected forward"); return }
        guard case .drop = RemoteAccessGateway.screen("not json") else { Issue.record("Expected drop"); return }
        let register = try CommandCoding.envelope(FleetCommands.Register(destination: "elsewhere"))
        guard case .answer(.result(let result)) = try screen(.command(register)) else { Issue.record("Expected refusal"); return }
        #expect(result.error?.code == .forbidden)
    }

    @Test func badOrMissingTokenClosesWithUnauthorized() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let id = pair.remoteID.uuidString.lowercased()

        for token in [nil, "not-a-token"] as [String?] {
            let frame = try await pair.local.fleetSocket(port: port, daemonID: id, token: token).closeFrame()
            #expect(frame?.closeCode == .unknown(4401))
            #expect(frame?.reason == "Unauthorized")
        }
        #expect(pair.remote.host.status().clients == 1)
        await pair.cleanUp()
    }

    @Test func unknownDaemonIDClosesWithUnknownMachine() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()

        for id in [UUID().uuidString.lowercased(), pair.local.host.identity.id.uuidString.lowercased(), "not-a-uuid"] {
            let frame = try await pair.local.fleetSocket(port: port, daemonID: id, token: token).closeFrame()
            #expect(frame?.closeCode == .unknown(4404), "\(id)")
            #expect(frame?.reason == "Unknown machine")
        }
        await pair.cleanUp()
    }

    @Test func unreachableHostClosesWith4502AndRecoversWhenItComesBack() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()
        let id = pair.remoteID.uuidString.lowercased()
        let fleet = pair.local.host.fleet

        fleet.transport = { _ in .socket(URL(fileURLWithPath: "/tmp/no-such-saturnd.sock")) }
        let failed = try await pair.local.fleetSocket(port: port, daemonID: id, token: token).closeFrame()
        #expect(failed?.closeCode == .unknown(4502))
        #expect(failed?.reason == "build-box is unreachable")

        fleet.transport = { _ in .custom(Self.exitingChannel) }
        let exited = try await pair.local.fleetSocket(port: port, daemonID: id, token: token).closeFrame()
        #expect(exited?.closeCode == .unknown(4502))
        #expect(exited?.reason == "build-box is unreachable")

        pair.point(fleet)
        let socket = pair.local.fleetSocket(port: port, daemonID: id, token: token)
        guard case .welcome(let welcome) = try await socket.handshake().first else { Issue.record("Expected welcome"); return }
        #expect(welcome.daemon.id == pair.remoteID)
        socket.close()
        _ = try await socket.closeCode()
        await pair.cleanUp()
    }

    @Test func transportExitAfterHandshakeClosesWith4502() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()
        let socket = pair.local.fleetSocket(port: port, daemonID: pair.remoteID.uuidString.lowercased(), token: token)
        try await socket.handshake()

        let relayed = try #require(pair.local.remote.gateway.bridges.all.first)
        relayed.channel.close()
        let frame = try await socket.closeFrame()
        #expect(frame?.closeCode == .unknown(4502))
        #expect(frame?.reason == "build-box is unreachable")
        await pair.cleanUp()
    }

    @Test func revokingTheDeviceClosesEveryRelayedSocket() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, device) = try pair.local.pairedToken()
        let (otherToken, _) = try pair.local.pairedToken("Tablet")
        let id = pair.remoteID.uuidString.lowercased()

        let first = pair.local.fleetSocket(port: port, daemonID: id, token: token)
        let second = pair.local.fleetSocket(port: port, daemonID: id, token: token)
        let direct = pair.local.remoteSocket(port: port, token: token)
        let other = pair.local.fleetSocket(port: port, daemonID: id, token: otherToken)
        for socket in [first, second, direct, other] { try await socket.handshake() }
        try await waitUntil { pair.remote.host.status().clients == 4 }

        #expect(try pair.local.remote.revoke(device.id))
        for socket in [first, second, direct] {
            #expect(try await socket.closeCode() == .unknown(4401))
        }
        try await waitUntil { pair.remote.host.status().clients == 2 }
        #expect(try await other.perform(SettingsCommands.Status()).error == nil)

        let again = try await pair.local.fleetSocket(port: port, daemonID: id, token: token).closeFrame()
        #expect(again?.closeCode == .unknown(4401))
        other.close()
        _ = try await other.closeCode()
        await pair.cleanUp()
    }

    @Test func remoteAccessStopClosesRelayedSocketsNormally() async throws {
        let pair = try await FleetPair.make()
        try await pair.register()
        let port = try await pair.local.enableRemoteAccess()
        let (token, _) = try pair.local.pairedToken()
        let socket = pair.local.fleetSocket(port: port, daemonID: pair.remoteID.uuidString.lowercased(), token: token)
        try await socket.handshake()

        _ = try await pair.local.host.perform(RemoteAccessCommands.SetEnabled(enabled: false))
        #expect(try await socket.closeCode() == .normalClosure)
        try await waitUntil { pair.remote.host.status().clients == 1 }
        await pair.cleanUp()
    }

    nonisolated static func exitingChannel() throws -> LineChannel {
        var sockets: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw ChannelError.closed }
        Darwin.close(sockets[1])
        return LineChannel(socket: sockets[0])
    }

    static func projectNames(in messages: [ProtocolMessage]) throws -> [String] {
        let snapshot = messages.reduce(into: Data()) { data, message in
            if case .snapshotChunk(let chunk) = message { data.append(chunk.data) }
        }
        let file = DaemonTestPaths.shortDirectory("rs").appending(path: "replica.sqlite")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try snapshot.write(to: file)
        return try DatabaseQueue(path: file.path).read { try String.fetchAll($0, sql: "SELECT name FROM project ORDER BY id") }
    }
}
