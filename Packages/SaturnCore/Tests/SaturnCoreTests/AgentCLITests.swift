import Foundation
import Testing
@testable import SaturnCore

@Suite struct AgentCLIVersionTests {
    @Test func readsRealVersionOutput() {
        #expect(AgentCLIVersion.display(in: "2.1.345 (Claude Code)\n") == "2.1.345")
        #expect(AgentCLIVersion.display(in: "1.6.6\n") == "1.6.6")
        #expect(AgentCLIVersion.display(in: "v1.6.6") == "1.6.6")
        #expect(AgentCLIVersion.display(in: "agy version v1.7.0-rc.2 (darwin/arm64)") == "1.7.0-rc.2")
        #expect(AgentCLIVersion.display(in: "2.0.0-beta.3 (Claude Code)") == "2.0.0-beta.3")
        #expect(AgentCLIVersion.display(in: "claude 1.0.128-rc.1+build.5") == "1.0.128-rc.1")
        #expect(AgentCLIVersion.display(in: "command not found") == nil)
        #expect(AgentCLIVersion.display(in: "") == nil)
    }

    @Test func comparesLikeSemver() throws {
        func version(_ text: String) throws -> AgentCLIVersion { try #require(AgentCLIVersion(text)) }
        #expect(try version("2.1.345 (Claude Code)") < version("2.1.358"))
        #expect(try version("2.1.10") > version("2.1.9"))
        #expect(try version("v1.10.0") > version("1.9.99"))
        #expect(try version("1.2") == version("1.2.0"))
        #expect(try version("1.0.0-beta") < version("1.0.0"))
        #expect(try version("1.0.0-alpha") < version("1.0.0-alpha.1"))
        #expect(try version("1.0.0-alpha.1") < version("1.0.0-alpha.beta"))
        #expect(try version("1.0.0-beta.2") < version("1.0.0-beta.11"))
        #expect(try version("1.0.0-rc.1") < version("1.0.1-alpha"))
        #expect(try !(version("2.1.358") < version("2.1.358 (Claude Code)")))
    }

    @Test func updateAvailableOnlyWhenLatestIsNewer() {
        func available(_ installed: String?, _ latest: String?) -> Bool {
            var agent = AgentCLI(provider: .claude, installedVersion: installed, latestVersion: latest)
            agent.recomputeUpdateAvailable()
            return agent.updateAvailable
        }
        #expect(available("2.1.345", "2.1.358"))
        #expect(!available("2.1.358", "2.1.358"))
        #expect(!available("2.2.0", "2.1.358"))
        #expect(available("2.2.0-beta.1", "2.2.0"))
        #expect(!available("1.6.6", nil))
        #expect(!available(nil, "1.6.6"))
    }

    @Test func encodesTheFrozenJSONShape() throws {
        let agent = AgentCLI(
            provider: .claude, installedVersion: "2.1.345", latestVersion: "2.1.358", updateAvailable: true,
            state: .failed, error: "boom", checkedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let data = try CommandCoding.encoder.encode(agent)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["provider", "name", "installedVersion", "latestVersion", "updateAvailable", "state", "error", "checkedAt"])
        #expect(object["provider"] as? String == "claude")
        #expect(object["name"] as? String == "Claude Code")
        #expect(object["state"] as? String == "failed")
        #expect(object["updateAvailable"] as? Bool == true)
        #expect(object["checkedAt"] as? String == "2027-01-15T08:00:00Z")
        let bare = try JSONSerialization.jsonObject(with: try CommandCoding.encoder.encode(AgentCLI(provider: .antigravity))) as? [String: Any]
        #expect(bare?["name"] as? String == "Antigravity")
        #expect(bare?["provider"] as? String == "antigravity")
        #expect(bare?["state"] as? String == "idle")
        #expect(bare?["latestVersion"] == nil)
    }

    @Test func eventUsesTheAgentCLIsKey() throws {
        let data = try ProtocolMessage.encode(.event(.agentCLIs(agents: [AgentCLI(provider: .claude, installedVersion: "2.1.345")])))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains(#""agentCLIs":{"agents":[{"#))
        guard case .event(.agentCLIs(let agents)) = try ProtocolMessage.decode(data) else {
            Issue.record("expected an agentCLIs event")
            return
        }
        #expect(agents.first?.installedVersion == "2.1.345")
    }

    @Test func commandNamesAreFrozen() {
        #expect(AgentCLICommands.List.name == "agentCLIs.list")
        #expect(AgentCLICommands.Check.name == "agentCLIs.check")
        #expect(AgentCLICommands.Update.name == "agentCLIs.update")
    }

    @Test func releaseFeedReadsClaudeChannelAndManifest() {
        #expect(AgentCLIReleaseFeed.claudeChannel(settings: nil) == "latest")
        #expect(AgentCLIReleaseFeed.claudeChannel(settings: Data(#"{"autoUpdatesChannel":"stable"}"#.utf8)) == "stable")
        #expect(AgentCLIReleaseFeed.claudeChannel(settings: Data(#"{"autoUpdatesChannel":"latest"}"#.utf8)) == "latest")
        #expect(AgentCLIReleaseFeed.claudeChannel(settings: Data("not json".utf8)) == "latest")
        #expect(AgentCLIReleaseFeed.version(fromManifest: Data("2.1.358\n".utf8)) == "2.1.358")
        #expect(AgentCLIReleaseFeed.version(fromManifest: Data("<html><body>1.2.3</body></html>".utf8)) == nil)
        #expect(AgentCLIReleaseFeed.version(fromManifest: Data("Not Found".utf8)) == nil)
    }

    @Test func outputTailIsReadable() {
        let output = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n\u{1B}[31mError: disk full\u{1B}[0m\n\n"
        let tail = AgentCLIService.outputTail(output)
        #expect(tail.hasSuffix("line 19\nline 20\nError: disk full"))
        #expect(!tail.contains("line 14"))
        #expect(AgentCLIService.outputTail(String(repeating: "x", count: 2000)).count == AgentCLIService.outputTailLength + 1)
        #expect(AgentCLIService.describe(.seconds(600)) == "10 minutes")
        #expect(AgentCLIService.describe(.seconds(1)) == "1 second")
    }
}

@Suite struct AgentCLIServiceTests {
    struct Setup {
        let claude: FakeAgentCLI
        let agy: FakeAgentCLI
        let latest: StubLatestVersions
        let clock: AgentCLIClock
        let events: AgentCLIEventLog
        let service: AgentCLIService

        var installs: [AgentCLIInstall] { [agy.install, claude.install] }

        func cleanUp() { claude.delete() }
    }

    static func setup(updateTimeout: Duration = .seconds(10), claudeUpdate: FakeAgentCLI.UpdateBehavior = .bump) throws -> Setup {
        let claude = try FakeAgentCLI.make(.claude, version: "2.1.345", next: "2.1.358", update: claudeUpdate)
        let agy = try FakeAgentCLI.make(.antigravity, version: "1.6.6", next: "1.7.0", in: claude.directory)
        let latest = StubLatestVersions([.claude: "2.1.358"])
        let clock = AgentCLIClock()
        let events = AgentCLIEventLog()
        let service = AgentCLIService(
            latest: latest, environment: ProcessInfo.processInfo.environment, updateTimeout: updateTimeout,
            now: { clock.now }, onChange: { events.record($0) }
        )
        return Setup(claude: claude, agy: agy, latest: latest, clock: clock, events: events, service: service)
    }

    @Test func checkReadsInstalledAndLatestVersions() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        let agents = await setup.service.check(setup.installs)
        #expect(agents.map(\.provider) == [.claude, .antigravity])
        let claude = try #require(agents.first)
        #expect(claude.name == "Claude Code")
        #expect(claude.installedVersion == "2.1.345")
        #expect(claude.latestVersion == "2.1.358")
        #expect(claude.updateAvailable)
        #expect(claude.state == .idle)
        #expect(claude.checkedAt == setup.clock.now)
        let agy = try #require(agents.last)
        #expect(agy.installedVersion == "1.6.6")
        #expect(agy.latestVersion == nil)
        #expect(!agy.updateAvailable)
        #expect(setup.events.states(of: .claude) == [.checking, .idle])
    }

    @Test func listServesTheCacheAndRefreshesItInTheBackgroundAfterSixHours() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        let first = await setup.service.list(setup.installs)
        #expect(first.allSatisfy { $0.state == .checking })
        try await untilTrue { await setup.service.agents.allSatisfy { $0.state == .idle } }
        #expect(await setup.service.agents.first?.installedVersion == "2.1.345")
        let calls = setup.latest.calls

        setup.clock.advance(by: 5 * 3600)
        try setup.claude.setVersion("2.1.350")
        let cached = await setup.service.list(setup.installs)
        #expect(cached.first?.installedVersion == "2.1.345")
        #expect(cached.first?.state == .idle)
        #expect(setup.latest.calls == calls)

        setup.clock.advance(by: 3600)
        let stale = await setup.service.list(setup.installs)
        #expect(stale.first?.installedVersion == "2.1.345")
        #expect(stale.first?.state == .checking)
        try await untilTrue { await setup.service.agents.first?.installedVersion == "2.1.350" }
        #expect(await setup.service.agents.first?.state == .idle)
        #expect(setup.latest.calls > calls)
    }

    @Test func listOnlyKeepsProvidersItIsGiven() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        _ = await setup.service.check(setup.installs)
        #expect(await setup.service.list([setup.claude.install]).map(\.provider) == [.claude])
        #expect(await setup.service.list([]).isEmpty)
    }

    @Test func updateRunsTheCLIsOwnUpdateAndRereadsTheVersion() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        _ = await setup.service.check(setup.installs)
        let agent = try await setup.service.update("claude", installs: setup.installs)
        #expect(agent.state == .idle)
        #expect(agent.installedVersion == "2.1.358")
        #expect(!agent.updateAvailable)
        #expect(agent.error == nil)
        #expect(setup.events.states(of: .claude) == [.checking, .idle, .updating, .idle])
        let agy = try await setup.service.update("antigravity", installs: setup.installs)
        #expect(agy.installedVersion == "1.7.0")
    }

    @Test func failedUpdateReportsTheOutputTail() async throws {
        let setup = try Self.setup(claudeUpdate: .fail)
        defer { setup.cleanUp() }
        _ = await setup.service.check(setup.installs)
        let agent = try await setup.service.update("claude", installs: setup.installs)
        #expect(agent.state == .failed)
        #expect(agent.installedVersion == "2.1.345")
        #expect(agent.updateAvailable)
        let error = try #require(agent.error)
        #expect(error.hasPrefix("claude update failed with exit code 3: "))
        #expect(error.contains("Error: couldn't reach the update server"))
        #expect(!error.contains("\u{1B}"))
        #expect(setup.events.states(of: .claude).suffix(2) == [.updating, .failed])
        let rechecked = await setup.service.check(setup.installs)
        #expect(rechecked.first?.state == .idle)
        #expect(rechecked.first?.error == nil)
    }

    @Test func hungUpdateIsStoppedAtTheTimeout() async throws {
        let setup = try Self.setup(updateTimeout: .seconds(1), claudeUpdate: .hang)
        defer { setup.cleanUp() }
        let started = ContinuousClock.now
        let agent = try await setup.service.update("claude", installs: setup.installs)
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(agent.state == .failed)
        #expect(agent.error == "claude update didn’t finish within 1 second and was stopped.")
        #expect(agent.installedVersion == "2.1.345")
    }

    @Test func secondUpdateWhileOneRunsIsRefused() async throws {
        let setup = try Self.setup(claudeUpdate: .slowBump)
        defer { setup.cleanUp() }
        let service = setup.service
        let installs = setup.installs
        let first = Task { try await service.update("claude", installs: installs) }
        try await untilTrue { await service.agents.first?.state == .updating }
        await #expect(throws: CommandFailure(code: .failed, message: "Claude Code is already updating. Wait for that update to finish.")) {
            try await service.update("claude", installs: installs)
        }
        let finished = try await first.value
        #expect(finished.installedVersion == "2.1.358")
        #expect(finished.state == .idle)
    }

    @Test func unknownOrMissingProvidersAreRefused() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        await #expect(throws: CommandFailure(code: .invalidArguments, message: "Saturn doesn’t know an agent CLI called “codex”. Use claude or antigravity.")) {
            try await setup.service.update("codex", installs: setup.installs)
        }
        await #expect(throws: CommandFailure(code: .notFound, message: "Antigravity isn’t installed and signed in on this machine, so Saturn can’t update it.")) {
            try await setup.service.update("antigravity", installs: [setup.claude.install])
        }
        #expect(try String(contentsOf: setup.agy.directory.appending(path: "agy.version"), encoding: .utf8) == "1.6.6")
    }

    @Test func unreadableVersionMarksTheCLIFailed() async throws {
        let setup = try Self.setup()
        defer { setup.cleanUp() }
        try setup.claude.setVersion("garbage")
        let agents = await setup.service.check(setup.installs)
        #expect(agents.first?.state == .failed)
        #expect(agents.first?.installedVersion == nil)
        #expect(agents.first?.error?.hasPrefix("Couldn’t read the Claude Code version: garbage (Claude Code)") == true)
    }
}

@Suite(.serialized) @MainActor struct AgentCLIDaemonTests {
    static func harness(claudeUpdate: FakeAgentCLI.UpdateBehavior = .bump) async throws -> (DaemonHarness, FakeAgentCLI, StubLatestVersions) {
        let harness = try await DaemonHarness.make()
        let claude = try FakeAgentCLI.make(.claude, version: "2.1.345", next: "2.1.358", update: claudeUpdate, in: harness.bin.appending(path: "cli"))
        let agy = try FakeAgentCLI.make(.antigravity, version: "1.6.6", next: "1.7.0", in: claude.directory)
        harness.host.runtime.claudeExecutable = claude.executable
        harness.host.runtime.agyExecutable = agy.executable
        harness.host.runtime.isAntigravityAccountReady = true
        let latest = StubLatestVersions([.claude: "2.1.358", .antigravity: "1.7.0"])
        harness.host.agentCLIs = harness.host.makeAgentCLIService(latest: latest, updateTimeout: .seconds(60))
        return (harness, claude, latest)
    }

    @Test func clientListsChecksAndUpdatesAgentCLIs() async throws {
        let (harness, _, _) = try await Self.harness()
        let client = try await harness.connectedClient()
        defer { client.stop() }
        var events: [[AgentCLI]] = []
        client.onEvent = { event in
            if case .agentCLIs(let agents) = event { events.append(agents) }
        }

        let listed = try await client.send(AgentCLICommands.List())
        #expect(listed.agents.map(\.provider) == [.claude, .antigravity])
        #expect(listed.agents.allSatisfy { $0.state == .checking })

        let checked = try await client.send(AgentCLICommands.Check())
        #expect(checked.agents.compactMap(\.error) == [])
        #expect(checked.agents.map(\.installedVersion) == ["2.1.345", "1.6.6"])
        #expect(checked.agents.map(\.updateAvailable) == [true, true])
        #expect(checked.agents.allSatisfy { $0.state == .idle && $0.checkedAt != nil })

        let updated = try await client.send(AgentCLICommands.Update(provider: .antigravity))
        #expect(updated.agent.provider == .antigravity)
        #expect(updated.agent.installedVersion == "1.7.0")
        #expect(updated.agent.error == nil)
        #expect(updated.agent.state == .idle)
        #expect(!updated.agent.updateAvailable)

        try await waitUntil { events.contains { $0.last?.state == .updating } && events.last?.last?.installedVersion == "1.7.0" }
        let agyStates = events.compactMap { $0.last?.state }
        #expect(agyStates.suffix(2) == [.updating, .idle])

        let cached = try await client.send(AgentCLICommands.List())
        #expect(cached.agents.map(\.installedVersion) == ["2.1.345", "1.7.0"])
        #expect(cached.agents.allSatisfy { $0.state == .idle })

        do {
            _ = try await client.send(AgentCLICommands.Update(provider: "codex"))
            Issue.record("expected an unknown provider to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.code == .invalidArguments)
            #expect(failure.message.contains("codex"))
        }
        client.stop()
        await harness.cleanUp()
    }

    @Test func clientRefusesASecondUpdateWhileOneRuns() async throws {
        let (harness, _, _) = try await Self.harness(claudeUpdate: .slowBump)
        let client = try await harness.connectedClient()
        defer { client.stop() }
        let first = Task { try await client.send(AgentCLICommands.Update(provider: .claude)) }
        let service = harness.host.agentCLIs
        try await untilTrue { await service.agents.first?.state == .updating }
        do {
            _ = try await client.send(AgentCLICommands.Update(provider: .claude))
            Issue.record("expected the second update to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.message == "Claude Code is already updating. Wait for that update to finish.")
        }
        let result = try await first.value
        #expect(result.agent.installedVersion == "2.1.358")
        #expect(result.agent.state == .idle)
        client.stop()
        await harness.cleanUp()
    }

    @Test func onlySignedInProvidersSaturnUsesAreListed() async throws {
        let (harness, _, _) = try await Self.harness()
        let client = try await harness.connectedClient()
        defer { client.stop() }
        harness.host.runtime.isAntigravityAccountReady = false
        #expect(try await client.send(AgentCLICommands.Check()).agents.map(\.provider) == [.claude])
        do {
            _ = try await client.send(AgentCLICommands.Update(provider: .antigravity))
            Issue.record("expected a signed-out provider to be refused")
        } catch let failure as CommandFailure {
            #expect(failure.code == .notFound)
        }
        harness.host.runtime.isAntigravityAccountReady = true
        harness.host.runtime.providerMode = nil
        #expect(try await client.send(AgentCLICommands.Check()).agents.map(\.provider) == [.antigravity])
        harness.host.runtime.agyExecutable = nil
        #expect(try await client.send(AgentCLICommands.List()).agents.isEmpty)
        client.stop()
        await harness.cleanUp()
    }
}

@Suite struct AgentCLIProcessTests {
    static func script(_ body: String) throws -> URL {
        let directory = DaemonTestPaths.shortDirectory("ap")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "run")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func capturesOutputErrorAndExitCode() async throws {
        let url = try Self.script("echo out; echo err >&2; exit 4")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let result = try await AgentCLIProcess.run(url, [], environment: [:], timeout: .seconds(10))
        #expect(result.exitCode == 4)
        #expect(result.standardOutput == "out\n")
        #expect(result.standardError == "err\n")
    }

    @Test func aBackgroundChildHoldingThePipeDoesNotBlockTheResult() async throws {
        let url = try Self.script("sleep 30 &\necho 1.6.6")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let started = ContinuousClock.now
        let result = try await AgentCLIProcess.run(url, [], environment: [:], timeout: .seconds(20))
        #expect(result.exitCode == 0)
        #expect(result.standardOutput == "1.6.6\n")
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func aMissingExecutableCannotLaunch() async {
        await #expect(throws: AntigravityUsageError.self) {
            try await AgentCLIProcess.run(URL(filePath: "/nonexistent/agy"), [], environment: [:], timeout: .seconds(5))
        }
    }
}
