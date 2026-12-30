import Foundation
import GRDB
@testable import SaturnCore

final class TestBundleMarker {}

enum DaemonTestPaths {
    static func shortDirectory(_ prefix: String = "ed") -> URL {
        let url = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var saturndExecutable: URL {
        Bundle(for: TestBundleMarker.self).bundleURL.deletingLastPathComponent().appending(path: "saturnd")
    }
}

@MainActor
struct DaemonHarness {
    let repo: TestRepository
    let bin: URL
    let data: URL
    let clientRoot: URL
    let host: SaturnHost

    var paths: AppPaths { AppPaths(root: data) }

    static func make(
        mode: String = "workflow",
        retention: Int = ChangeLog.defaultRetention,
        launcher: any AgentProcessLauncher = InProcessAgentLauncher(),
        projectEnvironment: any ProjectEnvironmentStore = InMemoryProjectEnvironmentStore()
    ) async throws -> DaemonHarness {
        let repo = try await TestRepository.make()
        let bin = try FakeClaude.install()
        try mode.write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let data = DaemonTestPaths.shortDirectory()
        let options = hostOptions(bin: bin, retention: retention, launcher: launcher, projectEnvironment: projectEnvironment)
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
        return DaemonHarness(repo: repo, bin: bin, data: data, clientRoot: DaemonTestPaths.shortDirectory("ec"), host: host)
    }

    static func hostOptions(
        bin: URL,
        retention: Int = ChangeLog.defaultRetention,
        launcher: any AgentProcessLauncher = InProcessAgentLauncher(),
        projectEnvironment: any ProjectEnvironmentStore = InMemoryProjectEnvironmentStore()
    ) -> HostOptions {
        var environment = ProcessInfo.processInfo.environment
        environment["FAKE_DIR"] = bin.path
        environment["PATH"] = ToolLocator().searchPath
        return HostOptions(
            claudeExecutable: bin.appending(path: "claude"),
            launcher: launcher,
            processEnvironment: environment,
            changeRetention: retention,
            stopGracePeriod: .milliseconds(150),
            pollInterval: .milliseconds(20),
            livePublishInterval: .milliseconds(50),
            runsBackgroundLoops: false,
            providerMode: .claudeSignIn,
            skipsInitialEnvironmentCheck: true,
            remoteAccessShutdownGrace: .milliseconds(100),
            projectEnvironment: projectEnvironment
        )
    }

    func restarted() async throws -> DaemonHarness {
        await host.stop()
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: Self.hostOptions(bin: bin, projectEnvironment: self.host.projectEnvironment.store))
        return DaemonHarness(repo: repo, bin: bin, data: data, clientRoot: clientRoot, host: host)
    }

    func client(_ name: String = "a", knownDaemon: DaemonIdentity? = nil) -> DaemonClient {
        let client = DaemonClient(
            transport: .socket(paths.daemonSocket),
            replicasDirectory: clientRoot.appending(path: name, directoryHint: .isDirectory).appending(path: "replicas", directoryHint: .isDirectory),
            knownDaemon: knownDaemon
        )
        client.backoff = [.milliseconds(50)]
        return client
    }

    func connectedClient(_ name: String = "a") async throws -> DaemonClient {
        let client = client(name)
        client.start()
        try await client.waitUntilConnected()
        return client
    }

    func installLegacyWorkflows() async throws {
        try LegacyWorkflows.install(repository: repo.root)
        try await repo.git.run(["add", ".saturn"], in: repo.root)
        try await repo.git.run(["commit", "-m", "Add Saturn config"], in: repo.root)
    }

    func cleanUp() async {
        await host.stop()
        repo.delete()
        try? FileManager.default.removeItem(at: bin)
        try? FileManager.default.removeItem(at: data)
        try? FileManager.default.removeItem(at: clientRoot)
    }
}

extension DaemonClient {
    func read<T>(_ value: (Database) throws -> T) throws -> T? {
        try database?.writer.read(value)
    }
}

@MainActor
struct FleetTrio {
    static let memberDestination = "member-box"
    static let relayDestination = "relay-box"

    var home: DaemonHarness
    var member: DaemonHarness
    var relay: DaemonHarness
    let origin: URL
    var homeProject: Project

    static func make() async throws -> FleetTrio {
        let home = try await DaemonHarness.make(mode: "normal")
        let member = try await DaemonHarness.make(mode: "normal")
        let relay = try await DaemonHarness.make(mode: "normal")
        let origin = DaemonTestPaths.shortDirectory("eo").appending(path: "origin.git", directoryHint: .isDirectory)
        try await home.repo.git.run(["clone", "--bare", home.repo.root.path, origin.path], in: home.repo.root)
        for harness in [home, member, relay] {
            try await harness.repo.git.run(["remote", "add", "origin", origin.path], in: harness.repo.root)
            try await harness.repo.git.run(["fetch", "origin"], in: harness.repo.root)
            try await harness.repo.git.run(["branch", "--set-upstream-to=origin/main", "main"], in: harness.repo.root)
        }
        let homeProject = try await home.host.perform(ProjectCommands.Open(path: home.repo.root.path))
        var trio = FleetTrio(home: home, member: member, relay: relay, origin: origin, homeProject: homeProject)
        try await trio.link()
        return trio
    }

    var homeTransport: FleetBridge.Transport {
        let socket = member.paths.daemonSocket
        return { _ in .socket(socket) }
    }

    var memberTransport: FleetBridge.Transport {
        let socket = relay.paths.daemonSocket
        return { _ in .socket(socket) }
    }

    var homeID: DaemonID { home.host.identity.id }
    var memberID: DaemonID { member.host.identity.id }
    var relayID: DaemonID { relay.host.identity.id }

    mutating func link() async throws {
        home.host.fleet.transport = homeTransport
        home.host.fleet.backoff = [.milliseconds(50)]
        member.host.fleet.transport = memberTransport
        member.host.fleet.backoff = [.milliseconds(50)]
        _ = try await home.host.perform(FleetCommands.Register(destination: Self.memberDestination))
        _ = try await member.host.perform(FleetCommands.Register(destination: Self.relayDestination))
        try await waitUntilLinked()
    }

    func waitUntilLinked() async throws {
        let (home, member, relay) = (home.host, member.host, relay.host)
        try await waitUntil(timeout: .seconds(20)) {
            home.fleet.connectedIdentities.contains { $0.id == member.identity.id }
                && member.fleet.connectedIdentities.contains { $0.id == relay.identity.id }
                && (member.server?.peers ?? []).contains { $0.id == home.identity.id }
                && (relay.server?.peers ?? []).contains { $0.id == member.identity.id }
        }
    }

    mutating func restartAll() async throws {
        home = try await home.restarted(fleetTransport: homeTransport)
        member = try await member.restarted(fleetTransport: memberTransport)
        relay = try await relay.restarted()
        try await waitUntilLinked()
    }

    func addMachine(_ harness: DaemonHarness, path: URL? = nil) async throws -> ProjectMachine {
        try await home.host.perform(ProjectMachineCommands.AddMachine(
            projectID: homeProject.id!, machine: .init(daemonID: harness.host.identity.id), path: (path ?? harness.repo.root).path
        )).machine
    }

    func commitOnOrigin(_ file: String, from harness: DaemonHarness) async throws -> String {
        let scratch = DaemonTestPaths.shortDirectory("es").appending(path: "clone", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch.deletingLastPathComponent()) }
        let git = harness.repo.git
        try await git.run(["clone", origin.path, scratch.path], in: harness.repo.root)
        try "\(file)\n".write(to: scratch.appending(path: file), atomically: true, encoding: .utf8)
        try await git.run(["add", file], in: scratch)
        try await git.run(["commit", "-m", "Add \(file)"], in: scratch)
        try await git.run(["push", "origin", "main"], in: scratch)
        return try await git.run(["rev-parse", "HEAD"], in: scratch).trimmed
    }

    func head(of harness: DaemonHarness) async throws -> String {
        try await harness.repo.git.run(["rev-parse", "main"], in: harness.repo.root).trimmed
    }

    func notes(on harness: DaemonHarness, projectId: Int64) throws -> [String] {
        let chat = try harness.host.database.ensureMainChat(projectId: projectId)
        return try harness.host.database.chatMessages(taskId: chat.id!).filter { $0.kind == .note }.map(\.text)
    }

    func cleanUp() async {
        await home.cleanUp()
        await member.cleanUp()
        await relay.cleanUp()
        try? FileManager.default.removeItem(at: origin.deletingLastPathComponent())
    }
}
