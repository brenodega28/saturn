import Foundation
import Synchronization
import Testing
@testable import SaturnCore

final class CapturingLauncher: AgentProcessLauncher {
    let inner = InProcessAgentLauncher()
    private let captured = Mutex<[[String: String]]>([])

    var environments: [[String: String]] { captured.withLock { $0 } }

    func launch(_ launch: ClaudeLaunch) throws -> (AgentProcessHandle, AsyncStream<ProcessOutput>) {
        let environment = launch.invocation.environment
        captured.withLock { $0.append(environment) }
        return try inner.launch(launch)
    }
}

@MainActor
@Suite(.serialized) struct EnvInjectionTests {
    static let name = "SATURN_TEST_SECRET"
    let value = "s3cr3t-\(UUID().uuidString.prefix(12))"
    let placeholder = "[redacted:\(Self.name)]"

    func makeHarness(launcher: any AgentProcessLauncher = InProcessAgentLauncher(), daemonEnvironment: [String: String] = [:]) async throws -> (DaemonHarness, Project, InMemoryProjectEnvironmentStore) {
        let repo = try await TestRepository.make()
        let bin = try FakeClaude.install()
        try "normal".write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let data = DaemonTestPaths.shortDirectory()
        let store = InMemoryProjectEnvironmentStore()
        var options = DaemonHarness.hostOptions(bin: bin, launcher: launcher, projectEnvironment: store)
        options.processEnvironment = (options.processEnvironment ?? [:]).merging(daemonEnvironment) { _, new in new }
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
        let h = DaemonHarness(repo: repo, bin: bin, data: data, clientRoot: DaemonTestPaths.shortDirectory("ec"), host: host)
        let project = try host.database.openProject(at: repo.root)
        try store.set(value, name: Self.name, projectId: project.id!)
        return (h, project, store)
    }

    func seen(_ file: URL) -> String? {
        try? String(contentsOf: file, encoding: .utf8)
    }

    func expectRedacted(_ text: String, _ label: String) {
        #expect(!text.contains(value), "\(label) leaked the value")
        #expect(text.contains(placeholder), "\(label) has no placeholder: \(text)")
    }

    @Test func theSetupScriptAndAChecksSeeTheVariableAndTheirOutputIsRedacted() async throws {
        let (h, project, _) = try await makeHarness()
        defer { Task { await h.cleanUp() } }
        let scratch = DaemonTestPaths.shortDirectory("env")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let setupFile = scratch.appending(path: "setup.txt")
        var settings = project.settings
        settings.setupScript = "printf '%s' \"$\(Self.name)\" > '\(setupFile.path)'; echo \"setup saw $\(Self.name)\"; exit 7"
        try h.host.database.updateSettings(settings, forProject: project.id!)
        let current = try #require(try h.host.database.project(id: project.id!))

        let builder = try #require(try await h.host.runtime.spawn(in: current, kind: .builder, count: 1, git: h.repo.git, name: "Envy").first)
        try await waitUntil(timeout: .seconds(20)) {
            guard let record = h.host.runtime.setupRecord(for: builder.agent) else { return false }
            return record.status != .running
        }
        let record = try #require(h.host.runtime.setupRecord(for: builder.agent))
        #expect(record.status == .failed && record.exitCode == 7)
        #expect(seen(setupFile) == value)
        expectRedacted(record.tail, "the setup tail")
        let log = try String(contentsOf: SetupRecord.logFile(in: try #require(h.host.runtime.setupLogDirectory(for: builder.agent))), encoding: .utf8)
        expectRedacted(log, "the setup log")

        let checkFile = scratch.appending(path: "check.txt")
        let check = CheckDefinition(name: "secret", kind: .test, command: "printf '%s' \"$\(Self.name)\" > '\(checkFile.path)'; echo \"check saw $\(Self.name)\"; exit 1")
        let results = await h.host.runtime.runChecks([check], for: builder.agent, in: h.repo.root, label: "env")
        let result = try #require(results.first)
        #expect(result.status == .failed)
        #expect(seen(checkFile) == value)
        expectRedacted(result.output, "the check output")
        expectRedacted(CheckReport(results: results).failureDetails(), "the check failureDetails")
        let checkLog = try String(contentsOf: URL(fileURLWithPath: try #require(result.logPath)), encoding: .utf8)
        expectRedacted(checkLog, "the check log")
    }

    @Test func anAppStartInstanceSeesTheVariableAndItsLogsAreRedacted() async throws {
        let (h, project, _) = try await makeHarness()
        defer { Task { await h.cleanUp() } }
        let scratch = DaemonTestPaths.shortDirectory("env")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let appFile = scratch.appending(path: "app.txt")
        let command = "printf '%s' \"$\(Self.name)\" > '\(appFile.path)'; echo \"app saw $\(Self.name)\"; sleep 30"
        _ = try await h.host.perform(AppCommands.Start(projectID: project.id!, name: "web", command: command))
        try await waitUntil(timeout: .seconds(20)) {
            (try? h.host.apps.logs(projectId: project.id!, name: "web"))?.contains { $0.text.hasPrefix("app saw") } == true
        }
        #expect(seen(appFile) == value)
        let logs = try await h.host.perform(AppCommands.Logs(projectID: project.id!, name: "web"))
        expectRedacted(logs.map(\.text).joined(separator: "\n"), "app.logs")
        let tool = AgentRunDriver.describe(try h.host.appLogs(projectId: project.id!, name: "web", limit: nil), name: "web")
        expectRedacted(tool, "the app_logs tool")
        _ = try await h.host.perform(AppCommands.Stop(projectID: project.id!, name: "web"))
    }

    @Test func theRunControlsStartOverTheSocketSeesTheVariableReadAtEachLaunch() async throws {
        let (h, project, store) = try await makeHarness()
        defer { Task { await h.cleanUp() } }
        let client = try await h.connectedClient()
        defer { client.stop() }
        let scratch = DaemonTestPaths.shortDirectory("env")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let appFile = scratch.appending(path: "run.txt")
        let command = "printf '%s' \"$\(Self.name)\" > '\(appFile.path)'; echo \"run saw $\(Self.name)\"; sleep 30"
        let start = AppCommands.Start(projectID: project.id!, name: "main", command: command, directory: h.repo.root.path, port: 4123)

        let started = try await client.send(start)
        #expect(started.directory == h.repo.root.path)
        try await waitUntil(timeout: .seconds(20)) { seen(appFile) == value }
        let logs = try await client.send(AppCommands.Logs(projectID: project.id!, name: "main"))
        #expect(!logs.isEmpty)
        #expect(!logs.contains { $0.text.contains(value) })
        _ = try await client.send(AppCommands.Stop(projectID: project.id!, name: "main"))

        let rotated = "r0tated-\(UUID().uuidString.prefix(12))"
        try store.set(rotated, name: Self.name, projectId: project.id!)
        try? FileManager.default.removeItem(at: appFile)
        _ = try await client.send(start)
        try await waitUntil(timeout: .seconds(20)) { seen(appFile) == rotated }
        try await waitUntil(timeout: .seconds(20)) {
            (try? h.host.apps.logs(projectId: project.id!, name: "main"))?.contains { $0.text.hasPrefix("run saw") } == true
        }
        let rotatedLogs = try await client.send(AppCommands.Logs(projectID: project.id!, name: "main")).map(\.text).joined(separator: "\n")
        #expect(!rotatedLogs.contains(rotated))
        _ = try await client.send(AppCommands.Stop(projectID: project.id!, name: "main"))
    }

    @Test func theCommandersStartAppToolSeesTheVariable() async throws {
        let (h, project, _) = try await makeHarness()
        defer { Task { await h.cleanUp() } }
        let scratch = DaemonTestPaths.shortDirectory("env")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let appFile = scratch.appending(path: "tool.txt")
        let tools = AppToolsTests()
        let (commander, _) = try await tools.commander(h, runCommand: "printf '%s' \"$\(Self.name)\" > '\(appFile.path)'; sleep 30")
        let request = try await tools.ask(h, tools.start("web"), from: commander)
        try await tools.answer(h, request, .allow, then: "The user allowed it. “web” is", to: commander.id!)
        try await waitUntil(timeout: .seconds(20)) { seen(appFile) == value }
        #expect(!tools.sent(h, to: commander.id!).contains { $0.contains(value) })
        _ = try await h.host.stopApp(projectId: project.id!, name: "web")
    }

    @Test func anAppThatFailsShowsARedactedError() async throws {
        let manager = AppInstanceManager(environment: ProcessInfo.processInfo.environment, killGracePeriod: .milliseconds(100))
        manager.projectEnvironment = InMemoryProjectEnvironmentStore([7: [Self.name: value]])
        let directory = DaemonTestPaths.shortDirectory("env")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await manager.start(projectId: 7, name: "bad", command: "echo \"boom $\(Self.name)\" >&2; exit 3", directory: directory, branch: "main", port: nil)
        try await waitUntil(timeout: .seconds(20)) { manager.instance(projectId: 7, name: "bad")?.isActive == false }
        let logs = try manager.logs(projectId: 7, name: "bad").map(\.text).joined(separator: "\n")
        expectRedacted(logs, "the failed app's logs")
        #expect(manager.instance(projectId: 7, name: "bad")?.error?.contains(value) != true)
    }

    @Test func agentsNeverGetTheVariablesEvenWhenSaturndHasThem() async throws {
        let launcher = CapturingLauncher()
        let (h, project, _) = try await makeHarness(launcher: launcher, daemonEnvironment: [Self.name: value])
        defer { Task { await h.cleanUp() } }

        let builder = try #require(try await h.host.runtime.spawn(in: project, kind: .builder, count: 1, git: h.repo.git, name: "Isolated", task: "Say hi").first)
        try await waitUntil(timeout: .seconds(20)) { !launcher.environments.isEmpty }
        let environment = try h.host.runtime.launchEnvironment(for: builder.agent)
        for captured in launcher.environments + [environment] {
            #expect(captured[Self.name] == nil)
            #expect(!captured.values.contains { $0.contains(value) })
        }
        #expect(h.host.runtime.setupEnvironment(projectId: project.id!)[Self.name] == value)
    }
}
