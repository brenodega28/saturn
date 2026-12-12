import Foundation

public struct RunningAgent: Sendable, Hashable {
    public var id: Int64
    public var name: String
    public var role: String
    public var project: String
    public var activity: String
    public var processID: Int32?
    public var fallbackStart: Date

    public init(id: Int64, name: String, role: String, project: String, activity: String, processID: Int32?, fallbackStart: Date) {
        self.id = id
        self.name = name
        self.role = role
        self.project = project
        self.activity = activity
        self.processID = processID
        self.fallbackStart = fallbackStart
    }
}

public enum MachineDetailBuilder {
    public static let activeStages: Set<ChatStage> = [.readyToMerge, .queuedToMerge, .needsYou, .stuck, .building, .inReview]

    public struct Parts: Sendable {
        public var name: String
        public var facts: MachineFacts
        public var health: HostHealth
        public var network: MachineNetwork
        public var memoryTopApp: MachineApp?
        public var history: [HealthPoint]
        public var projects: [MachineProject]
        public var agents: [RunningAgent]
        public var processes: [Int32: ProcessStats]
        public var tools: [MachineTool]
        public var diagnostics: DiagnosticsReport?
        public var saturnVersion: String
        public var daemonVersion: String
        public var now: Date

        public init(
            name: String, facts: MachineFacts, health: HostHealth, network: MachineNetwork, memoryTopApp: MachineApp? = nil,
            history: [HealthPoint] = [], projects: [MachineProject] = [], agents: [RunningAgent] = [], processes: [Int32: ProcessStats] = [:],
            tools: [MachineTool] = [], diagnostics: DiagnosticsReport? = nil, saturnVersion: String = SaturnProtocol.buildVersion,
            daemonVersion: String = SaturnProtocol.displayVersion(build: .own), now: Date = .now
        ) {
            self.name = name
            self.facts = facts
            self.health = health
            self.network = network
            self.memoryTopApp = memoryTopApp
            self.history = history
            self.projects = projects
            self.agents = agents
            self.processes = processes
            self.tools = tools
            self.diagnostics = diagnostics
            self.saturnVersion = saturnVersion
            self.daemonVersion = daemonVersion
            self.now = now
        }
    }

    public static func build(_ parts: Parts) -> MachineDetail {
        var network = parts.network
        network.interface = interfaceName(network.interface, names: parts.facts.interfaceNames)
        return MachineDetail(
            name: parts.name, kind: parts.facts.kind, status: status(of: parts.health), model: parts.facts.model, os: parts.facts.os,
            uptimeSeconds: parts.facts.bootedAt.map { max(0, parts.now.timeIntervalSince($0)) } ?? 0,
            saturnVersion: parts.saturnVersion, daemonVersion: parts.daemonVersion, health: parts.health, network: network, memoryTopApp: parts.memoryTopApp,
            history: Array(HealthHistory(points: parts.history, now: parts.now).points),
            projects: parts.projects, agents: parts.agents.map { agent(for: $0, processes: parts.processes, now: parts.now) },
            tools: parts.tools, diagnostics: parts.diagnostics
        )
    }

    public static func status(of health: HostHealth) -> MachineDetail.Status {
        if health.isOffline { return MachineDetail.Status(level: .offline, text: "Offline") }
        let level: MachineDetail.Level = switch health.level {
        case .green: .green
        case .amber: .amber
        case .red: .red
        }
        guard level != .green, let problem = health.problems.first else { return MachineDetail.Status(level: .green, text: "Online") }
        return MachineDetail.Status(level: level, text: "Online · \(label(of: problem, level: level))")
    }

    static func label(of problem: String, level: MachineDetail.Level) -> String {
        if problem.hasPrefix("Disk") { return level == .red ? "Disk full" : "Disk low" }
        if problem.hasPrefix("Memory") { return "RAM high" }
        if problem.hasPrefix("Load") { return "CPU busy" }
        return problem
    }

    static func interfaceName(_ bsd: String, names: [String: String]) -> String {
        guard !bsd.isEmpty else { return "No network" }
        return names[bsd] ?? bsd
    }

    static func agent(for running: RunningAgent, processes: [Int32: ProcessStats], now: Date) -> MachineAgent {
        let stats = running.processID.flatMap { processes[$0] }
        return MachineAgent(
            id: running.id, name: running.name, role: running.role, project: running.project, activity: running.activity,
            cpuPercent: stats?.cpuPercent ?? 0, memoryBytes: stats?.memoryBytes ?? 0,
            startedAt: stats.map { now.addingTimeInterval(-$0.elapsed) } ?? running.fallbackStart
        )
    }

    public static func dockerProjects(_ projects: [Project]) -> Int {
        projects.filter { project in
            [project.settings.setupScript, project.settings.runCommand].contains { $0.localizedCaseInsensitiveContains("docker") }
        }.count
    }

    public static func branch(of repository: URL) -> String {
        guard let head = try? String(contentsOf: repository.appending(path: ".git/HEAD"), encoding: .utf8) else { return "" }
        let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref: refs/heads/") { return String(line.dropFirst("ref: refs/heads/".count)) }
        return String(line.prefix(7))
    }
}

public enum MachineReport {
    public static func text(detail: MachineDetail, now: Date = .now) -> String {
        var lines = [
            "Saturn machine report · \(detail.name)",
            "\(detail.status.text) · \(detail.connection.text) · \(detail.model) · \(detail.os) · Saturn \(detail.saturnVersion) · daemon \(detail.daemonVersion)",
            "",
        ]
        guard let report = detail.diagnostics else {
            lines.append("Diagnostics haven’t run on this machine yet.")
            return lines.joined(separator: "\n")
        }
        let when = ISO8601DateFormatter().string(from: report.startedAt)
        let duration = report.durationText.isEmpty ? "" : " · \(report.durationText)"
        lines.append("Diagnostics \(when)\(duration) · \(report.isRunning ? "still running" : report.outcome)")
        for check in report.checks {
            lines.append("\(marker(check.state)) \(check.name)\(check.result.map { " — \($0)" } ?? "")")
            if let note = check.note { lines.append("    \(note)") }
        }
        lines.append("")
        lines.append("Installed tools")
        for tool in detail.tools {
            lines.append("  \(tool.name): \(tool.displayVersion)")
        }
        return lines.joined(separator: "\n")
    }

    static func marker(_ state: DiagnosticCheck.State) -> String {
        switch state {
        case .ok: "[ok]  "
        case .warn: "[warn]"
        case .fail: "[fail]"
        case .running: "[…]   "
        case .waiting: "[ ]   "
        }
    }
}
