import Darwin
import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct StartupEnvironmentTests {
    @Test func shouldCheckEnvironmentOnConnect() {
        let ready = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "1.0.0"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true)
        )
        #expect(AppModel.shouldCheckEnvironmentOnConnect(environment: nil, isChecking: false))
        #expect(!AppModel.shouldCheckEnvironmentOnConnect(environment: nil, isChecking: true))
        #expect(!AppModel.shouldCheckEnvironmentOnConnect(environment: ready, isChecking: false))
        #expect(!AppModel.shouldCheckEnvironmentOnConnect(environment: nil, isChecking: false, liveReport: ready))
    }

    @Test func liveReportSkipsDuplicateCheckEnvironmentOnStartup() async throws {
        let (model, connection, identity, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        let report = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "1.0.0"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true)
        )
        var daemonEnv = DaemonEnvironment(providerMode: .claudeSignIn, providerReady: true)
        daemonEnv.report = report

        server.start(identity: identity, daemonEnv: daemonEnv) { envelope in
            if envelope.name == SettingsCommands.Get.name {
                return .ok(try JSONEncoder().encode(DaemonSettings()))
            }
            return .ok(Data("{}".utf8))
        }

        connection.start()
        let deadline = ContinuousClock.now + .seconds(5)
        while model.environment == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        await model.runLocalStartupIfConnected()
        #expect(model.environment == report)
        #expect(model.providerMode == .claudeSignIn)
        #expect(!server.receivedCommands.contains(SettingsCommands.CheckEnvironment.name))
    }

    @Test func liveIncompleteReportTriggersFirstRunWithoutDuplicateCheck() async throws {
        let (model, connection, identity, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        let incomplete = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .missing,
            provider: .notChosen
        )
        var daemonEnv = DaemonEnvironment(providerMode: nil, providerReady: false)
        daemonEnv.report = incomplete

        server.start(identity: identity, daemonEnv: daemonEnv) { envelope in
            if envelope.name == SettingsCommands.Get.name {
                return .ok(try JSONEncoder().encode(DaemonSettings()))
            }
            return .ok(Data("{}".utf8))
        }

        connection.start()
        let deadline = ContinuousClock.now + .seconds(5)
        while model.environment == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        await model.runLocalStartupIfConnected()
        #expect(model.environment == incomplete)
        #expect(model.environment?.isReady == false)
        #expect(!server.receivedCommands.contains(SettingsCommands.CheckEnvironment.name))
    }

    @Test func nilLiveReportStillRunsCheckEnvironmentOnStartup() async throws {
        let (model, connection, identity, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        let checkedReport = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "1.0.0"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true)
        )
        let liveEmpty = DaemonEnvironment(providerMode: nil, providerReady: false)
        var checkedEnv = DaemonEnvironment(providerMode: .claudeSignIn, providerReady: true)
        checkedEnv.report = checkedReport

        server.start(identity: identity, daemonEnv: liveEmpty) { envelope in
            if envelope.name == SettingsCommands.CheckEnvironment.name {
                return .ok(try JSONEncoder().encode(checkedEnv))
            }
            if envelope.name == SettingsCommands.Get.name {
                return .ok(try JSONEncoder().encode(DaemonSettings()))
            }
            return .ok(Data("{}".utf8))
        }

        connection.start()
        try await connection.client.waitUntilConnected(timeout: .seconds(5))
        let deadline = ContinuousClock.now + .seconds(5)
        while model.environment == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.environment == checkedReport)
        #expect(server.receivedCommands.contains(SettingsCommands.CheckEnvironment.name))
    }

    @Test func localDaemonStartKickstartsImmediatelyWithoutDeadWait() async throws {
        var events: [String] = []
        let t0 = ContinuousClock.now
        let started = try await LocalDaemon.startFlow(
            usesLaunchAgent: true,
            launchAgentState: .enabled,
            isReady: {
                events.append("isReady")
                return false
            },
            kickstart: {
                events.append("kickstart")
            },
            spawn: {
                events.append("spawn")
            },
            waitUntilListening: { timeout in
                events.append("wait(\(timeout.components.seconds)s)")
                return true
            }
        )
        let elapsed = ContinuousClock.now - t0
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        #expect(started)
        #expect(events == ["isReady", "kickstart", "wait(10s)"])
        #expect(ms < 100, "startFlow must kickstart immediately without waiting 5s, took \(ms)ms")
        #expect(LocalDaemon.pollInterval == .milliseconds(20))
    }

    @Test func localDaemonStartSkipsKickstartWhenAlreadyReadyAndFallsBackToSpawn() async throws {
        var readyEvents: [String] = []
        let alreadyReady = try await LocalDaemon.startFlow(
            usesLaunchAgent: true,
            launchAgentState: .enabled,
            isReady: { true },
            kickstart: { readyEvents.append("kickstart") },
            spawn: { readyEvents.append("spawn") },
            waitUntilListening: { _ in readyEvents.append("wait"); return true }
        )
        #expect(alreadyReady)
        #expect(readyEvents.isEmpty)

        var fallbackEvents: [String] = []
        let fellBack = try await LocalDaemon.startFlow(
            usesLaunchAgent: true,
            launchAgentState: .enabled,
            isReady: { false },
            kickstart: { fallbackEvents.append("kickstart") },
            spawn: { fallbackEvents.append("spawn") },
            waitUntilListening: { timeout in
                fallbackEvents.append("wait(\(timeout.components.seconds)s)")
                return timeout == .seconds(30)
            }
        )
        #expect(fellBack)
        #expect(fallbackEvents == ["kickstart", "wait(10s)", "spawn", "wait(30s)"])
    }

    @Test func fleetLaunchRunsConcurrentlyWhenOneHostIsOffline() async {
        let delays: [String: Int] = [
            "offline": 1200,
            "healthy-1": 100,
            "healthy-2": 100,
        ]
        final class TimingBox: @unchecked Sendable {
            var finishedAtMs: [String: Double] = [:]
        }
        let box = TimingBox()
        let t0 = ContinuousClock.now
        await AppModel.launchConcurrently(["offline", "healthy-1", "healthy-2"]) { name in
            let delay = delays[name] ?? 0
            try? await Task.sleep(for: .milliseconds(delay))
            let elapsed = ContinuousClock.now - t0
            box.finishedAtMs[name] = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        }
        #expect((box.finishedAtMs["healthy-1"] ?? .infinity) < 500)
        #expect((box.finishedAtMs["healthy-2"] ?? .infinity) < 500)
        #expect((box.finishedAtMs["offline"] ?? 0) >= 1100)
    }

    @Test func startupWaitsForConnectionInsteadOfTimingOut() async throws {
        let (model, connection, _, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        await model.runLocalStartupIfConnected()

        #expect(server.receivedCommands.isEmpty)
        #expect(model.environment == nil)
    }

    @Test func connectingAfterLaunchChecksEnvironmentAutomatically() async throws {
        let (model, connection, identity, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        let report = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "1.0.0"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true)
        )
        var daemonEnv = DaemonEnvironment(providerMode: .claudeSignIn, providerReady: true)
        daemonEnv.report = report

        connection.start()
        // Simulate a launch where the daemon hasn't finished syncing yet.
        await model.runLocalStartupIfConnected()
        #expect(model.environment == nil)

        server.start(identity: identity, daemonEnv: daemonEnv) { envelope in
            if envelope.name == SettingsCommands.CheckEnvironment.name {
                return .ok(try JSONEncoder().encode(daemonEnv))
            }
            if envelope.name == SettingsCommands.Get.name {
                return .ok(try JSONEncoder().encode(DaemonSettings()))
            }
            return .ok(Data("{}".utf8))
        }

        let deadline = ContinuousClock.now + .seconds(5)
        while model.environment == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.environment == report)
        #expect(model.providerMode == .claudeSignIn)
    }

    @Test func failedCheckEnvironmentFallsBackToConnectedLiveReport() async throws {
        let (model, connection, identity, server) = try Self.makeFakeDaemonApp()
        defer { connection.stop(); server.close() }

        let report = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .missing,
            provider: .notChosen
        )
        var daemonEnv = DaemonEnvironment(providerMode: .claudeSignIn, providerReady: false)
        daemonEnv.report = report

        server.start(identity: identity, daemonEnv: daemonEnv) { _ in
            .failure(CommandFailure(code: .failed, message: "Temporary failure"))
        }

        connection.start()
        try await connection.client.waitUntilConnected(timeout: .seconds(5))
        let deadline = ContinuousClock.now + .seconds(5)
        while connection.live.environment.report == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        await model.checkEnvironment()
        #expect(model.environment == report)
    }

    private enum FakeReply {
        case ok(Data)
        case failure(CommandFailure)
    }

    @MainActor
    private final class FakeDaemonServer {
        private let channel: LineChannel
        private let snapshotData: Data
        private var task: Task<Void, Never>?
        var receivedCommands: [String] = []

        init(channel: LineChannel, snapshotData: Data) {
            self.channel = channel
            self.snapshotData = snapshotData
        }

        func start(identity: DaemonIdentity, daemonEnv: DaemonEnvironment, handle: @escaping @MainActor (CommandEnvelope) throws -> FakeReply) {
            let channel = channel
            let snapshotData = snapshotData
            task = Task { [weak self] in
                for await line in channel.lines {
                    guard let message = try? ProtocolMessage.decode(line) else { continue }
                    switch message {
                    case .hello:
                        let welcome = try! Self.makeWelcome(daemon: identity)
                        try? channel.send(.welcome(welcome))
                        try? channel.send(.snapshotBegin(try! Self.makeHeader(seq: 1, size: Int64(snapshotData.count))))
                        try? channel.send(.snapshotChunk(try! Self.makeChunk(data: snapshotData)))
                        try? channel.send(.snapshotEnd(try! Self.makeHeader(seq: 1, size: Int64(snapshotData.count))))
                        var live = LiveState()
                        live.environment = daemonEnv
                        try? channel.send(.live(live))
                    case .command(let envelope):
                        self?.receivedCommands.append(envelope.name)
                        let reply = (try? handle(envelope)) ?? .failure(CommandFailure(code: .failed, message: "Handler failed"))
                        let result = try! Self.makeResult(id: envelope.id, reply: reply)
                        try? channel.send(.result(result))
                    default:
                        break
                    }
                }
            }
        }

        func close() {
            task?.cancel()
            channel.close()
        }

        private static func makeWelcome(daemon: DaemonIdentity) throws -> Welcome {
            struct Payload: Encodable { let daemon: DaemonIdentity; let protocolVersion: Int; let buildVersion: String }
            let data = try JSONEncoder().encode(Payload(daemon: daemon, protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion))
            return try JSONDecoder().decode(Welcome.self, from: data)
        }

        private static func makeHeader(seq: Int64, size: Int64) throws -> SnapshotHeader {
            struct Payload: Encodable { let seq: Int64; let size: Int64 }
            let data = try JSONEncoder().encode(Payload(seq: seq, size: size))
            return try JSONDecoder().decode(SnapshotHeader.self, from: data)
        }

        private static func makeChunk(data chunkData: Data) throws -> SnapshotChunk {
            struct Payload: Encodable { let data: Data }
            let data = try JSONEncoder().encode(Payload(data: chunkData))
            return try JSONDecoder().decode(SnapshotChunk.self, from: data)
        }

        private static func makeResult(id: UUID, reply: FakeReply) throws -> ResultEnvelope {
            struct Payload: Encodable { let id: UUID; let ok: Data?; let error: CommandFailure? }
            let payload: Payload
            switch reply {
            case .ok(let data): payload = Payload(id: id, ok: data, error: nil)
            case .failure(let error): payload = Payload(id: id, ok: nil, error: error)
            }
            return try JSONDecoder().decode(ResultEnvelope.self, from: JSONEncoder().encode(payload))
        }
    }

    private static func makeFakeDaemonApp() throws -> (AppModel, DaemonConnection, DaemonIdentity, FakeDaemonServer) {
        let root = FileManager.default.temporaryDirectory.appending(path: "startup-env-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let daemonID = UUID()
        let identity = DaemonIdentity(id: daemonID, name: "Test Mac")
        let replicaURL = root.appending(path: "replica.sqlite")
        let replica = try ReplicaDatabase(
            url: replicaURL,
            stateURL: root.appending(path: "state.json"),
            daemonID: daemonID
        )
        let snapshotURL = root.appending(path: "snapshot.sqlite")
        let snapshot = try ReplicaDatabase(
            url: snapshotURL,
            stateURL: root.appending(path: "snapshot.json"),
            daemonID: daemonID
        )
        try snapshot.close()
        let convert = Process()
        convert.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        convert.arguments = [snapshotURL.path, "PRAGMA journal_mode = DELETE;"]
        try convert.run()
        convert.waitUntilExit()
        #expect(convert.terminationStatus == 0)
        let snapshotData = try Data(contentsOf: snapshotURL)

        var fds: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        let clientChannel = LineChannel(readDescriptor: fds[0], writeDescriptor: fds[0], ownsDescriptors: true)
        let serverChannel = LineChannel(readDescriptor: fds[1], writeDescriptor: fds[1], ownsDescriptors: true)

        let client = DaemonClient(
            transport: .custom { clientChannel },
            replicasDirectory: root.appending(path: "replicas", directoryHint: .isDirectory),
            knownDaemon: identity
        )
        client.commandConnectTimeout = .milliseconds(50)
        let connection = DaemonConnection(client: client, replica: replica)
        let paths = AppPaths(root: root.appending(path: "app", directoryHint: .isDirectory))
        let model = AppModel(connection: connection, clientPaths: paths, daemonPaths: paths)
        let server = FakeDaemonServer(channel: serverChannel, snapshotData: snapshotData)
        return (model, connection, identity, server)
    }
}
