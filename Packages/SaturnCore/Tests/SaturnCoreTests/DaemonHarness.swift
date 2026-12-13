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
        launcher: any AgentProcessLauncher = InProcessAgentLauncher()
    ) async throws -> DaemonHarness {
        let repo = try await TestRepository.make()
        let bin = try FakeClaude.install()
        try mode.write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let data = DaemonTestPaths.shortDirectory()
        let options = hostOptions(bin: bin, retention: retention, launcher: launcher)
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
        return DaemonHarness(repo: repo, bin: bin, data: data, clientRoot: DaemonTestPaths.shortDirectory("ec"), host: host)
    }

    static func hostOptions(
        bin: URL,
        retention: Int = ChangeLog.defaultRetention,
        launcher: any AgentProcessLauncher = InProcessAgentLauncher()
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
            remoteAccessShutdownGrace: .milliseconds(100)
        )
    }

    func restarted() async throws -> DaemonHarness {
        await host.stop()
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: Self.hostOptions(bin: bin))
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
