import Darwin
import SaturnCore
import Foundation
import ServiceManagement

struct LocalDaemonConnection {
    let connection: DaemonConnection
    let report: OrbitReport

    var outdatedBusyCount: Int { report.outdatedBusyCount }
}

struct OrbitLaunchFailure: LocalizedError {
    let message: String
    let report: OrbitReport

    var errorDescription: String? { message }

    static func crashLoop(_ report: OrbitReport) -> OrbitLaunchFailure {
        OrbitLaunchFailure(message: "Orbit keeps exiting right after it starts, so Saturn stopped restarting it.", report: report)
    }
}

enum LaunchPhase: Equatable {
    case checking, connecting

    var status: String {
        switch self {
        case .checking: "Checking Orbit…"
        case .connecting: "Connecting to Orbit…"
        }
    }
}

enum LocalDaemonError: LocalizedError {
    case helperMissing(URL)
    case didNotStart(String)
    case unknownIdentity(URL)

    var errorDescription: String? {
        switch self {
        case .helperMissing(let url): "Orbit is missing from the app at \(url.path). Reinstall Saturn."
        case .didNotStart(let detail): "Orbit didn’t start. \(detail)"
        case .unknownIdentity(let url): "Orbit didn’t write its identity to \(url.path)."
        }
    }
}

@MainActor
enum LocalDaemon {
    static let label = "dev.monoliti.saturnd"
    static let plistName = "dev.monoliti.saturnd.plist"
    static let dataDirectoryVariable = "SATURN_DAEMON_DATA_DIR"

    static var defaultPaths: AppPaths {
        AppPaths(root: URL.applicationSupportDirectory.appending(path: "Saturn", directoryHint: .isDirectory))
    }

    static var paths: AppPaths {
        if let custom = ProcessInfo.processInfo.environment[dataDirectoryVariable], !custom.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true))
        }
        return defaultPaths
    }

    static var usesLaunchAgent: Bool {
        paths.root.standardizedFileURL == defaultPaths.root.standardizedFileURL
    }

    static var helper: URL {
        Bundle.main.bundleURL.appending(path: "Contents/Helpers/saturnd")
    }

    static let bundledBuild = DaemonBuild(executable: helper)

    static func isListening(_ paths: AppPaths) -> Bool {
        guard let socket = try? UnixSocket.connect(path: paths.daemonSocket.path) else { return false }
        close(socket)
        return true
    }

    static let startAttempts = 2

    static func connect(clientPaths: AppPaths, phase: (LaunchPhase) -> Void = { _ in }) async throws -> LocalDaemonConnection {
        let paths = paths
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw LocalDaemonError.helperMissing(helper) }
        var report = OrbitReport.empty
        for attempt in 0...startAttempts {
            phase(.checking)
            let diagnosis = await OrbitDoctor.diagnose(probes: probes(paths, clientPaths: clientPaths))
            if diagnosis.isCrashLooping { throw OrbitLaunchFailure.crashLoop(diagnosis) }
            guard attempt < startAttempts else { break }
            report = await OrbitDoctor.repair(diagnosis, actions: LocalOrbitActions(paths: paths, clientPaths: clientPaths))
            if report.findings.startError != nil { continue }
            if !report.findings.startingPIDs.isEmpty {
                throw OrbitLaunchFailure(message: report.check(.lockedDatabase)?.detail ?? "", report: report)
            }
            if let blocker = [OrbitCheck.Kind.staleSocket, .hung].first(where: { report.status(of: $0) == .failed }) {
                throw OrbitLaunchFailure(message: report.check(blocker)?.detail ?? "", report: report)
            }
            phase(.connecting)
            do {
                return LocalDaemonConnection(connection: try await open(paths, clientPaths: clientPaths), report: report)
            } catch {
                throw OrbitLaunchFailure(message: error.localizedDescription, report: report)
            }
        }
        throw OrbitLaunchFailure(message: report.findings.startError ?? "Orbit didn’t start.", report: report)
    }

    static func probes(_ paths: AppPaths, clientPaths: AppPaths) -> LocalOrbitProbes {
        let checksLaunchAgent = usesLaunchAgent
        return LocalOrbitProbes(
            paths: paths,
            bundled: checksLaunchAgent ? bundledBuild : nil,
            agentState: { @MainActor in checksLaunchAgent ? launchAgentState : nil },
            busy: { @MainActor in await busyCount(paths, clientPaths: clientPaths) }
        )
    }

    static func busyCount(_ paths: AppPaths, clientPaths: AppPaths) async -> Int {
        guard let connection = try? await open(paths, clientPaths: clientPaths) else { return 0 }
        defer { connection.stop() }
        try? await connection.client.waitUntilConnected(timeout: .seconds(120))
        return connection.live.activeRunCount + connection.live.agents.values.filter(\.isRunning).count
    }

    static let pollInterval: Duration = .milliseconds(20)

    static func isReady(_ paths: AppPaths) -> Bool {
        isListening(paths) && FileManager.default.fileExists(atPath: paths.daemonIdentity.path)
    }

    static func restart(_ connection: DaemonConnection, _ paths: AppPaths) async throws {
        try await stop(connection)
        connection.stop()
        let deadline = ContinuousClock.now + .seconds(15)
        while isListening(paths), ContinuousClock.now < deadline {
            try await Task.sleep(for: pollInterval)
        }
        try await start(paths)
    }

    static func open(_ paths: AppPaths, clientPaths: AppPaths) async throws -> DaemonConnection {
        guard let data = try? Data(contentsOf: paths.daemonIdentity),
              let identity = try? JSONDecoder().decode(DaemonIdentity.self, from: data) else {
            throw LocalDaemonError.unknownIdentity(paths.daemonIdentity)
        }
        let client = DaemonClient(
            clientID: clientID(clientPaths), transport: .socket(paths.daemonSocket),
            replicasDirectory: clientPaths.replicasDirectory, knownDaemon: identity
        )
        guard let replica = client.replica else { throw LocalDaemonError.unknownIdentity(paths.daemonIdentity) }
        let connection = DaemonConnection(client: client, replica: replica)
        connection.start()
        if replica.seq == nil {
            try await client.waitUntilConnected(timeout: .seconds(120))
        }
        return connection
    }

    static func clientID(_ clientPaths: AppPaths) -> UUID {
        let key = "daemon.clientID.\(clientPaths.root.path)"
        if let stored = AppDefaults.store.string(forKey: key).flatMap(UUID.init(uuidString:)) { return stored }
        let id = UUID()
        AppDefaults.store.set(id.uuidString, forKey: key)
        return id
    }

    static func start(_ paths: AppPaths) async throws {
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw LocalDaemonError.helperMissing(helper) }
        let started = try await startFlow(
            usesLaunchAgent: usesLaunchAgent,
            launchAgentState: launchAgentState,
            isReady: { isReady(paths) },
            kickstart: { await kickstartAsync() },
            spawn: { try spawn(paths) },
            waitUntilListening: { timeout in try await waitUntilListening(paths, timeout: timeout) }
        )
        guard started else {
            let log = (try? String(contentsOf: paths.daemonLog, encoding: .utf8)).map { String($0.suffix(600)) } ?? ""
            throw LocalDaemonError.didNotStart(log)
        }
    }

    static func startFlow(
        usesLaunchAgent: Bool,
        launchAgentState: LaunchAgentState,
        isReady: @escaping @MainActor () -> Bool,
        kickstart: @escaping @MainActor () async -> Void,
        spawn: @escaping @MainActor () throws -> Void,
        waitUntilListening: @escaping @MainActor (Duration) async throws -> Bool
    ) async throws -> Bool {
        if isReady() { return true }
        if usesLaunchAgent, launchAgentState == .enabled {
            await kickstart()
            if try await waitUntilListening(.seconds(10)) { return true }
        }
        try spawn()
        return try await waitUntilListening(.seconds(30))
    }

    static var launchAgent: SMAppService { SMAppService.agent(plistName: plistName) }

    static var launchAgentState: LaunchAgentState {
        switch launchAgent.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        default: .notRegistered
        }
    }

    static func registerLaunchAgent() throws -> LaunchAgentState {
        try launchAgent.register()
        return launchAgentState
    }

    static func kickstart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "gui/\(getuid())/\(label)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    private static func kickstartAsync() async {
        let target = "gui/\(getuid())/\(label)"
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["kickstart", target]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }.value
    }

    static func spawn(_ paths: AppPaths) throws {
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: paths.daemonLog.path, contents: nil)
        let log = try FileHandle(forWritingTo: paths.daemonLog)
        try log.seekToEnd()
        let process = Process()
        process.executableURL = helper
        process.arguments = ["serve", "--data-dir", paths.root.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        try process.run()
    }

    static func waitUntilListening(_ paths: AppPaths, timeout: Duration, pollInterval: Duration = Self.pollInterval) async throws -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if isReady(paths) { return true }
            try await Task.sleep(for: pollInterval)
        }
        return isReady(paths)
    }

    static func stop(_ connection: DaemonConnection) async throws {
        try await connection.send(SettingsCommands.Shutdown())
    }

    static func signInAntigravity(_ connection: DaemonConnection) async throws -> DaemonEnvironment {
        try await connection.send(SettingsCommands.SignInAntigravity())
    }

    static func signOutAntigravity(_ connection: DaemonConnection) async throws -> DaemonEnvironment {
        try await connection.send(SettingsCommands.SignOutAntigravity())
    }

    static func verifyAntigravity(_ connection: DaemonConnection) async throws -> DaemonEnvironment {
        try await connection.send(SettingsCommands.CheckEnvironment())
    }
}

struct LocalOrbitActions: OrbitActions {
    let paths: AppPaths
    let clientPaths: AppPaths

    func removeSocket() async throws {
        guard FileManager.default.fileExists(atPath: paths.daemonSocket.path) else { return }
        try FileManager.default.removeItem(at: paths.daemonSocket)
    }

    func terminate(pid: Int32) async throws {
        try await OrbitProcess.terminate(pid: pid)
    }

    func start() async throws {
        try await LocalDaemon.start(paths)
    }

    func restart() async throws {
        let connection = try await LocalDaemon.open(paths, clientPaths: clientPaths)
        try await connection.client.waitUntilConnected(timeout: .seconds(120))
        try await LocalDaemon.restart(connection, paths)
    }

    func registerLaunchAgent() async throws -> LaunchAgentState {
        try await LocalDaemon.registerLaunchAgent()
    }

    func openLoginItemsSettings() async {
        await MainActor.run { SMAppService.openSystemSettingsLoginItems() }
    }

    func recordExit() async {
        OrbitExitLog(paths: paths).record()
    }
}
