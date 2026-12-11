import Foundation

public struct MachineDiagnostics: Sendable {
    public enum ClaudeState: Sendable, Hashable {
        case missing
        case notSignedIn(problem: String)
        case signedIn(account: String?)
    }

    public struct Input: Sendable {
        public var claude: ClaudeState
        public var projectFolders: [URL]
        public var health: HostHealth?
        public var memoryBytes: Int64
        public var dockerProjects: Int

        public init(claude: ClaudeState, projectFolders: [URL], health: HostHealth?, memoryBytes: Int64, dockerProjects: Int) {
            self.claude = claude
            self.projectFolders = projectFolders
            self.health = health
            self.memoryBytes = memoryBytes
            self.dockerProjects = dockerProjects
        }
    }

    public static let checks: [(id: String, name: String)] = [
        ("connection", "Connection"),
        ("claude", "Claude CLI signed in"),
        ("git", "Git identity"),
        ("worktrees", "Worktree folders writable"),
        ("disk", "Free disk space"),
        ("memory", "Memory headroom"),
        ("ports", "Ports for app previews"),
        ("clock", "Clock in sync"),
        ("docker", "Docker"),
    ]

    public static let previewPorts = 3000...3029
    public static let memoryWarnPercent: Double = 80
    public static let clockToleranceSeconds: Double = 2

    public let probe: any MachineProbe
    public let input: Input

    public init(probe: any MachineProbe, input: Input) {
        self.probe = probe
        self.input = input
    }

    public static func pending(startedAt: Date) -> DiagnosticsReport {
        DiagnosticsReport(state: .running, startedAt: startedAt, checks: checks.map { DiagnosticCheck(id: $0.id, name: $0.name) })
    }

    public func run(startedAt: Date = .now, progress: @Sendable (DiagnosticsReport) async -> Void = { _ in }) async -> DiagnosticsReport {
        var report = Self.pending(startedAt: startedAt)
        let clock = ContinuousClock.now
        for index in report.checks.indices {
            report.checks[index].state = .running
            await progress(report)
            report.checks[index] = await evaluate(report.checks[index])
        }
        report.state = .done
        let elapsed = ContinuousClock.now - clock
        report.durationMs = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        await progress(report)
        return report
    }

    public func evaluate(_ check: DiagnosticCheck) async -> DiagnosticCheck {
        var check = check
        let outcome: Outcome = switch check.id {
        case "connection": .ok("Local · no SSH needed")
        case "claude": claude()
        case "git": await git()
        case "worktrees": await worktrees()
        case "disk": disk()
        case "memory": await memory()
        case "ports": await ports()
        case "clock": await clock()
        case "docker": await docker()
        default: .ok("")
        }
        check.state = outcome.state
        check.result = outcome.result
        check.note = outcome.note
        check.fix = outcome.fix.map(DiagnosticFix.init)
        return check
    }

    struct Outcome {
        var state: DiagnosticCheck.State
        var result: String
        var note: String?
        var fix: MachineFixID?

        static func ok(_ result: String) -> Outcome { Outcome(state: .ok, result: result) }
        static func warn(_ result: String, _ note: String, fix: MachineFixID? = nil) -> Outcome { Outcome(state: .warn, result: result, note: note, fix: fix) }
        static func fail(_ result: String, _ note: String) -> Outcome { Outcome(state: .fail, result: result, note: note) }
    }

    func claude() -> Outcome {
        switch input.claude {
        case .missing: .fail("missing", "Install Claude Code on this machine, then run claude once and log in.")
        case .notSignedIn(let problem): .warn("not signed in", problem)
        case .signedIn(let account): .ok(account ?? "Signed in")
        }
    }

    func git() async -> Outcome {
        guard let identity = await probe.gitIdentity() else {
            return .warn("not set", "Commits need a name and email. Run git config --global user.name and user.email on this machine.")
        }
        return .ok(identity)
    }

    func worktrees() async -> Outcome {
        guard !input.projectFolders.isEmpty else { return .ok("No projects yet") }
        var blocked: [String] = []
        for folder in input.projectFolders {
            let crew = folder.appending(path: ".crew", directoryHint: .isDirectory)
            let target = FileManager.default.fileExists(atPath: crew.path) ? crew : folder
            if await !probe.isWritable(target) { blocked.append(target.path) }
        }
        let count = input.projectFolders.count
        guard blocked.isEmpty else {
            return .warn("\(blocked.count) not writable", "Saturn can’t create worktrees in \(blocked.joined(separator: ", ")). Check the folder’s owner and permissions.")
        }
        return .ok(".crew/ in \(count) \(count == 1 ? "project" : "projects")")
    }

    func disk() -> Outcome {
        guard let health = input.health else { return .warn("unknown", "Saturn hasn’t sampled this machine’s disk yet. Run diagnostics again in a minute.") }
        let free = MachineFormat.bytes(health.diskFreeBytes)
        if HostHealth.isDiskCritical(HostHealthSample(diskPercent: health.diskPercent, diskFreeBytes: health.diskFreeBytes)) {
            return .fail(free, "The disk is almost full. Builds and new worktrees will fail until you free some space.")
        }
        if health.diskPercent >= 85 {
            return .warn(free, "The disk is \(Int(health.diskPercent.rounded()))% full. Builds and worktrees may fail as it fills up.")
        }
        return .ok(free)
    }

    func memory() async -> Outcome {
        guard let health = input.health else { return .warn("unknown", "Saturn hasn’t sampled this machine’s memory yet. Run diagnostics again in a minute.") }
        let free = Int64(Double(input.memoryBytes) * max(0, 100 - health.memoryPercent) / 100)
        let result = "\(MachineFormat.bytes(free)) free"
        guard health.memoryPercent >= Self.memoryWarnPercent || health.memoryPressure != .normal else { return .ok(result) }
        let top = await probe.topMemoryApps(limit: 1).first
        let usage = top.map { " \($0.name) is using \(MachineFormat.bytes($0.bytes))." } ?? ""
        return .warn(result, "Workers may slow down when memory goes past 80%.\(usage)", fix: .showTopApps)
    }

    func ports() async -> Outcome {
        let busy = await probe.busyPorts(in: Self.previewPorts)
        let range = "\(Self.previewPorts.lowerBound)–\(Self.previewPorts.upperBound)"
        guard !busy.isEmpty else { return .ok("\(range) free") }
        let list = busy.prefix(5).map(String.init).joined(separator: ", ") + (busy.count > 5 ? "…" : "")
        return .warn("\(busy.count) in use", "Ports \(list) are taken by other apps. App previews use \(range), so stop what holds them if previews fail to start.")
    }

    func clock() async -> Outcome {
        guard let offset = await probe.clockOffset() else {
            return .warn("couldn’t check", "Saturn couldn’t reach time.apple.com to compare clocks. Check the network.")
        }
        let text = "off by \(String(format: "%.1f", abs(offset))) s"
        guard abs(offset) <= Self.clockToleranceSeconds else {
            return .warn(text, "A wrong clock breaks sign-in and git timestamps. Turn on Set time automatically in System Settings › General › Date & Time.")
        }
        return .ok(text)
    }

    func docker() async -> Outcome {
        let projects = input.dockerProjects
        let need = projects == 1 ? "One project lists" : "\(projects) projects list"
        switch await probe.docker() {
        case .running(let version):
            return .ok(version)
        case .notRunning:
            let note = projects > 0 ? "\(need) Docker in their setup command. Start Docker Desktop or remove it from setup." : "Docker Desktop is installed but not running. Start it if your projects need it."
            return .warn("not running", note, fix: .openDocker)
        case .missing:
            guard projects > 0 else { return .ok("not installed") }
            return .warn("missing", "\(need) Docker in their setup command. Install Docker Desktop or remove it from setup.")
        }
    }
}
