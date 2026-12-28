import CryptoKit
import Darwin
import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct DataResetTests {
    @Test func resetStopsAgentsDeletesTheDataRootAndLeavesTheRepoAlone() async throws {
        let setup = try await ResetSetup.make()
        var stopped = false
        setup.host.onStop = { stopped = true }
        let client = try await setup.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        defer { connection.stop() }

        let project = try await connection.send(ProjectCommands.Open(path: setup.repo.root.path))
        let chat = try await connection.send(ChatCommands.MainChat(projectID: try #require(project.id)))
        let chatID = try #require(chat.id)
        try await connection.send(ChatCommands.Send(chatID: chatID, text: "Hello"))
        try await waitUntil(timeout: .seconds(20)) { !setup.agentPIDs().isEmpty }
        let owner = try #require(try setup.host.database.chatOwner(taskId: chatID))
        try await waitUntil(timeout: .seconds(20)) { setup.host.runtime.session(for: owner)?.agent.status == .idle }
        let session = try #require(setup.host.runtime.session(for: owner))
        try await waitUntil(timeout: .seconds(20)) { session.isLiveIdle }
        let pid = try #require(session.agent.processID)
        #expect(kill(pid, 0) == 0)
        let pids = setup.agentPIDs()
        #expect(FileManager.default.fileExists(atPath: setup.paths.database.path))
        let repoBefore = try fileHashes(under: setup.repo.root)

        let reply = try await client.send(SettingsCommands.ResetAllData(confirm: "RESET"))
        #expect(reply == .init(ok: true))
        try await waitUntil(timeout: .seconds(5)) { stopped }

        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.data.path) == [])
        #expect(try setup.secrets.read(.anthropicAPIKey) == nil)
        #expect(try setup.otherSecrets.read(.anthropicAPIKey) == "sk-ant-other")
        try await waitUntil(timeout: .seconds(5)) { pids.allSatisfy { kill($0, 0) != 0 } }
        #expect(try fileHashes(under: setup.repo.root) == repoBefore)
        let branches = try await setup.repo.branches()
        #expect(branches.contains("crew/builder/seeded"))

        let fresh = try await SaturnHost.start(paths: setup.paths, secrets: InMemorySecretStore(), options: setup.options)
        let counts = try await fresh.database.writer.read { db in
            (try Project.fetchAll(db).filter { !$0.isGlobal }.count, try Chat.fetchCount(db))
        }
        await fresh.stop()
        #expect(counts.0 == 0)
        #expect(counts.1 == 0)
        await setup.cleanUp()
    }

    @Test func aWrongOrMissingConfirmDeletesNothing() async throws {
        let setup = try await ResetSetup.make()
        let client = try await setup.connectedClient()
        defer { client.stop() }
        let before = try FileManager.default.contentsOfDirectory(atPath: setup.data.path).sorted()

        for confirm in ["", "reset", "RESET ", "yes"] {
            await #expect(throws: CommandFailure.self) { _ = try await client.send(SettingsCommands.ResetAllData(confirm: confirm)) }
        }
        await #expect(throws: CommandFailure.self) { _ = try await client.send(MissingConfirm()) }

        try await Task.sleep(for: .milliseconds(300))
        #expect(!setup.host.isStopped)
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.data.path).sorted() == before)
        #expect(try setup.secrets.read(.anthropicAPIKey) == "sk-ant-saturn")
        let status = try await client.send(SettingsCommands.Status())
        #expect(status.dataDirectory == setup.data.path)
        await setup.cleanUp()
    }

    @Test func theGuardRejectsTheFilesystemRootHomeAndShallowPaths() {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        for root in ["/", "/tmp", "/Users/", "/private/../", home.path, home.path + "/", home.path + "/./"] {
            #expect(throws: DataResetError.self, "\(root)") { try DataReset.refuseDangerous(URL(fileURLWithPath: root)) }
        }
        #expect(throws: Never.self) { try DataReset.refuseDangerous(home.appending(path: "Library/Application Support/Saturn")) }
    }

    @Test func performRefusesAHomeRootAndDeletesNothing() throws {
        let fakeHome = DaemonTestPaths.shortDirectory("rh")
        defer { try? FileManager.default.removeItem(at: fakeHome) }
        let canary = fakeHome.appending(path: "canary.txt")
        try "alive".write(to: canary, atomically: true, encoding: .utf8)
        let linkedHome = DaemonTestPaths.shortDirectory("rl").appending(path: "home")
        defer { try? FileManager.default.removeItem(at: linkedHome.deletingLastPathComponent()) }
        try FileManager.default.createSymbolicLink(at: linkedHome, withDestinationURL: fakeHome)
        let secrets = InMemorySecretStore([.anthropicAPIKey: "sk-ant-kept"])

        for root in [fakeHome, linkedHome] {
            #expect(throws: DataResetError.self) {
                try DataReset.perform(paths: AppPaths(root: root), secrets: secrets, keeping: [], home: fakeHome)
            }
        }
        #expect(FileManager.default.fileExists(atPath: canary.path))
        #expect(try secrets.read(.anthropicAPIKey) == "sk-ant-kept")
    }

    @Test func symlinksAreRemovedWithoutTouchingTheirTargets() throws {
        let root = DaemonTestPaths.shortDirectory("rs")
        let outside = DaemonTestPaths.shortDirectory("ro")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try "keep".write(to: outside.appending(path: "precious.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "linked"), withDestinationURL: outside)
        let nested = root.appending(path: "agents/1", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: nested.appending(path: "worktree"), withDestinationURL: outside)
        try "log".write(to: root.appending(path: "saturnd.log"), atomically: true, encoding: .utf8)
        let kept = root.appending(path: "saturnd.sock")
        try "".write(to: kept, atomically: true, encoding: .utf8)

        try DataReset.perform(paths: AppPaths(root: root), secrets: InMemorySecretStore(), keeping: [kept])

        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["saturnd.sock"])
        #expect(try String(contentsOf: outside.appending(path: "precious.txt"), encoding: .utf8) == "keep")
    }

    private struct MissingConfirm: DaemonCommand {
        static let name = SettingsCommands.ResetAllData.name
    }
}

@MainActor
private struct ResetSetup {
    let repo: TestRepository
    let bin: URL
    let data: URL
    let clientRoot: URL
    let secrets: InMemorySecretStore
    let otherSecrets: InMemorySecretStore
    let options: HostOptions
    let host: SaturnHost

    var paths: AppPaths { AppPaths(root: data) }

    static func make() async throws -> ResetSetup {
        let repo = try await TestRepository.make()
        let saturn = repo.root.appending(path: ".saturn", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: saturn, withIntermediateDirectories: true)
        try "name: seeded\n".write(to: saturn.appending(path: "project.yml"), atomically: true, encoding: .utf8)
        try await repo.git.run(["add", ".saturn"], in: repo.root)
        try await repo.git.run(["commit", "-m", "Add Saturn config"], in: repo.root)
        try await repo.git.run(["branch", "crew/builder/seeded"], in: repo.root)
        let bin = try FakeClaude.install()
        try "persistent".write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let data = DaemonTestPaths.shortDirectory("dr")
        let secrets = InMemorySecretStore([.anthropicAPIKey: "sk-ant-saturn"])
        let options = DaemonHarness.hostOptions(bin: bin)
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: secrets, options: options)
        return ResetSetup(
            repo: repo, bin: bin, data: data, clientRoot: DaemonTestPaths.shortDirectory("dc"), secrets: secrets,
            otherSecrets: InMemorySecretStore([.anthropicAPIKey: "sk-ant-other"]), options: options, host: host
        )
    }

    func connectedClient() async throws -> DaemonClient {
        let client = DaemonClient(transport: .socket(paths.daemonSocket), replicasDirectory: clientRoot.appending(path: "replicas", directoryHint: .isDirectory))
        client.backoff = [.milliseconds(50)]
        client.start()
        try await client.waitUntilConnected()
        return client
    }

    func agentPIDs() -> [Int32] {
        ((try? String(contentsOf: bin.appending(path: "pids.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").compactMap { Int32($0) }
    }

    func cleanUp() async {
        await host.stop()
        for pid in agentPIDs() { kill(pid, SIGKILL) }
        repo.delete()
        try? FileManager.default.removeItem(at: bin)
        try? FileManager.default.removeItem(at: data)
        try? FileManager.default.removeItem(at: clientRoot)
    }
}

private func fileHashes(under root: URL) throws -> [String: String] {
    var hashes: [String: String] = [:]
    let base = root.resolvingSymlinksInPath().path
    guard let enumerator = FileManager.default.enumerator(at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]) else { return hashes }
    for case let url as URL in enumerator where (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        hashes[String(url.path.dropFirst(base.count))] = digest.map { String(format: "%02x", $0) }.joined()
    }
    return hashes
}
