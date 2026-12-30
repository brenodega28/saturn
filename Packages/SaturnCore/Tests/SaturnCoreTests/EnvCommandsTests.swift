import Foundation
import Synchronization
import Testing
@testable import SaturnCore

final class FrameTap: Sendable {
    private let socket: URL
    private let frames = Mutex<[Data]>([])

    init(socket: URL) {
        self.socket = socket
    }

    var transport: DaemonTransport {
        .custom { [self] in try open() }
    }

    var recorded: [Data] { frames.withLock { $0 } }

    func contains(_ bytes: String) -> Bool {
        let needle = Data(bytes.utf8)
        return recorded.contains { $0.range(of: needle) != nil }
    }

    private func open() throws -> LineChannel {
        var descriptors: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw ChannelError.closed }
        let app = LineChannel(socket: descriptors[0])
        let client = LineChannel(socket: descriptors[1])
        let daemon = LineChannel(socket: try UnixSocket.connect(path: socket.path))
        client.whenClosed { daemon.close() }
        daemon.whenClosed { client.close() }
        Task.detached { [self] in
            for await line in client.lines { record(line); try? daemon.sendRaw(Self.terminated(line)) }
        }
        Task.detached { [self] in
            for await line in daemon.lines { record(line); try? client.sendRaw(Self.terminated(line)) }
        }
        return app
    }

    private func record(_ line: Data) {
        frames.withLock { $0.append(line) }
    }

    private static func terminated(_ line: Data) -> Data {
        var data = line
        data.append(0x0A)
        return data
    }
}

@MainActor
@Suite(.serialized) struct EnvCommandsTests {
    static let secret = "sock-secret-5d27be04"
    static let laterSecret = "later-secret-c9e1a7f3"

    @Test func envCommandsAndEventsNeverCarryAValue() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        let tap = FrameTap(socket: h.paths.daemonSocket)
        let client = DaemonClient(transport: tap.transport, replicasDirectory: h.clientRoot.appending(path: "tap/replicas", directoryHint: .isDirectory))
        client.backoff = [.milliseconds(50)]
        defer { client.stop() }
        do {
            let project = try h.host.database.openProject(at: h.repo.root)
            let projectId = try #require(project.id)
            let store = h.host.projectEnvironment.store
            try store.set(Self.secret, name: "DATABASE_URL", projectId: projectId)
            var heard: [[EnvVariable]] = []
            client.onEvent = { event in
                if case .envChanged(let id, let variables) = event, id == projectId { heard.append(variables) }
            }
            client.start()
            try await client.waitUntilConnected()

            let listed = try await client.send(EnvCommands.List(projectId: projectId))
            #expect(listed.variables.map(\.name) == ["DATABASE_URL"])
            #expect(listed.variables.first?.hasValue == true)
            #expect(listed.variables.first?.requested == false)

            let requested = try await client.send(EnvCommands.Request(projectId: projectId, name: "API_TOKEN", reason: "The app calls the payments API"))
            #expect(requested.variable.name == "API_TOKEN")
            #expect(requested.variable.requested && !requested.variable.hasValue)
            #expect(requested.variable.reason == "The app calls the payments API")
            #expect(requested.variable.requestedAt != nil)
            try await waitUntil(timeout: .seconds(10)) { heard.contains { $0.contains { $0.name == "API_TOKEN" && $0.requested } } }
            let chat = try h.host.database.ensureMainChat(projectId: projectId)
            let notes = try h.host.database.chatMessages(taskId: chat.id!).filter { $0.kind == .note }.map(\.text)
            #expect(notes.contains("Needs a value: API_TOKEN — The app calls the payments API"))

            let untouched = try await client.send(EnvCommands.Touch(projectId: projectId, name: "API_TOKEN"))
            #expect(untouched.variable.requested && !untouched.variable.hasValue && untouched.variable.touchedAt != nil)

            try store.set(Self.laterSecret, name: "API_TOKEN", projectId: projectId)
            let heardBefore = heard.count
            let touched = try await client.send(EnvCommands.Touch(projectId: projectId, name: "API_TOKEN"))
            #expect(touched.variable.hasValue && !touched.variable.requested)
            try await waitUntil(timeout: .seconds(10)) { heard.count > heardBefore }
            #expect(heard.last?.first { $0.name == "API_TOKEN" }?.hasValue == true)
            #expect(heard.last?.first { $0.name == "API_TOKEN" }?.requested == false)

            let final = try await client.send(EnvCommands.List(projectId: projectId))
            #expect(final.variables.map(\.name) == ["API_TOKEN", "DATABASE_URL"])
            #expect(final.variables.allSatisfy { $0.hasValue })

            await #expect(throws: (any Error).self) {
                try await client.send(EnvCommands.Request(projectId: projectId, name: "bad name", reason: "x"))
            }
            await #expect(throws: (any Error).self) {
                try await client.send(EnvCommands.List(projectId: 987_654))
            }

            #expect(tap.contains("env.changed"))
            #expect(tap.contains("env.touch"))
            #expect(!tap.contains(Self.secret))
            #expect(!tap.contains(Self.laterSecret))
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    @Test func envVariableEncodesTheFrozenShape() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let variable = EnvVariable(name: "API_TOKEN", hasValue: false, requested: true, requestedBy: "Builder 1", reason: "Calls the API", requestedAt: date, touchedAt: nil)
        let json = try #require(try JSONSerialization.jsonObject(with: CommandCoding.encoder.encode(variable)) as? [String: Any])
        #expect(Set(json.keys) == ["name", "hasValue", "requested", "requestedBy", "reason", "requestedAt"])
        #expect(json["requestedAt"] as? String == "2027-01-15T08:00:00Z")
        #expect(EnvCommands.List.name == "env.list")
        #expect(EnvCommands.Request.name == "env.request")
        #expect(EnvCommands.Touch.name == "env.touch")
    }
}
