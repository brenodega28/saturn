import Darwin
import Foundation
import Testing
@testable import SaturnCore

private actor Startup {
    enum Outcome { case listens, exits, staysSilent }

    let outcome: Outcome
    let afterPolls: Int
    private var polls = 0

    init(_ outcome: Outcome, afterPolls: Int = 2) {
        self.outcome = outcome
        self.afterPolls = afterPolls
    }

    func poll() -> Bool {
        polls += 1
        return outcome == .listens && polls > afterPolls
    }

    var hasExited: Bool { outcome == .exits && polls >= afterPolls }
}

private struct FakeProbes: OrbitProbes {
    var ownPID: Int32 = 500
    var socketExists = true
    var listening = true
    var pid: Int32? = 4242
    var answers = true
    var running: DaemonBuild? = DaemonBuild(binaryHash: "same")
    var bundled: DaemonBuild? = DaemonBuild(binaryHash: "same")
    var busy = 0
    var agent: LaunchAgentState? = .enabled
    var holders: [Int32] = []
    var names: [Int32: String] = [4242: "saturnd"]
    var exits: [Date] = []
    var log = ""
    var clock = Date(timeIntervalSince1970: 1_000_000)
    var startup: Startup?

    func socketFileExists() async -> Bool { socketExists }

    func isListening() async -> Bool {
        guard let startup else { return listening }
        return await startup.poll()
    }
    func daemonPID() async -> Int32? { pid }
    func answersHello(timeout: Duration) async -> Bool { answers }
    func runningBuild() async -> DaemonBuild? { running }
    func bundledBuild() async -> DaemonBuild? { bundled }
    func busyCount() async -> Int { busy }
    func launchAgentState() async -> LaunchAgentState? { agent }
    func databaseHolderPIDs() async -> [Int32] {
        if let startup, await startup.hasExited { return [] }
        return holders
    }
    func executableName(of pid: Int32) async -> String? { names[pid] }
    func recentExits() async -> [Date] { exits }
    func logTail() async -> String { log }
    func now() -> Date { clock }
}

private actor FakeActions: OrbitActions {
    enum Call: Equatable {
        case removeSocket, terminate(Int32), start, restart, register, openSettings, recordExit
    }

    private(set) var calls: [Call] = []
    var registerResult: LaunchAgentState = .enabled
    var startFails = false

    init(registerResult: LaunchAgentState = .enabled, startFails: Bool = false) {
        self.registerResult = registerResult
        self.startFails = startFails
    }

    func removeSocket() async throws { calls.append(.removeSocket) }
    func terminate(pid: Int32) async throws { calls.append(.terminate(pid)) }

    func start() async throws {
        calls.append(.start)
        if startFails { throw LaunchFailed() }
    }

    func restart() async throws { calls.append(.restart) }

    func registerLaunchAgent() async throws -> LaunchAgentState {
        calls.append(.register)
        return registerResult
    }

    func openLoginItemsSettings() async { calls.append(.openSettings) }
    func recordExit() async { calls.append(.recordExit) }

    var terminated: [Int32] {
        calls.compactMap { if case .terminate(let pid) = $0 { pid } else { nil } }
    }
}

private struct LaunchFailed: LocalizedError {
    var errorDescription: String? { "It exited right after launch." }
}

@Suite struct OrbitDoctorTests {
    @Test func aHealthyOrbitNeedsNothing() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes())
        #expect(Set(report.checks.map(\.kind)) == Set(OrbitCheck.Kind.allCases))
        #expect(report.checks.allSatisfy { $0.status == .ok })
        #expect(report.isHealthy)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls.isEmpty)
        #expect(repaired.fixes.isEmpty)
    }

    @Test func orbitThatIsNotRunningIsStartedWithoutAFix() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(socketExists: false, listening: false, pid: nil))
        #expect(report.checks.allSatisfy { $0.status == .ok })
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.start])
        #expect(repaired.fixes.isEmpty)
        #expect(repaired.isHealthy)
    }

    @Test func staleSocketIsRemovedThenOrbitStarts() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(socketExists: true, listening: false, pid: nil))
        #expect(report.status(of: .staleSocket) == .failed)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.recordExit, .removeSocket, .start])
        #expect(repaired.status(of: .staleSocket) == .fixed)
        #expect(repaired.fixes.map(\.kind) == [.staleSocket])
    }

    @Test func staleSocketThatStillWontStartFails() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(socketExists: true, listening: false, pid: nil))
        let actions = FakeActions(startFails: true)
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.recordExit, .removeSocket, .start, .recordExit])
        #expect(repaired.status(of: .staleSocket) == .failed)
        #expect(repaired.findings.startError == "It exited right after launch.")
        #expect(!repaired.isHealthy)
    }

    @Test func hungOrbitIsTerminatedAndStartedAgain() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(answers: false))
        #expect(report.status(of: .hung) == .failed)
        #expect(report.findings.hungPID == 4242)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.terminate(4242), .start])
        #expect(repaired.status(of: .hung) == .fixed)
    }

    @Test func aSilentProcessThatIsNotSaturndIsNeverTerminated() async {
        var probes = FakeProbes(answers: false)
        probes.names = [4242: "python3"]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.status(of: .hung) == .failed)
        #expect(report.findings.hungPID == nil)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated.isEmpty)
    }

    @Test func theAppsOwnPidAndLowPidsAreNeverTerminated() async {
        var probes = FakeProbes(pid: 500, answers: false)
        probes.names = [500: "saturnd", 1: "saturnd", 0: "saturnd", 77: "Saturn", 88: "saturnd"]
        probes.holders = [0, 1, 500, 77, 88]
        let report = await OrbitDoctor.diagnose(probes: probes)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated == [88])
    }

    @Test func outdatedBuildRestartsWhenIdle() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(running: DaemonBuild(binaryHash: "old"), bundled: DaemonBuild(binaryHash: "newbuild")))
        #expect(report.status(of: .outdatedBuild) == .failed)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.restart])
        #expect(repaired.status(of: .outdatedBuild) == .fixed)
        #expect(repaired.outdatedBusyCount == 0)
    }

    @Test func outdatedBuildWithBusyAgentsIsNotRestarted() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(running: nil, bundled: DaemonBuild(binaryHash: "newbuild"), busy: 2))
        #expect(report.status(of: .outdatedBuild) == .needsUser)
        #expect(report.outdatedBusyCount == 2)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls.isEmpty)
        #expect(repaired.outdatedBusyCount == 2)
    }

    @Test func withoutABundledBuildTheBuildIsNotChecked() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(running: DaemonBuild(binaryHash: "old"), bundled: nil))
        #expect(report.status(of: .outdatedBuild) == .ok)
    }

    @Test(arguments: [LaunchAgentState.notRegistered, .notFound])
    func missingLaunchAgentIsRegisteredAgain(state: LaunchAgentState) async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(agent: state))
        #expect(report.status(of: .launchAgent) == .failed)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.register])
        #expect(repaired.status(of: .launchAgent) == .fixed)
    }

    @Test func launchAgentNeedingApprovalAsksTheUser() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(agent: .requiresApproval))
        #expect(report.status(of: .launchAgent) == .needsUser)
        #expect(report.check(.launchAgent)?.detail.contains("System Settings > General > Login Items") == true)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.openSettings])
        #expect(repaired.status(of: .launchAgent) == .needsUser)
        #expect(repaired.needsUser.map(\.kind) == [.launchAgent])
    }

    @Test func registeringThatNowNeedsApprovalAsksTheUser() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(agent: .notRegistered))
        let actions = FakeActions(registerResult: .requiresApproval)
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.register, .openSettings])
        #expect(repaired.status(of: .launchAgent) == .needsUser)
    }

    @Test func customDataFolderSkipsTheLaunchAgent() async {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(agent: nil))
        #expect(report.status(of: .launchAgent) == .ok)
    }

    @Test func anotherSaturndHoldingTheDatabaseIsStopped() async {
        var probes = FakeProbes()
        probes.holders = [4242, 9001, 9002, 9003]
        probes.names = [4242: "saturnd", 9001: "saturnd", 9002: "sqlite3", 9003: "saturnd"]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.status(of: .lockedDatabase) == .failed)
        #expect(report.findings.lockingPIDs == [9001, 9003])
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls == [.terminate(9001), .terminate(9003)])
        #expect(repaired.status(of: .lockedDatabase) == .fixed)
    }

    private static let quickStartup = OrbitDoctor.Policy(startupGrace: .milliseconds(200), startupPoll: .milliseconds(10))

    private func startingProbes(_ startup: Startup?) -> FakeProbes {
        var probes = FakeProbes(socketExists: true, listening: false, pid: 9001)
        probes.holders = [9001]
        probes.names = [9001: "saturnd"]
        probes.startup = startup
        return probes
    }

    @Test func aLoneSaturndThatIsStillStartingIsNeverTerminated() async {
        let report = await OrbitDoctor.diagnose(probes: startingProbes(nil), policy: Self.quickStartup)
        #expect(report.findings.lockingPIDs.isEmpty)
        #expect(report.findings.startingPIDs == [9001])
        #expect(!report.findings.needsStart)
        #expect(report.status(of: .lockedDatabase) == .needsUser)
        #expect(report.status(of: .staleSocket) == .ok)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls.isEmpty)
    }

    @Test func aStartingSaturndThatStartsListeningIsUsed() async {
        let report = await OrbitDoctor.diagnose(probes: startingProbes(Startup(.listens)), policy: Self.quickStartup)
        #expect(report.findings.startingPIDs.isEmpty)
        #expect(report.findings.daemonPID == 9001)
        #expect(report.isHealthy)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.calls.isEmpty)
    }

    @Test func aStartingSaturndThatExitsIsStartedAgain() async {
        let report = await OrbitDoctor.diagnose(probes: startingProbes(Startup(.exits)), policy: Self.quickStartup)
        #expect(report.findings.startingPIDs.isEmpty)
        #expect(report.findings.lockingPIDs.isEmpty)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated.isEmpty)
        #expect(await actions.calls.contains(.start))
    }

    @Test func theRunningOrbitHoldingTheDatabaseIsLeftAlone() async {
        var probes = FakeProbes()
        probes.holders = [4242]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.status(of: .lockedDatabase) == .ok)
    }

    @Test func aHealthyOrbitHoldingTheDatabaseIsNeverTerminated() async {
        var probes = FakeProbes()
        probes.holders = [4242, 4242]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.findings.lockingPIDs.isEmpty)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated.isEmpty)
    }

    @Test func anAnsweringOrbitWithoutAPeerPidKeepsEveryHolder() async {
        var probes = FakeProbes(pid: nil)
        probes.holders = [4242, 9001]
        probes.names = [4242: "saturnd", 9001: "saturnd"]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.findings.lockingPIDs.isEmpty)
        #expect(report.status(of: .lockedDatabase) == .needsUser)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated.isEmpty)
    }

    @Test func aSilentOrbitWithoutAPeerPidKeepsEveryHolder() async {
        var probes = FakeProbes(pid: nil, answers: false)
        probes.holders = [4242]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.findings.hungPID == nil)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated.isEmpty)
    }

    @Test func theHungPidIsTheSocketPeer() async {
        var probes = FakeProbes(pid: 7311, answers: false)
        probes.names = [7311: "saturnd", 4242: "saturnd"]
        probes.holders = [7311]
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.findings.daemonPID == 7311)
        #expect(report.findings.hungPID == 7311)
        let actions = FakeActions()
        _ = await OrbitDoctor.repair(report, actions: actions)
        #expect(await actions.terminated == [7311])
    }

    @Test func crashLoopStopsRetrying() async {
        var probes = FakeProbes(socketExists: true, listening: false, pid: nil, agent: .requiresApproval)
        probes.exits = [-10, -40, -100].map { probes.clock.addingTimeInterval($0) }
        probes.log = "fatal: database disk image is malformed"
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.status(of: .crashLoop) == .needsUser)
        #expect(report.check(.crashLoop)?.detail.contains("database disk image is malformed") == true)
        #expect(report.isCrashLooping)
        let actions = FakeActions()
        let repaired = await OrbitDoctor.repair(report, actions: actions)
        let calls = await actions.calls
        #expect(!calls.contains(.start))
        #expect(!calls.contains(.restart))
        #expect(!calls.contains(.removeSocket))
        #expect(repaired.status(of: .crashLoop) == .needsUser)
    }

    @Test func oldExitsDoNotCountAsACrashLoop() async {
        var probes = FakeProbes()
        probes.exits = [-10, -40, -1000].map { probes.clock.addingTimeInterval($0) }
        let report = await OrbitDoctor.diagnose(probes: probes)
        #expect(report.status(of: .crashLoop) == .ok)
    }

    @Test func detailsListEveryCheckForCopying() async {
        var report = await OrbitDoctor.diagnose(probes: FakeProbes(socketExists: true, listening: false, pid: nil))
        report.findings.startError = "boom"
        let lines = report.details.split(separator: "\n")
        #expect(lines.count == OrbitCheck.Kind.allCases.count + 1)
        #expect(report.details.contains("[Failed] Leftover socket"))
        #expect(lines.last == "Start: boom")
    }

    @Test func theRepairNoteListsFixesAndApprovalsButNotTheBusyOutdatedBuild() async {
        var probes = FakeProbes(socketExists: true, listening: false, pid: nil, agent: .requiresApproval)
        probes.bundled = DaemonBuild(binaryHash: "new")
        let repaired = await OrbitDoctor.repair(await OrbitDoctor.diagnose(probes: probes), actions: FakeActions())
        #expect(repaired.noteworthy.map(\.kind) == [.staleSocket, .launchAgent])
        let busy = OrbitReport(checks: [OrbitCheck(kind: .outdatedBuild, status: .needsUser, detail: "")])
        #expect(busy.noteworthy.isEmpty)
    }

    @Test func reportsRoundTripAsJSON() async throws {
        let report = await OrbitDoctor.diagnose(probes: FakeProbes(answers: false))
        let decoded = try JSONDecoder().decode(OrbitReport.self, from: JSONEncoder().encode(report))
        #expect(decoded == report)
    }
}

@Suite struct OrbitDoctorProcessTests {
    @Test func terminateRefusesAProcessThatIsNotSaturnd() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }
        let pid = sleeper.processIdentifier
        #expect(OrbitProcess.executableName(of: pid) == "sleep")
        #expect(!OrbitProcess.isOrbit(pid))
        await #expect(throws: OrbitProcessError.self) { try await OrbitProcess.terminate(pid: pid) }
        #expect(sleeper.isRunning)
        await #expect(throws: OrbitProcessError.self) { try await OrbitProcess.terminate(pid: OrbitProcess.ownPID) }
        await #expect(throws: OrbitProcessError.self) { try await OrbitProcess.terminate(pid: 1) }
    }

    @Test func aSocketThatNeverAnswersIsReportedHungWithItsPid() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "orbit-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let listener = try UnixSocket.listen(path: paths.daemonSocket.path)
        defer { close(listener) }
        let probes = LocalOrbitProbes(paths: paths, bundled: nil, agentState: { nil }, busy: { 0 })
        #expect(await probes.isListening())
        #expect(await probes.daemonPID() == getpid())
        #expect(await !probes.answersHello(timeout: .milliseconds(300)))
        let report = await OrbitDoctor.diagnose(probes: probes, policy: .init(helloTimeout: .milliseconds(300)))
        #expect(report.status(of: .hung) == .failed)
        #expect(report.findings.hungPID == nil)
    }

    @Test func exitLogKeepsRecentExitsOutsideTheDatabase() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "orbit-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let log = OrbitExitLog(paths: paths)
        for offset in 0..<25 { log.record(Date(timeIntervalSince1970: Double(offset))) }
        #expect(log.exits().count == 20)
        #expect(log.exits().last == Date(timeIntervalSince1970: 24))
        #expect(paths.orbitExits.lastPathComponent == "orbit-exits.json")
        #expect(!FileManager.default.fileExists(atPath: paths.database.path))
    }
}

private struct ProcessOrbitActions: OrbitActions {
    let paths: AppPaths
    let spawned: @Sendable () throws -> Void

    func removeSocket() async throws { try FileManager.default.removeItem(at: paths.daemonSocket) }
    func terminate(pid: Int32) async throws { try await OrbitProcess.terminate(pid: pid, grace: .seconds(1)) }
    func start() async throws { try spawned() }
    func restart() async throws {}
    func registerLaunchAgent() async throws -> LaunchAgentState { .enabled }
    func openLoginItemsSettings() async {}
    func recordExit() async { OrbitExitLog(paths: paths).record() }
}

@Suite(.serialized) struct OrbitDoctorRealDaemonTests {
    final class Daemons: @unchecked Sendable {
        var all: [Process] = []
        let paths: AppPaths

        init(paths: AppPaths) { self.paths = paths }

        func spawn() throws {
            let process = Process()
            process.executableURL = DaemonTestPaths.saturndExecutable
            process.arguments = ["serve", "--data-dir", paths.root.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            all.append(process)
        }

        func stopAll() {
            for process in all where process.isRunning {
                kill(process.processIdentifier, SIGCONT)
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    static func waitUntilAnswering(_ probes: LocalOrbitProbes) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if await probes.answersHello(timeout: .seconds(1)) { return true }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return false
    }

    @Test func diagnosesAndRepairsARealSaturnd() async throws {
        let root = DaemonTestPaths.shortDirectory("od")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        let daemons = Daemons(paths: paths)
        defer { daemons.stopAll() }
        let probes = LocalOrbitProbes(paths: paths, bundled: nil, agentState: { nil }, busy: { 0 })
        let actions = ProcessOrbitActions(paths: paths, spawned: daemons.spawn)
        let policy = OrbitDoctor.Policy(helloTimeout: .seconds(1))

        try daemons.spawn()
        #expect(await Self.waitUntilAnswering(probes))
        let first = try #require(daemons.all.first?.processIdentifier)
        let healthy = await OrbitDoctor.diagnose(probes: probes, policy: policy)
        #expect(healthy.isHealthy)
        #expect(healthy.findings.daemonPID == first)
        #expect(healthy.status(of: .lockedDatabase) == .ok)
        #expect(await probes.databaseHolderPIDs().contains(first))

        kill(first, SIGSTOP)
        let hung = await OrbitDoctor.diagnose(probes: probes, policy: policy)
        #expect(hung.status(of: .hung) == .failed)
        #expect(hung.findings.hungPID == first)
        let afterHung = await OrbitDoctor.repair(hung, actions: actions)
        #expect(afterHung.status(of: .hung) == .fixed)
        #expect(!OrbitProcess.isAlive(first))
        #expect(await Self.waitUntilAnswering(probes))

        let second = try #require(daemons.all.last?.processIdentifier)
        #expect(second != first)
        kill(second, SIGKILL)
        #expect(await OrbitProcess.waitForExit(second, timeout: .seconds(5)))
        let stale = await OrbitDoctor.diagnose(probes: probes, policy: policy)
        #expect(stale.status(of: .staleSocket) == .failed)
        let afterStale = await OrbitDoctor.repair(stale, actions: actions)
        #expect(afterStale.status(of: .staleSocket) == .fixed)
        #expect(await Self.waitUntilAnswering(probes))
        #expect(OrbitExitLog(paths: paths).exits().count == 1)
        #expect(FileManager.default.fileExists(atPath: paths.database.path))
    }
}
