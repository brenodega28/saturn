import Foundation
import Synchronization
import Testing
@testable import SaturnCore

final class FakeMachineProbe: MachineProbe {
    struct Setup: Sendable {
        var facts = MachineFacts(
            kind: .laptop, model: "MacBook Pro · M3 Max · 36 GB", memoryBytes: 36 * 1_073_741_824, os: "macOS 15.2",
            bootedAt: Date(timeIntervalSince1970: 1_800_000_000 - 3 * 86400), interfaceNames: ["en0": "Wi-Fi"]
        )
        var versions: [String: String] = ["Claude CLI": "2.4.1", "git": "2.47.1", "Node": "22.11.0", "Python": "3.12.7", "uv": "0.5.11", "pnpm": "9.15.0"]
        var docker = DockerStatus.running(version: "27.4.0")
        var processes: [Int32: ProcessStats] = [:]
        var topApps = [MachineApp(name: "Xcode", bytes: 6_100_000_000), MachineApp(name: "Safari", bytes: 2_000_000_000)]
        var diskUsage: Int64? = 2_100_000_000
        var gitIdentity: String? = "Ada Lovelace <ada@example.com>"
        var unwritable: Set<String> = []
        var busyPorts: [Int] = []
        var clockOffset: Double? = 0.2
        var openDockerFails = false
    }

    private let state: Mutex<(setup: Setup, calls: [String])>

    init(_ setup: Setup = Setup()) {
        state = Mutex((setup, []))
    }

    var calls: [String] { state.withLock { $0.calls } }

    func update(_ change: (inout Setup) -> Void) {
        state.withLock { change(&$0.setup) }
    }

    private func read<T>(_ call: String, _ value: (Setup) -> T) -> T {
        state.withLock { state in
            state.calls.append(call)
            return value(state.setup)
        }
    }

    func facts() async -> MachineFacts { read("facts") { $0.facts } }
    func toolVersion(_ name: String) async -> String? { read("toolVersion") { $0.versions[name] } }
    func docker() async -> DockerStatus { read("docker") { $0.docker } }
    func processes(_ pids: [Int32]) async -> [Int32: ProcessStats] { read("processes") { $0.processes.filter { pids.contains($0.key) } } }
    func topMemoryApps(limit: Int) async -> [MachineApp] { read("topMemoryApps") { Array($0.topApps.prefix(limit)) } }
    func diskUsage(of url: URL) async -> Int64? { read("diskUsage") { $0.diskUsage } }
    func gitIdentity() async -> String? { read("gitIdentity") { $0.gitIdentity } }
    func isWritable(_ url: URL) async -> Bool { read("isWritable") { !$0.unwritable.contains(url.path) } }
    func busyPorts(in range: ClosedRange<Int>) async -> [Int] { read("busyPorts") { $0.busyPorts } }
    func clockOffset() async -> Double? { read("clockOffset") { $0.clockOffset } }

    func openDocker() async throws {
        let fails = read("openDocker") { $0.openDockerFails }
        if fails { throw CommandFailure(code: .failed, message: "Docker isn’t installed.") }
        update { $0.docker = .running(version: "27.4.0") }
    }
}

@Suite struct HealthHistoryTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func point(_ offset: TimeInterval, cpu: Double = 10) -> HealthPoint {
        HealthPoint(at: start.addingTimeInterval(offset), cpu: cpu, memory: 40, disk: 50, netBytesPerSec: 1000)
    }

    @Test func keepsAtMostOneHundredTwentyPoints() {
        var history = HealthHistory(now: Self.start)
        for index in 0..<200 { history.append(Self.point(Double(index) * 10)) }
        #expect(history.points.count == HealthHistory.capacity)
        #expect(history.points.last?.at == Self.start.addingTimeInterval(1990))
    }

    @Test func dropsPointsOlderThanAnHour() {
        var history = HealthHistory(points: [Self.point(0), Self.point(1800)], now: Self.start)
        history.append(Self.point(3700))
        #expect(history.points.map(\.at) == [Self.start.addingTimeInterval(1800), Self.start.addingTimeInterval(3700)])
        let reloaded = HealthHistory(points: history.points, now: Self.start.addingTimeInterval(5500))
        #expect(reloaded.points.map(\.at) == [Self.start.addingTimeInterval(3700)])
    }

    @Test func isDueEveryThirtySeconds() {
        var history = HealthHistory(now: Self.start)
        #expect(history.isDue(at: Self.start))
        history.append(Self.point(0))
        #expect(!history.isDue(at: Self.start.addingTimeInterval(10)))
        #expect(!history.isDue(at: Self.start.addingTimeInterval(20)))
        #expect(history.isDue(at: Self.start.addingTimeInterval(30)))
    }

    @Test func samplerRecordsAHistoryPointEveryThirtySeconds() {
        var sampler = HostHealthSampler(volume: URL(fileURLWithPath: "/"), now: Self.start)
        sampler.record(network: MachineNetwork(interface: "en0", inBytesPerSec: 3000, outBytesPerSec: 500))
        for offset in stride(from: 0.0, to: 600, by: 10) {
            _ = sampler.record(HostHealthSample(cpuPercent: 12, memoryPercent: 56, diskPercent: 45, sampledAt: Self.start.addingTimeInterval(offset)))
        }
        #expect(sampler.healthHistory.points.count == 20)
        #expect(sampler.healthHistory.points.first == HealthPoint(at: Self.start, cpu: 12, memory: 56, disk: 45, netBytesPerSec: 3500))
    }

    @Test func historySurvivesARestart() throws {
        let folder = DaemonTestPaths.shortDirectory("hh")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HealthHistoryStore(url: folder.appending(path: "health-history.json"))
        var sampler = HostHealthSampler(volume: folder, historyStore: store, now: Self.start)
        for offset in stride(from: 0.0, to: 300, by: 30) {
            _ = sampler.record(HostHealthSample(cpuPercent: offset / 10, sampledAt: Self.start.addingTimeInterval(offset)))
        }
        let restarted = HostHealthSampler(volume: folder, historyStore: store, now: Self.start.addingTimeInterval(400))
        #expect(restarted.healthHistory.points == sampler.healthHistory.points)
        #expect(restarted.healthHistory.points.count == 10)
        let muchLater = HostHealthSampler(volume: folder, historyStore: store, now: Self.start.addingTimeInterval(3800))
        #expect(muchLater.healthHistory.points.map(\.cpu) == [21, 24, 27])
    }

    @Test func missingOrBrokenFileLoadsEmpty() throws {
        let folder = DaemonTestPaths.shortDirectory("hh")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "health-history.json")
        #expect(HealthHistoryStore(url: url).load().points.isEmpty)
        try Data("not json".utf8).write(to: url)
        #expect(HealthHistoryStore(url: url).load().points.isEmpty)
    }

    @Test func networkRateUsesTheBusiestPhysicalInterface() {
        let before = NetworkTraffic(at: Self.start, interfaces: ["en0": .init(inBytes: 1000, outBytes: 100), "en5": .init(inBytes: 10, outBytes: 10)])
        let after = NetworkTraffic(at: Self.start.addingTimeInterval(10), interfaces: ["en0": .init(inBytes: 31000, outBytes: 4100), "en5": .init(inBytes: 10, outBytes: 10)])
        #expect(after.rate(since: before) == MachineNetwork(interface: "en0", inBytesPerSec: 3000, outBytesPerSec: 400))
        #expect(after.rate(since: nil) == MachineNetwork(interface: "en0"))
        #expect(NetworkTraffic.isPhysical("en0") && !NetworkTraffic.isPhysical("utun3") && !NetworkTraffic.isPhysical("lo0"))
    }
}

@Suite struct MachineDiagnosticsTests {
    static let health = HostHealth(sample: HostHealthSample(cpuPercent: 12, cores: 12, memoryPercent: 56, diskPercent: 45, diskFreeBytes: 450_000_000_000))

    static func input(
        claude: MachineDiagnostics.ClaudeState = .signedIn(account: "ada@example.com"), folders: [URL] = [URL(fileURLWithPath: "/tmp/nowhere-a")],
        health: HostHealth? = health, dockerProjects: Int = 0
    ) -> MachineDiagnostics.Input {
        MachineDiagnostics.Input(claude: claude, projectFolders: folders, health: health, memoryBytes: 36 * 1_073_741_824, dockerProjects: dockerProjects)
    }

    static func check(_ id: String, probe: FakeMachineProbe = FakeMachineProbe(), input: MachineDiagnostics.Input = input()) async -> DiagnosticCheck {
        let name = MachineDiagnostics.checks.first { $0.id == id }!.name
        return await MachineDiagnostics(probe: probe, input: input).evaluate(DiagnosticCheck(id: id, name: name))
    }

    @Test func runsTheNineChecksInOrderAndReportsEachStep() async {
        let steps = Mutex<[DiagnosticsReport]>([])
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let report = await MachineDiagnostics(probe: FakeMachineProbe(), input: Self.input()).run(startedAt: start) { report in
            steps.withLock { $0.append(report) }
        }
        #expect(report.checks.map(\.name) == [
            "Connection", "Claude CLI signed in", "Git identity", "Worktree folders writable", "Free disk space",
            "Memory headroom", "Ports for app previews", "Clock in sync", "Docker",
        ])
        #expect(report.state == .done)
        #expect(report.startedAt == start)
        #expect(report.durationMs != nil)
        #expect(report.checks.allSatisfy { $0.state == .ok })
        #expect(report.outcome == "All 9 passed")
        let recorded = steps.withLock { $0 }
        #expect(recorded.count == 10)
        #expect(recorded[5].current?.id == "memory")
        #expect(recorded[5].checks.prefix(5).allSatisfy { $0.state == .ok })
        #expect(recorded[5].checks.suffix(3).allSatisfy { $0.state == .waiting })
        #expect(recorded[5].checkingText == "Checking memory headroom…")
        #expect(recorded[5].progressText == "6 of 9")
        #expect(recorded.last?.state == .done)
    }

    @Test func diagnosticsNeverCallTheFixes() async {
        let probe = FakeMachineProbe()
        probe.update { $0.docker = .notRunning(version: "27.4.0") }
        _ = await MachineDiagnostics(probe: probe, input: Self.input()).run()
        #expect(!probe.calls.contains("openDocker"))
    }

    @Test func connectionIsLocal() async {
        let check = await Self.check("connection")
        #expect(check.state == .ok)
        #expect(check.result == "Local · no SSH needed")
    }

    @Test func claudeSignedInPassesAndSignedOutWarns() async {
        #expect(await Self.check("claude").result == "ada@example.com")
        let signedOut = await Self.check("claude", input: Self.input(claude: .notSignedIn(problem: "Run claude once and log in.")))
        #expect(signedOut.state == .warn)
        #expect(signedOut.note == "Run claude once and log in.")
        #expect(await Self.check("claude", input: Self.input(claude: .missing)).state == .fail)
    }

    @Test func gitIdentityPassesAndMissingWarns() async {
        #expect(await Self.check("git").result == "Ada Lovelace <ada@example.com>")
        let probe = FakeMachineProbe()
        probe.update { $0.gitIdentity = nil }
        let check = await Self.check("git", probe: probe)
        #expect(check.state == .warn)
        #expect(check.note?.contains("git config --global user.name") == true)
    }

    @Test func worktreeFoldersPassAndUnwritableWarns() async {
        let folders = [URL(fileURLWithPath: "/tmp/nowhere-a"), URL(fileURLWithPath: "/tmp/nowhere-b")]
        #expect(await Self.check("worktrees", input: Self.input(folders: folders)).result == ".crew/ in 2 projects")
        let probe = FakeMachineProbe()
        probe.update { $0.unwritable = ["/tmp/nowhere-b"] }
        let check = await Self.check("worktrees", probe: probe, input: Self.input(folders: folders))
        #expect(check.state == .warn)
        #expect(check.note?.contains("/tmp/nowhere-b") == true)
    }

    @Test func freeDiskPassesAndNearlyFullWarns() async {
        #expect(await Self.check("disk").result == "450 GB")
        let full = HostHealth(sample: HostHealthSample(diskPercent: 88, diskFreeBytes: 120_000_000_000))
        let check = await Self.check("disk", input: Self.input(health: full))
        #expect(check.state == .warn)
        #expect(check.note?.contains("88% full") == true)
        let critical = HostHealth(sample: HostHealthSample(diskPercent: 97, diskFreeBytes: 5_000_000_000))
        #expect(await Self.check("disk", input: Self.input(health: critical)).state == .fail)
    }

    @Test func memoryHeadroomPassesAndHighWarnsWithTopApp() async {
        let ok = await Self.check("memory")
        #expect(ok.state == .ok)
        #expect(ok.result == "17.0 GB free")
        let high = HostHealth(sample: HostHealthSample(memoryPercent: 84, memoryPressure: .warn))
        let check = await Self.check("memory", input: Self.input(health: high))
        #expect(check.state == .warn)
        #expect(check.note == "Workers may slow down when memory goes past 80%. Xcode is using 6.1 GB.")
        #expect(check.fix == DiagnosticFix(.showTopApps))
        #expect(check.fix?.title == "Show top apps")
    }

    @Test func portsPassAndBusyWarns() async {
        #expect(await Self.check("ports").result == "3000–3029 free")
        let probe = FakeMachineProbe()
        probe.update { $0.busyPorts = [3000, 3001] }
        let check = await Self.check("ports", probe: probe)
        #expect(check.state == .warn)
        #expect(check.result == "2 in use")
        #expect(check.note?.contains("3000, 3001") == true)
    }

    @Test func clockPassesAndDriftWarns() async {
        #expect(await Self.check("clock").result == "off by 0.2 s")
        let probe = FakeMachineProbe()
        probe.update { $0.clockOffset = -7.4 }
        let drift = await Self.check("clock", probe: probe)
        #expect(drift.state == .warn)
        #expect(drift.result == "off by 7.4 s")
        probe.update { $0.clockOffset = nil }
        #expect(await Self.check("clock", probe: probe).state == .warn)
    }

    @Test func dockerRunningPassesAndStoppedWarnsWithOpenDocker() async {
        #expect(await Self.check("docker").result == "27.4.0")
        let probe = FakeMachineProbe()
        probe.update { $0.docker = .notRunning(version: nil) }
        let check = await Self.check("docker", probe: probe, input: Self.input(dockerProjects: 2))
        #expect(check.state == .warn)
        #expect(check.result == "not running")
        #expect(check.note == "2 projects list Docker in their setup command. Start Docker Desktop or remove it from setup.")
        #expect(check.fix == DiagnosticFix(.openDocker))
        probe.update { $0.docker = .missing }
        #expect(await Self.check("docker", probe: probe).result == "not installed")
        #expect(await Self.check("docker", probe: probe, input: Self.input(dockerProjects: 1)).state == .warn)
    }

    @Test func summariesAndTimes() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var report = MachineDiagnostics.pending(startedAt: start)
        for index in report.checks.indices { report.checks[index].state = .ok }
        report.checks[5].state = .warn
        report.checks[8].state = .warn
        report.state = .done
        report.durationMs = 18_200
        #expect(report.outcome == "7 passed · 2 to look at")
        #expect(report.footer(now: start.addingTimeInterval(20)) == "Ran just now · 18 s")
        report.checks[5].state = .ok
        report.checks[8].state = .ok
        #expect(report.lastRunText(now: start.addingTimeInterval(2 * 86400 + 60)) == "Last run 2 days ago · all passed")
    }
}

@Suite @MainActor struct MachineServiceTests {
    @Test func fixesShowTopAppsAndOpenDocker() async throws {
        let folder = DaemonTestPaths.shortDirectory("ms")
        defer { try? FileManager.default.removeItem(at: folder) }
        let probe = FakeMachineProbe()
        let service = MachineService(probe: probe, reportURL: folder.appending(path: "report.json"))
        #expect(try await service.fix(.showTopApps).topApps?.map(\.name) == ["Xcode", "Safari"])
        #expect(!probe.calls.contains("openDocker"))
        #expect(try await service.fix(.openDocker) == MachineFixResult())
        #expect(probe.calls.contains("openDocker"))
        probe.update { $0.openDockerFails = true }
        await #expect(throws: CommandFailure.self) { try await service.fix(.openDocker) }
    }

    @Test func lastReportSurvivesARestart() async {
        let folder = DaemonTestPaths.shortDirectory("ms")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "report.json")
        let service = MachineService(probe: FakeMachineProbe(), reportURL: url)
        #expect(service.lastDiagnostics == nil)
        let report = await service.runDiagnostics(MachineDiagnosticsTests.input())
        let restarted = MachineService(probe: FakeMachineProbe(), reportURL: url)
        #expect(restarted.lastDiagnostics?.state == .done)
        #expect(restarted.lastDiagnostics?.checks == report.checks)
    }

    @Test func toolsAreCachedAndMissingOrStoppedOnesAreMarked() async {
        let folder = DaemonTestPaths.shortDirectory("ms")
        defer { try? FileManager.default.removeItem(at: folder) }
        let probe = FakeMachineProbe()
        probe.update {
            $0.versions["pnpm"] = nil
            $0.docker = .notRunning(version: "27.4.0")
        }
        let service = MachineService(probe: probe, reportURL: folder.appending(path: "report.json"))
        let tools = await service.installedTools()
        #expect(tools.map(\.name) == MachineTools.names)
        #expect(tools.first { $0.name == "pnpm" } == MachineTool(name: "pnpm", state: .missing))
        #expect(tools.first { $0.name == "Docker" }?.state == .notRunning)
        #expect(tools.first { $0.name == "Docker" }?.displayVersion == "not running")
        let calls = probe.calls.count
        _ = await service.installedTools()
        #expect(probe.calls.count == calls)
    }
}

@Suite struct MachineDetailBuilderTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func parts(health: HostHealth) -> MachineDetailBuilder.Parts {
        MachineDetailBuilder.Parts(
            name: "brenos-macbook-pro", facts: FakeMachineProbe.Setup().facts, health: health,
            network: MachineNetwork(interface: "en0", inBytesPerSec: 3_100_000, outBytesPerSec: 400_000),
            memoryTopApp: MachineApp(name: "Xcode", bytes: 6_100_000_000),
            history: [HealthPoint(at: now.addingTimeInterval(-4000), cpu: 1, memory: 1, disk: 1, netBytesPerSec: 1), HealthPoint(at: now.addingTimeInterval(-30), cpu: 12, memory: 56, disk: 45, netBytesPerSec: 3_500_000)],
            projects: [MachineProject(id: 1, name: "perigee", path: "/Users/ada/code/perigee", branch: "main", chats: [.init(stage: "stuck")], workers: [.init(role: "builder")], diskBytes: 2_100_000_000)],
            agents: [RunningAgent(id: 7, name: "Builder 1", role: "builder", project: "perigee", activity: "Fix login · in .crew/builder-1", processID: 4242, fallbackStart: now.addingTimeInterval(-60))],
            processes: [4242: ProcessStats(cpuPercent: 3.1, memoryBytes: 410_000_000, elapsed: 840)],
            tools: [MachineTool(name: "git", version: "2.47.1", state: .ok)], saturnVersion: "6.0.2", daemonVersion: "6.0.2 (a1b2c3d)", now: now
        )
    }

    @Test func buildsTheMachineFacts() {
        let detail = MachineDetailBuilder.build(Self.parts(health: HostHealth(sample: HostHealthSample(cpuPercent: 12, sampledAt: Self.now))))
        #expect(detail.name == "brenos-macbook-pro")
        #expect(detail.kind == .laptop)
        #expect(detail.status == MachineDetail.Status(level: .green, text: "Online"))
        #expect(detail.connection == MachineDetail.Connection(kind: .local, text: "This Mac"))
        #expect(detail.model == "MacBook Pro · M3 Max · 36 GB")
        #expect(detail.os == "macOS 15.2")
        #expect(detail.uptimeSeconds == 3 * 86400)
        #expect(detail.saturnVersion == "6.0.2")
        #expect(detail.daemonVersion == "6.0.2 (a1b2c3d)")
        #expect(detail.daemonUpdateAvailable == nil)
        #expect(detail.latencyMs == nil)
        #expect(detail.network == MachineNetwork(interface: "Wi-Fi", inBytesPerSec: 3_100_000, outBytesPerSec: 400_000))
        #expect(detail.history.count == 1)
        #expect(detail.projects.first?.chats == [.init(stage: "stuck")])
        #expect(detail.agents == [MachineAgent(
            id: 7, name: "Builder 1", role: "builder", project: "perigee", activity: "Fix login · in .crew/builder-1",
            cpuPercent: 3.1, memoryBytes: 410_000_000, startedAt: Self.now.addingTimeInterval(-840)
        )])
    }

    @Test func statusNamesTheMainProblem() {
        let ram = HostHealth(sample: HostHealthSample(memoryPercent: 85, memoryPressure: .warn))
        #expect(MachineDetailBuilder.status(of: ram) == MachineDetail.Status(level: .amber, text: "Online · RAM high"))
        let disk = HostHealth(sample: HostHealthSample(diskPercent: 97, diskFreeBytes: 3_000_000_000))
        #expect(MachineDetailBuilder.status(of: disk) == MachineDetail.Status(level: .red, text: "Online · Disk full"))
        #expect(MachineDetailBuilder.status(of: .offline(since: Self.now)).level == .offline)
    }

    @Test func agentWithoutProcessFallsBack() {
        var parts = Self.parts(health: HostHealth(sample: HostHealthSample()))
        parts.processes = [:]
        let agent = MachineDetailBuilder.build(parts).agents[0]
        #expect(agent.cpuPercent == 0)
        #expect(agent.startedAt == Self.now.addingTimeInterval(-60))
    }

    @Test func offlineAndSSHViews() {
        let detail = MachineDetailBuilder.build(Self.parts(health: HostHealth(sample: HostHealthSample())))
        let offline = detail.offline()
        #expect(offline.status == MachineDetail.Status(level: .offline, text: "Offline"))
        #expect(offline.model == detail.model)
        var desktop = detail
        desktop.kind = .desktop
        let remote = desktop.reached(overSSH: "ada@macserver.local", identityFile: "~/.ssh/id_ed25519", latencyMs: 4)
        #expect(remote.connection == MachineDetail.Connection(kind: .ssh, text: "SSH · key ~/.ssh/id_ed25519"))
        #expect(remote.kind == .server)
        #expect(remote.latencyMs == 4)
        #expect(remote.isRemovable && !detail.isRemovable)
    }

    @Test func encodesTheContractShape() throws {
        var detail = MachineDetailBuilder.build(Self.parts(health: HostHealth(sample: HostHealthSample(sampledAt: Self.now))))
        detail.diagnostics = MachineDiagnostics.pending(startedAt: Self.now)
        let json = try #require(JSONSerialization.jsonObject(with: CommandCoding.encoder.encode(detail)) as? [String: Any])
        #expect(Set(json.keys) == [
            "name", "kind", "status", "connection", "model", "os", "uptimeSeconds", "saturnVersion", "daemonVersion", "health", "network",
            "memoryTopApp", "history", "projects", "agents", "tools", "diagnostics",
        ])
        #expect((json["history"] as? [[String: Any]])?.first?["at"] as? String == "2027-01-15T07:59:30Z")
        #expect(Set(((json["agents"] as? [[String: Any]])?.first ?? [:]).keys) == ["id", "name", "role", "project", "activity", "cpuPercent", "memoryBytes", "startedAt"])
        #expect(Set(((json["projects"] as? [[String: Any]])?.first ?? [:]).keys) == ["id", "name", "path", "branch", "chats", "workers", "diskBytes"])
        let diagnostics = try #require(json["diagnostics"] as? [String: Any])
        #expect(Set(diagnostics.keys) == ["state", "startedAt", "checks"])
        #expect(diagnostics["startedAt"] is String)
        #expect(json["daemonVersion"] as? String == "6.0.2 (a1b2c3d)")
        #expect(json["daemonUpdateAvailable"] == nil)
        detail.daemonUpdateAvailable = true
        let flagged = try #require(JSONSerialization.jsonObject(with: CommandCoding.encoder.encode(detail)) as? [String: Any])
        #expect(flagged["daemonUpdateAvailable"] as? Bool == true)
        let event = try ProtocolMessage.encode(.event(.machineDiagnostics(MachineDiagnostics.pending(startedAt: Self.now))))
        let text = String(decoding: event, as: UTF8.self)
        #expect(text.hasPrefix(#"{"event":{"_0":{"machineDiagnostics":{"_0":{"#))
    }

    @Test func decodesDetailsWithAndWithoutTheDaemonKeys() throws {
        var detail = MachineDetailBuilder.build(Self.parts(health: HostHealth(sample: HostHealthSample(sampledAt: Self.now))))
        detail.daemonUpdateAvailable = false
        let data = try CommandCoding.encoder.encode(detail)
        #expect(try CommandCoding.decoder.decode(MachineDetail.self, from: data) == detail)

        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["daemonVersion"] = nil
        old["daemonUpdateAvailable"] = nil
        let decoded = try CommandCoding.decoder.decode(MachineDetail.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(decoded.daemonVersion == "")
        #expect(decoded.daemonUpdateAvailable == nil)
        #expect(decoded.name == detail.name)
        #expect(decoded.daemonFact.value == "6.0.2")
    }

    @Test func dockerProjectsCountsSetupAndRunCommands() {
        func project(_ name: String) -> Project { Project(name: name, path: "/tmp/\(name)", isOpen: true, createdAt: .now, lastOpenedAt: .now) }
        var withDocker = project("a")
        withDocker.settings.setupScript = "docker compose up -d"
        var runsDocker = project("b")
        runsDocker.settings.runCommand = "Docker run app"
        #expect(MachineDetailBuilder.dockerProjects([withDocker, runsDocker, project("c")]) == 2)
    }

    @Test func readsTheBranchFromGitHead() throws {
        let folder = DaemonTestPaths.shortDirectory("br")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true)
        try "ref: refs/heads/saturn/phase-1\n".write(to: folder.appending(path: ".git/HEAD"), atomically: true, encoding: .utf8)
        #expect(MachineDetailBuilder.branch(of: folder) == "saturn/phase-1")
    }

    @Test func reportListsEveryCheckAndTool() {
        var detail = MachineDetailBuilder.build(Self.parts(health: HostHealth(sample: HostHealthSample())))
        #expect(MachineReport.text(detail: detail).contains("Diagnostics haven’t run on this machine yet."))
        var report = MachineDiagnostics.pending(startedAt: Self.now)
        report.state = .done
        report.checks[8] = DiagnosticCheck(id: "docker", name: "Docker", state: .warn, result: "not running", note: "Start Docker Desktop.")
        detail.diagnostics = report
        let text = MachineReport.text(detail: detail)
        #expect(text.contains("Saturn machine report · brenos-macbook-pro"))
        #expect(text.contains("[warn] Docker — not running"))
        #expect(text.contains("    Start Docker Desktop."))
        #expect(text.contains("  git: 2.47.1"))
    }
}

@Suite struct MachineParsingTests {
    @Test func parsesPSStatsAndElapsedTimes() {
        let stats = ProcessTable.stats(fromPS: "  4242   3.1 410000    14:02\n 99  0.0  1024 1-02:03:04\n")
        #expect(stats[4242] == ProcessStats(cpuPercent: 3.1, memoryBytes: 419_840_000, elapsed: 842))
        #expect(stats[99]?.elapsed == 93_784)
        #expect(ProcessTable.elapsedSeconds("nonsense") == nil)
    }

    @Test func groupsMemoryByApp() {
        let text = """
         4000000 /Applications/Xcode.app/Contents/MacOS/Xcode
         2000000 /Applications/Xcode.app/Contents/Developer/SourceKitService
         1500000 /Applications/Safari.app/Contents/MacOS/Safari
          100000 /usr/sbin/mDNSResponder
        """
        let apps = ProcessTable.topApps(fromPS: text, limit: 2)
        #expect(apps == [MachineApp(name: "Xcode", bytes: 6_144_000_000), MachineApp(name: "Safari", bytes: 1_536_000_000)])
        #expect(ProcessTable.appName("/usr/sbin/mDNSResponder") == "mDNSResponder")
    }

    @Test func parsesSystemOutputs() {
        let hardware = #"{"SPHardwareDataType":[{"machine_name":"MacBook Pro","chip_type":"Apple M3 Max","physical_memory":"36 GB"}]}"#
        #expect(SystemMachineProbe.hardware(hardware)?.machine == "MacBook Pro")
        #expect(SystemMachineProbe.hardware(hardware)?.chip == "M3 Max")
        let ports = "Hardware Port: Wi-Fi\nDevice: en0\nEthernet Address: aa\n\nHardware Port: Thunderbolt Ethernet\nDevice: en5\n"
        #expect(SystemMachineProbe.interfaceNames(ports) == ["en0": "Wi-Fi", "en5": "Thunderbolt Ethernet"])
        #expect(SystemMachineProbe.sntpOffset("+0.212345 +/- 0.023456 time.apple.com 17.253.4.125") == 0.212345)
        #expect(SystemMachineProbe.sntpOffset("-3.5 +/- 0.1 time.apple.com") == -3.5)
        #expect(MachineTools.version(in: "git version 2.47.1 (Apple Git-154)") == "2.47.1")
        #expect(MachineTools.version(in: "v22.11.0") == "22.11.0")
        #expect(MachineTools.version(in: "2.4.1 (Claude Code)") == "2.4.1")
    }

    @Test func formatsSizes() {
        #expect(MachineFormat.bytes(6_100_000_000) == "6.1 GB")
        #expect(MachineFormat.bytes(450_000_000_000) == "450 GB")
        #expect(MachineFormat.bytes(640_000_000) == "640 MB")
        #expect(MachineFormat.memory(36 * 1_073_741_824) == "36 GB")
        #expect(MachineFormat.duration(840) == "14 min")
        #expect(MachineFormat.duration(86400 * 2) == "2 days")
    }

    @Test func remoteDevicesCanUseTheMachinePage() {
        for name in ["machine.detail", "machine.runDiagnostics", "machine.fix", "machine.report"] {
            #expect(RemoteAccessPolicy.allows(command: name))
        }
        #expect(!RemoteAccessPolicy.allows(command: "fleet.register"))
        #expect(!RemoteAccessPolicy.allows(command: "fleet.unregister"))
    }
}

@Suite(.serialized) @MainActor struct MachineCommandTests {
    static func harness() async throws -> (DaemonHarness, FakeMachineProbe) {
        let harness = try await DaemonHarness.make()
        let probe = FakeMachineProbe()
        harness.host.machine.probe = probe
        harness.host.recordHostHealth(
            HostHealthSample(cpuPercent: 12, load1: 1.4, cores: 12, memoryPercent: 56, diskPercent: 45, diskFreeBytes: 450_000_000_000),
            network: MachineNetwork(interface: "en0", inBytesPerSec: 3_100_000, outBytesPerSec: 400_000)
        )
        return (harness, probe)
    }

    @Test func detailRoundTripListsProjectsAndTools() async throws {
        let (harness, _) = try await Self.harness()
        _ = try await harness.host.perform(ProjectCommands.Open(path: harness.repo.root.path))
        let client = try await harness.connectedClient()
        defer { client.stop() }
        let detail = try await client.send(MachineCommands.Detail())
        #expect(detail.kind == .laptop)
        #expect(detail.connection.kind == .local)
        #expect(detail.network.interface == "Wi-Fi")
        #expect(detail.health.cpuPercent == 12)
        #expect(detail.history.count == 1)
        #expect(detail.memoryTopApp?.name == "Xcode")
        #expect(detail.projects.map(\.path) == [harness.repo.root.path])
        #expect(detail.projects.first?.branch.isEmpty == false)
        #expect(detail.projects.first?.diskBytes == 2_100_000_000)
        #expect(detail.agents.isEmpty)
        #expect(detail.tools.map(\.name) == MachineTools.names)
        #expect(detail.diagnostics == nil)
        client.stop()
        await harness.cleanUp()
    }

    @Test func runDiagnosticsStreamsProgressAndKeepsTheReport() async throws {
        let (harness, probe) = try await Self.harness()
        probe.update { $0.docker = .notRunning(version: nil) }
        let client = try await harness.connectedClient()
        defer { client.stop() }
        var events: [DiagnosticsReport] = []
        client.onEvent = { event in
            if case .machineDiagnostics(let report) = event { events.append(report) }
        }
        let report = try await client.send(MachineCommands.RunDiagnostics())
        #expect(report.state == .done)
        #expect(report.checks.first { $0.id == "docker" }?.fix?.id == .openDocker)
        for _ in 0..<100 where events.last?.state != .done { try await Task.sleep(for: .milliseconds(20)) }
        #expect(events.count == 10)
        #expect(events.last == report)
        #expect(try await client.send(MachineCommands.Detail()).diagnostics == report)
        #expect(!probe.calls.contains("openDocker"))
        let text = try await client.send(MachineCommands.Report()).text
        #expect(text.contains("[warn] Docker — not running"))
        #expect(try await client.send(MachineCommands.Fix(fixID: .showTopApps)).topApps?.first?.name == "Xcode")
        #expect(try await client.send(MachineCommands.Fix(fixID: .openDocker)).topApps == nil)
        #expect(probe.calls.contains("openDocker"))
        client.stop()
        await harness.cleanUp()
    }

    @Test func pageModelShowsLiveStateAndLastKnownFactsOffline() async throws {
        let (harness, probe) = try await Self.harness()
        probe.update { $0.docker = .notRunning(version: nil) }
        let client = try await harness.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        let cache = harness.clientRoot.appending(path: "machine.json")
        let model = connection.machine
        model.cacheURL = cache
        #expect(model.shown == nil)
        #expect(model.diagnosticsButtonTitle == "Run diagnostics")
        await model.refresh()
        #expect(model.shown?.status == MachineDetail.Status(level: .green, text: "Online"))
        #expect(model.shown?.facts.map(\.label) == ["Connection", "Model", "OS", "Up", "Daemon"])
        #expect(model.shown?.daemonVersion == SaturnProtocol.displayVersion(build: .own))
        model.bundledBuild = DaemonBuild(binaryHash: "0000000different")
        #expect(model.shown?.daemonUpdateAvailable == true)
        #expect(model.shown?.facts.first { $0.label == "Daemon" }?.tag == "Update available")
        model.bundledBuild = .own
        #expect(model.shown?.daemonUpdateAvailable == (DaemonBuild.own == nil ? nil : false))
        #expect(model.canRunDiagnostics)
        await model.runDiagnostics()
        #expect(model.diagnostics?.state == .done)
        #expect(model.diagnosticsButtonTitle == "Run again")
        #expect(model.diagnostics?.checks.first { $0.id == "docker" }?.state == .warn)
        await model.fix(.showTopApps)
        #expect(model.topApps?.map(\.name) == ["Xcode", "Safari"])
        #expect(await model.report()?.contains("Docker — not running") == true)

        connection.stop()
        try await waitUntil(timeout: .seconds(5)) { !connection.isConnected }
        #expect(model.shown?.status == MachineDetail.Status(level: .offline, text: "Offline"))
        #expect(model.shown?.model == "MacBook Pro · M3 Max · 36 GB")
        #expect(!model.canRunDiagnostics)

        let restarted = DaemonConnection(client: harness.client("b"), replica: try #require(client.replica))
        restarted.machine.cacheURL = cache
        #expect(restarted.machine.shown?.status.level == .offline)
        #expect(restarted.machine.shown?.diagnostics?.state == .done)
        await harness.cleanUp()
    }
}

@Suite struct MachinePresentationTests {
    @Test func meterLevelsMatchTheLeftBar() {
        #expect(MeterLevel(percent: 54.9) == .normal)
        #expect(MeterLevel(percent: 55) == .warm)
        #expect(MeterLevel(percent: 79.9) == .warm)
        #expect(MeterLevel(percent: 80) == .hot)
    }

    @Test func sparklineHasTwentyFourBars() {
        #expect(Sparkline.bars([]) == Array(repeating: 0, count: 24))
        let bars = Sparkline.bars((0..<120).map { Double($0) / 2 })
        #expect(bars.count == 24)
        #expect(bars.first == 1)
        #expect(bars.last == 58.5)
        #expect(Sparkline.bars([150]).first == 100)
        #expect(Sparkline.bars([50]).allSatisfy { $0 == 50 })
        #expect(Sparkline.bars([1000, 2000], scale: 2000).last == 100)
    }

    @Test func resourceCardsAndFacts() {
        let detail = MachineDetailBuilder.build(MachineDetailBuilderTests.parts(
            health: HostHealth(sample: HostHealthSample(cpuPercent: 12, load1: 1.4, cores: 12, memoryPercent: 56, diskPercent: 55, diskFreeBytes: 450_000_000_000))
        ))
        let cards = detail.resources
        #expect(cards.map(\.title) == ["CPU", "Memory", "Disk", "Network"])
        #expect(cards[0].subline == "12 cores · load 1.4")
        #expect(cards[1].value == "56%")
        #expect(cards[1].level == .warm)
        #expect(cards[1].subline == "Xcode 6.1 GB")
        #expect(cards[2].subline == "450 GB free of 1 TB")
        #expect(cards[3].value == "3.5 MB/s")
        #expect(cards[3].subline == "Wi-Fi · ↓ 3.1 MB/s ↑ 400 KB/s")
        #expect(cards.allSatisfy { $0.bars.count == 24 })
        #expect(detail.facts.map(\.value) == ["This Mac", "MacBook Pro · M3 Max · 36 GB", "macOS 15.2", "3 days", "6.0.2 (a1b2c3d)"])
        let remote = detail.reached(overSSH: "ada@mini", identityFile: nil, latencyMs: 4.2)
        #expect(remote.facts.last == MachineFact(label: "Latency", value: "4 ms", isMono: true))
    }

    @Test func daemonUpdateComparesTheBundledBuild() {
        let bundled = DaemonBuild(binaryHash: "a1b2c3d4e5f6")
        let shown = SaturnProtocol.displayVersion(build: bundled)
        #expect(DaemonUpdate.isAvailable(daemonVersion: shown, bundled: bundled) == false)
        #expect(DaemonUpdate.isAvailable(daemonVersion: "\(SaturnProtocol.buildVersion) (fffffff)", bundled: bundled) == true)
        #expect(DaemonUpdate.isAvailable(daemonVersion: "", bundled: bundled) == true)
        #expect(DaemonUpdate.isAvailable(daemonVersion: shown, bundled: nil) == nil)
    }

    @Test func daemonUpdateConfirmationCountsRunningTasks() {
        #expect(DaemonUpdate.confirmationTitle(machine: "mini") == "Update the Saturn daemon on mini?")
        #expect(DaemonUpdate.confirmationMessage(runningTasks: 0) == "No tasks are running.")
        #expect(DaemonUpdate.confirmationMessage(runningTasks: 1) == "1 running task will be stopped while the daemon updates.")
        #expect(DaemonUpdate.confirmationMessage(runningTasks: 3) == "3 running tasks will be stopped while the daemon updates.")
    }

    @Test func daemonFactTagsAnAvailableUpdate() {
        var detail = MachineDetailBuilder.build(MachineDetailBuilderTests.parts(health: HostHealth(sample: HostHealthSample())))
        #expect(detail.daemonFact == MachineFact(label: "Daemon", value: "6.0.2 (a1b2c3d)", isMono: true))
        detail.daemonUpdateAvailable = true
        #expect(detail.daemonFact.tag == "Update available")
        detail.daemonUpdateAvailable = false
        #expect(detail.daemonFact.tag == nil)
    }

    @Test func projectAndAgentTexts() {
        let project = MachineProject(id: 1, name: "saturn", path: "~/code/saturn", branch: "main", chats: [.init(stage: "building")], workers: [.init(role: "builder")])
        #expect(project.letter == "S")
        #expect(project.chatsText == "1 building")
        #expect(project.workersText == "1 working")
        #expect(MachineProject(id: 2, name: "listo", path: "", branch: "main").chatsText == "No active chats")
        let agent = MachineAgent(id: 1, name: "Commander", role: "commander", project: "saturn", activity: "", cpuPercent: 0.4, memoryBytes: 220_000_000, startedAt: .now.addingTimeInterval(-840))
        #expect(agent.kind == .commander)
        #expect(agent.cpuText == "0.4%")
        #expect(agent.memoryText == "220 MB")
        #expect(agent.runningFor() == "14 min")
    }

    @Test func identityFileComesFromSSHConfig() {
        let config = "user ada\nidentityfile /nonexistent/id_rsa\nidentityfile /Users/ada/.ssh/id_ed25519\n"
        #expect(SSHIdentity.identityFile(inConfig: config, home: "/Users/ada") == "/nonexistent/id_rsa")
        #expect(SSHIdentity.identityFile(inConfig: "identityfile /Users/ada/.ssh/id_ed25519", home: "/Users/ada") == "~/.ssh/id_ed25519")
        #expect(SSHIdentity.identityFile(inConfig: "user ada") == nil)
    }
}
