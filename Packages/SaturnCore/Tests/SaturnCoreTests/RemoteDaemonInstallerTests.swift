import Foundation
import Testing
@testable import SaturnCore

struct RemoteDaemonInstallerTests {
    let installer = RemoteDaemonInstaller(client: SSHClient(destination: "me@server"), helperDirectory: DaemonTestPaths.saturndExecutable.deletingLastPathComponent())

    func state(_ version: DaemonVersion?, hash: String? = nil, loaded: Bool = true) -> RemoteDaemonState {
        RemoteDaemonState(uid: 501, home: "/Users/me", architecture: "arm64", hasGUISession: true, installed: version, binaryHash: hash, isLoaded: loaded, isListening: loaded)
    }

    @Test func parsesTheProbeOutput() throws {
        let output = """
            uid=501
            home=/Users/me
            arch=arm64
            gui=1
            loaded=0
            version={"buildVersion":"1.0.0","protocolVersion":"1"}
            hash=abc
            sock=0
            filevault=FileVault is On.
            """
        let parsed = try #require(RemoteDaemonState.parse(output))
        #expect(parsed.uid == 501)
        #expect(parsed.hasGUISession)
        #expect(!parsed.isLoaded)
        #expect(parsed.installed == DaemonVersion(protocolVersion: 1, buildVersion: "1.0.0"))
        #expect(parsed.binaryHash == "abc")
        #expect(parsed.fileVaultOn == true)
        #expect(RemoteDaemonState.parse("uid=501\nhome=/Users/me\narch=arm64\ngui=0\n")?.hasGUISession == false)
    }

    @Test func plansInstallUpgradeAndRefusesANewerProtocol() throws {
        let hash = try #require(installer.localHash)
        let current = DaemonVersion.current
        #expect(installer.plan(for: state(nil)) == .install)
        #expect(installer.plan(for: state(current, hash: hash)) == .upToDate)
        #expect(installer.plan(for: state(current, hash: hash, loaded: false)) == .install)
        #expect(installer.plan(for: state(current, hash: "different")) == .upgrade)
        #expect(installer.plan(for: state(DaemonVersion(protocolVersion: current.protocolVersion - 1, buildVersion: "0.9"))) == .upgrade)
        #expect(installer.plan(for: state(DaemonVersion(protocolVersion: current.protocolVersion + 1, buildVersion: "9.0"))) == .daemonIsNewer)
    }

    @Test func aRebuiltBinaryWithTheSameBuildVersionIsAnUpgrade() throws {
        let hash = try #require(installer.localHash)
        let rebuilt = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion, binaryHash: "rebuilt")
        #expect(installer.plan(for: state(rebuilt, hash: "rebuilt")) == .upgrade)
        #expect(installer.plan(for: state(rebuilt)) == .upgrade)
        let same = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion, binaryHash: hash)
        #expect(installer.plan(for: state(same)) == .upToDate)
        #expect(installer.plan(for: state(same, hash: hash)) == .upToDate)
    }

    @Test func aNewerRemoteProtocolIsNeverDowngraded() {
        let newer = DaemonVersion(protocolVersion: SaturnProtocol.version + 1, buildVersion: SaturnProtocol.buildVersion, binaryHash: "other")
        #expect(installer.plan(for: state(newer, hash: "other")) == .daemonIsNewer)
    }

    @Test func buildVersionNeverBlocksAnUpgrade() throws {
        let hash = try #require(installer.localHash)
        let local = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: "0.1.1")
        let deployed = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: "1.0.0", binaryHash: "old")
        #expect(installer.plan(for: state(deployed, hash: "old"), local: local) == .upgrade)
        #expect(installer.plan(for: state(deployed), local: local) == .upgrade)
        let sameBinary = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: "1.0.0", binaryHash: hash)
        #expect(installer.plan(for: state(sameBinary, hash: hash), local: local) == .upToDate)
        let newerProtocol = DaemonVersion(protocolVersion: SaturnProtocol.version + 1, buildVersion: "1.0.0", binaryHash: "old")
        #expect(installer.plan(for: state(newerProtocol, hash: "old"), local: local) == .daemonIsNewer)
    }

    @Test func anOldDaemonWithoutAHashIsUpgraded() {
        let old = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion)
        #expect(installer.plan(for: state(old)) == .upgrade)
    }

    @Test func parsesOldAndNewVersionJSON() throws {
        let old = try #require(DaemonVersion.parse(#"{"buildVersion":"1.0.0","protocolVersion":"1"}"#))
        #expect(old == DaemonVersion(protocolVersion: 1, buildVersion: "1.0.0"))
        #expect(old.binaryHash == nil)
        let new = try #require(DaemonVersion.parse(#"{"binaryHash":"abc123","buildVersion":"0.1.1","protocolVersion":1}"#))
        #expect(new == DaemonVersion(protocolVersion: 1, buildVersion: "0.1.1", binaryHash: "abc123"))
        #expect(DaemonVersion.parse(#"{"binaryHash":null,"buildVersion":"0.1.1","protocolVersion":1}"#)?.binaryHash == nil)
        #expect(DaemonVersion.parse(new.json) == new)
        #expect(DaemonVersion.parse("not json") == nil)
    }

    @Test func displayVersionShowsTheHashPrefix() {
        #expect(SaturnProtocol.displayVersion(build: DaemonBuild(binaryHash: "a1b2c3d4e5f6")) == "\(SaturnProtocol.buildVersion) (a1b2c3d)")
        #expect(SaturnProtocol.displayVersion(build: nil) == SaturnProtocol.buildVersion)
    }

    @Test func buildVersionMatchesTheAppMarketingVersion() throws {
        let config = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../../Configs/Base.xcconfig").standardized
        let text = try String(contentsOf: config, encoding: .utf8)
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("MARKETING_VERSION") })
        let version = line.split(separator: "=").last?.trimmingCharacters(in: .whitespaces)
        #expect(version == SaturnProtocol.buildVersion)
    }

    @Test func theLaunchAgentRunsServeAtLoadAndRestartsOnCrash() throws {
        let plist = RemoteDaemonInstaller.launchAgentPlist(home: "/Users/me")
        let parsed = try #require(try PropertyListSerialization.propertyList(from: Data(plist.utf8), format: nil) as? [String: Any])
        #expect(parsed["Label"] as? String == "dev.monoliti.saturnd")
        #expect(parsed["ProgramArguments"] as? [String] == ["/Users/me/.saturn/bin/saturnd", "serve"])
        #expect(parsed["RunAtLoad"] as? Bool == true)
        #expect((parsed["KeepAlive"] as? [String: Bool])?["SuccessfulExit"] == false)
    }

    @Test func noConsoleSessionFailsWithAClearMessage() {
        let message = RemoteDaemonInstallerError.noConsoleSession("server").localizedDescription
        #expect(message.contains("Log in at the server"))
        #expect(message.contains("automatic login"))
    }
}

@Suite struct StdinCommandTests {
    func shell(_ script: String, input: Data = Data()) async throws -> CommandResult {
        try await StdinCommand.run(URL(fileURLWithPath: "/bin/sh"), ["-c", script], input: input)
    }

    @Test func passesTheInputAndReturnsBothStreamsAndTheExitCode() async throws {
        let result = try await shell("cat; echo err >&2; exit 4", input: Data("hello\n".utf8))
        #expect(result == CommandResult(exitCode: 4, standardOutput: "hello\n", standardError: "err\n"))
        #expect(try await shell("wc -c | tr -d ' '").standardOutput == "0\n")
    }

    @Test func largeInputAndBothLargeOutputsAllFlowAtOnce() async throws {
        let input = String(repeating: "a", count: 1_000_000)
        let result = try await shell("(head -c 1000000 /dev/zero | tr '\\0' b >&2) & cat; wait", input: Data(input.utf8))
        #expect(result == CommandResult(exitCode: 0, standardOutput: input, standardError: String(repeating: "b", count: 1_000_000)))
    }

    @Test func aChildThatIgnoresItsInputStillAnswers() async throws {
        signal(SIGPIPE, SIG_IGN)
        let result = try await shell("echo done; exit 6", input: Data(count: 1_000_000))
        #expect(result == CommandResult(exitCode: 6, standardOutput: "done\n", standardError: ""))
    }

    @Test func inheritsTheEnvironment() async throws {
        #expect(try await shell("echo \"$PATH\"").standardOutput == ProcessInfo.processInfo.environment["PATH", default: ""] + "\n")
    }

    @Test func aMissingExecutableThrowsTheLaunchError() async {
        await #expect {
            try await StdinCommand.run(URL(fileURLWithPath: "/nonexistent/ssh"), [], input: Data("hello".utf8))
        } throws: { error in
            let error = error as NSError
            return error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
        }
    }

    @Test func aCancelledCallerGetsTheRealResult() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        let run = Task { try await shell("\(gate.script); cat; exit 3", input: Data("input".utf8)) }
        try await gate.waitUntilReached()
        run.cancel()
        try gate.open()
        #expect(try await run.value == CommandResult(exitCode: 3, standardOutput: "input", standardError: ""))
    }

    @Test func theArchiveIsTheRawBytesAlsoForACancelledCaller() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        let bytes = Data((0..<2_000_000).map { _ in UInt8.random(in: 0...255) })
        try bytes.write(to: gate.directory.appending(path: "saturnd"))
        try FileManager.default.createDirectory(at: gate.directory.appending(path: "SaturnCore_SaturnCore.bundle"), withIntermediateDirectories: true)
        let directory = gate.directory
        let archive = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await RemoteDaemonInstaller.archive(directory)
        }.value

        let unpacked = directory.appending(path: "unpacked")
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        #expect(try await StdinCommand.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-C", unpacked.path, "-xzf", "-"], input: archive).succeeded)
        #expect(try Data(contentsOf: unpacked.appending(path: "saturnd")) == bytes)
    }

    @Test func aFailedArchiveCarriesOnlyTheErrorText() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        await #expect {
            try await RemoteDaemonInstaller.archive(gate.directory)
        } throws: { error in
            guard let error = error as? CommandError else { return false }
            return error.command == "tar" && error.result.exitCode == 1 && error.result.standardOutput.isEmpty && error.result.standardError.contains("saturnd")
        }
    }
}

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SATURN_REAL_DAEMON_HOST"] != nil))
struct RealRemoteDaemonTests {
    let destination = ProcessInfo.processInfo.environment["SATURN_REAL_DAEMON_HOST"] ?? ""
    var helpers: URL { DaemonTestPaths.saturndExecutable.deletingLastPathComponent() }

    @Test func installsIntoTheGUIDomainAndServesAClientOverSSH() async throws {
        let installer = RemoteDaemonInstaller(client: SSHClient(destination: destination), helperDirectory: helpers)
        let state = try await installer.ensureInstalled()
        #expect(state.hasGUISession)
        #expect(state.isLoaded)
        #expect(state.isListening)
        #expect(state.installed?.protocolVersion == SaturnProtocol.version)
        #expect(state.installed?.binaryHash == installer.localHash)
        #expect(state.binaryHash == installer.localHash)

        let client = DaemonClient(transport: RemoteDaemonInstaller.transport(destination: destination), replicasDirectory: DaemonTestPaths.shortDirectory("rr"))
        client.start()
        defer { client.stop() }
        try await client.waitUntilConnected(timeout: .seconds(60))
        let status = try await client.send(SettingsCommands.Status())
        #expect(status.dataDirectory.hasSuffix("Library/Application Support/Saturn"))
        let environment = try await client.send(SettingsCommands.CheckEnvironment())
        #expect(environment.claudePath?.hasSuffix(".local/bin/claude") == true)
        #expect(environment.fileVaultOn == true)
        print("remote daemon pid \(status.pid), clients \(status.clients), claude: \(environment.providerProblem ?? "-")")
    }

    @Test func anOlderClientIsToldToUpdateSaturn() async throws {
        let transport = RemoteDaemonInstaller.transport(destination: destination)
        let (channel, process) = try transport.open()
        defer { channel.close(); process?.terminate() }
        try channel.send(.hello(Hello(clientID: UUID(), protocolVersion: SaturnProtocol.version - 1)))
        var refusal: Refusal?
        for await line in channel.lines {
            if case .refused(let refused) = try ProtocolMessage.decode(line) {
                refusal = refused
                break
            }
        }
        #expect(refusal?.code == .clientTooOld)
        #expect(refusal?.message.contains("Update Saturn") == true)
    }

    @Test func aDifferentBuildIsUpgradedWithKickstart() async throws {
        let copy = DaemonTestPaths.shortDirectory("up")
        defer { try? FileManager.default.removeItem(at: copy) }
        for file in RemoteDaemonInstaller.helperFiles {
            try FileManager.default.copyItem(at: helpers.appending(path: file), to: copy.appending(path: file))
        }
        let resign = Process()
        resign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        resign.arguments = ["--force", "--sign", "-", "--identifier", "dev.monoliti.saturnd.upgrade-test", copy.appending(path: "saturnd").path]
        try resign.run()
        resign.waitUntilExit()

        let client = SSHClient(destination: destination)
        let before = try await client.run("pgrep -f '.saturn/bin/saturnd serve' | head -1").standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let upgrader = RemoteDaemonInstaller(client: client, helperDirectory: copy)
        let state = try await upgrader.probe()
        #expect(upgrader.plan(for: state) == .upgrade)
        await #expect(throws: RemoteDaemonInstallerError.runsActive(1)) {
            try await upgrader.ensureInstalled(activeRuns: 1)
        }
        let upgraded = try await upgrader.ensureInstalled(activeRuns: 1, confirmedRestart: true)
        #expect(upgraded.binaryHash == upgrader.localHash)
        #expect(upgraded.isListening)
        let after = try await client.run("pgrep -f '.saturn/bin/saturnd serve' | head -1").standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!after.isEmpty && after != before)

        let restored = try await RemoteDaemonInstaller(client: client, helperDirectory: helpers).ensureInstalled(activeRuns: 0)
        #expect(restored.binaryHash == RemoteDaemonInstaller(client: client, helperDirectory: helpers).localHash)
    }
}
