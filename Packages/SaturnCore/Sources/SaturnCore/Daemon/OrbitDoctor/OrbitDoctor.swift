import Foundation

public protocol OrbitProbes: Sendable {
    var ownPID: Int32 { get }
    func socketFileExists() async -> Bool
    func isListening() async -> Bool
    func daemonPID() async -> Int32?
    func answersHello(timeout: Duration) async -> Bool
    func runningBuild() async -> DaemonBuild?
    func bundledBuild() async -> DaemonBuild?
    func busyCount() async -> Int
    func launchAgentState() async -> LaunchAgentState?
    func databaseHolderPIDs() async -> [Int32]
    func executableName(of pid: Int32) async -> String?
    func recentExits() async -> [Date]
    func logTail() async -> String
    func now() -> Date
}

public protocol OrbitActions: Sendable {
    func removeSocket() async throws
    func terminate(pid: Int32) async throws
    func start() async throws
    func restart() async throws
    func registerLaunchAgent() async throws -> LaunchAgentState
    func openLoginItemsSettings() async
    func recordExit() async
}

public enum OrbitDoctor {
    public struct Policy: Sendable {
        public var helloTimeout: Duration
        public var crashLimit: Int
        public var crashWindow: TimeInterval
        public var startupGrace: Duration
        public var startupPoll: Duration

        public init(helloTimeout: Duration = .seconds(10), crashLimit: Int = 3, crashWindow: TimeInterval = 180,
                    startupGrace: Duration = .seconds(30), startupPoll: Duration = .milliseconds(250)) {
            self.helloTimeout = helloTimeout
            self.crashLimit = crashLimit
            self.crashWindow = crashWindow
            self.startupGrace = startupGrace
            self.startupPoll = startupPoll
        }
    }

    public static let daemonExecutableName = "saturnd"
    public static let loginItemsGuidance = "Allow Saturn in System Settings > General > Login Items so Orbit can run in the background, then try again."

    public static func diagnose(probes: some OrbitProbes, policy: Policy = Policy()) async -> OrbitReport {
        var findings = OrbitFindings()
        var report = OrbitReport(checks: [], findings: findings)
        var listening = await probes.isListening()
        if !listening {
            (listening, findings.startingPIDs) = await waitForStartingDaemon(probes: probes, policy: policy)
        }
        let starting = findings.startingPIDs
        let socketExists = await probes.socketFileExists()
        let pid = listening ? await probes.daemonPID() : nil
        findings.daemonPID = pid

        if !starting.isEmpty {
            report.update(.staleSocket, .ok, "Left the socket alone while Orbit (pid \(pidList(starting))) starts.")
        } else {
            report.update(.staleSocket, socketExists && !listening ? .failed : .ok,
                          socketExists && !listening ? "The socket was left behind by an Orbit that’s no longer running." : "No leftover socket.")
        }

        var answers = false
        if !starting.isEmpty {
            report.update(.hung, .ok, "Orbit (pid \(pidList(starting))) is still starting up.")
        } else if listening {
            answers = await probes.answersHello(timeout: policy.helloTimeout)
            if answers {
                report.update(.hung, .ok, "Orbit\(pid.map { " (pid \($0))" } ?? "") answered.")
            } else if let pid, await isDaemon(pid, probes: probes) {
                findings.hungPID = pid
                report.update(.hung, .failed, "Orbit (pid \(pid)) didn’t answer within \(policy.helloTimeout.components.seconds) seconds.")
            } else {
                report.update(.hung, .failed, "Something on Orbit’s socket didn’t answer, and it isn’t a saturnd process Saturn can stop.")
            }
        } else {
            report.update(.hung, .ok, "Orbit isn’t running yet.")
        }
        findings.needsStart = starting.isEmpty && (!listening || findings.hungPID != nil)

        if listening, answers, let bundled = await probes.bundledBuild(), await probes.runningBuild() != bundled {
            let busy = await probes.busyCount()
            if busy == 0 {
                report.update(.outdatedBuild, .failed, "Orbit runs an older build than this app (\(bundled.shortHash)).")
            } else {
                findings.outdatedBusyCount = busy
                report.update(.outdatedBuild, .needsUser, "Orbit runs an older build, but \(busy) agent\(busy == 1 ? " is" : "s are") working, so it wasn’t restarted.")
            }
        } else {
            report.update(.outdatedBuild, .ok, listening ? "Orbit runs this app’s build." : "Orbit will start on this app’s build.")
        }

        let agentState = await probes.launchAgentState()
        report.update(.launchAgent, launchAgentStatus(agentState), launchAgentDetail(agentState))

        if !starting.isEmpty {
            report.update(.lockedDatabase, .needsUser, "Orbit (pid \(pidList(starting))) holds saturn.sqlite but hasn’t opened its socket after \(policy.startupGrace.components.seconds) seconds, so Saturn left it alone. Try again once it finishes starting.")
        } else if listening, pid == nil {
            report.update(.lockedDatabase, .needsUser, "Couldn’t identify the running Orbit’s pid, so Saturn left every process holding saturn.sqlite alone.")
        } else if !listening {
            report.update(.lockedDatabase, .ok, "No other Orbit holds saturn.sqlite.")
        } else {
            findings.lockingPIDs = await lockingPIDs(probes: probes, daemonPID: pid)
            report.update(.lockedDatabase, findings.lockingPIDs.isEmpty ? .ok : .failed,
                          findings.lockingPIDs.isEmpty ? "No other Orbit holds saturn.sqlite." : "Another Orbit (pid \(pidList(findings.lockingPIDs))) holds saturn.sqlite.")
        }

        let now = probes.now()
        let exits = await probes.recentExits().filter { now.timeIntervalSince($0) <= policy.crashWindow && $0 <= now }
        if exits.count >= policy.crashLimit {
            let tail = await probes.logTail()
            report.update(.crashLoop, .needsUser, "Orbit exited \(exits.count) times in the last \(Int(policy.crashWindow / 60)) minutes, so Saturn stopped restarting it.\(tail.isEmpty ? "" : "\n\(tail)")")
        } else {
            report.update(.crashLoop, .ok, "No repeated exits.")
        }

        report.findings = findings
        return report
    }

    public static func repair(_ report: OrbitReport, actions: some OrbitActions) async -> OrbitReport {
        var report = report
        await repairLaunchAgent(&report, actions: actions)
        guard !report.isCrashLooping else { return report }

        for pid in report.findings.lockingPIDs {
            do {
                try await actions.terminate(pid: pid)
                report.update(.lockedDatabase, .fixed, "Stopped another Orbit (pid \(pid)) that held saturn.sqlite.")
            } catch {
                report.update(.lockedDatabase, .failed, "Couldn’t stop the Orbit (pid \(pid)) holding saturn.sqlite: \(error.localizedDescription)")
            }
        }

        if report.status(of: .staleSocket) == .failed {
            await actions.recordExit()
            do {
                try await actions.removeSocket()
                report.update(.staleSocket, .fixed, "Removed the socket left by an Orbit that had stopped, and started it again.")
            } catch {
                report.update(.staleSocket, .failed, "Couldn’t remove the leftover socket: \(error.localizedDescription)")
                return report
            }
        }

        if let pid = report.findings.hungPID {
            do {
                try await actions.terminate(pid: pid)
                report.update(.hung, .fixed, "Orbit (pid \(pid)) stopped answering, so Saturn stopped it and started it again.")
            } catch {
                report.update(.hung, .failed, "Orbit (pid \(pid)) isn’t answering and couldn’t be stopped: \(error.localizedDescription)")
                return report
            }
        }

        if report.findings.needsStart {
            await start(&report, actions: actions)
        } else if report.status(of: .outdatedBuild) == .failed {
            do {
                try await actions.restart()
                report.update(.outdatedBuild, .fixed, "Restarted Orbit on this app’s build.")
            } catch {
                report.update(.outdatedBuild, .failed, "Couldn’t restart Orbit on this app’s build: \(error.localizedDescription)")
                report.findings.startError = error.localizedDescription
            }
        }
        return report
    }

    private static func start(_ report: inout OrbitReport, actions: some OrbitActions) async {
        do {
            try await actions.start()
        } catch {
            await actions.recordExit()
            report.findings.startError = error.localizedDescription
            for kind in [OrbitCheck.Kind.staleSocket, .hung] where report.status(of: kind) == .fixed {
                report.update(kind, .failed, "\(report.check(kind)?.detail ?? "") Orbit didn’t start again.")
            }
        }
    }

    private static func repairLaunchAgent(_ report: inout OrbitReport, actions: some OrbitActions) async {
        switch report.status(of: .launchAgent) {
        case .failed:
            do {
                let state = try await actions.registerLaunchAgent()
                if state == .requiresApproval { await actions.openLoginItemsSettings() }
                report.update(.launchAgent, state == .enabled ? .fixed : launchAgentStatus(state),
                              state == .enabled ? "Registered Orbit’s login item again." : launchAgentDetail(state))
            } catch {
                report.update(.launchAgent, .failed, "Couldn’t register Orbit’s login item: \(error.localizedDescription)")
            }
        case .needsUser:
            await actions.openLoginItemsSettings()
        default:
            break
        }
    }

    static func launchAgentStatus(_ state: LaunchAgentState?) -> OrbitCheck.Status {
        switch state {
        case nil, .enabled: .ok
        case .notRegistered, .notFound: .failed
        case .requiresApproval: .needsUser
        }
    }

    static func launchAgentDetail(_ state: LaunchAgentState?) -> String {
        switch state {
        case nil: "Not used for a custom data folder."
        case .enabled: "Orbit’s login item is on."
        case .notRegistered: "Orbit’s login item is off."
        case .notFound: "Orbit’s login item is missing."
        case .requiresApproval: loginItemsGuidance
        }
    }

    static func isDaemon(_ pid: Int32, probes: some OrbitProbes) async -> Bool {
        guard pid > 1, pid != probes.ownPID else { return false }
        return await probes.executableName(of: pid) == daemonExecutableName
    }

    static func waitForStartingDaemon(probes: some OrbitProbes, policy: Policy) async -> (listening: Bool, starting: [Int32]) {
        let deadline = ContinuousClock.now + policy.startupGrace
        while true {
            let starting = await lockingPIDs(probes: probes, daemonPID: nil)
            if starting.isEmpty { return (false, []) }
            if await probes.isListening() { return (true, []) }
            guard ContinuousClock.now < deadline else { return (false, starting) }
            try? await Task.sleep(for: policy.startupPoll)
        }
    }

    static func lockingPIDs(probes: some OrbitProbes, daemonPID: Int32?) async -> [Int32] {
        var pids: [Int32] = []
        for pid in Set(await probes.databaseHolderPIDs()).sorted() where pid != daemonPID {
            if await isDaemon(pid, probes: probes) { pids.append(pid) }
        }
        return pids
    }

    static func pidList(_ pids: [Int32]) -> String {
        pids.map(String.init).joined(separator: ", ")
    }
}
