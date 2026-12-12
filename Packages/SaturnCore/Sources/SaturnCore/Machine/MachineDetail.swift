import Foundation

public struct MachineDetail: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case laptop, desktop, server
    }

    public enum Level: String, Codable, Sendable, Hashable {
        case green, amber, red, offline
    }

    public struct Status: Codable, Sendable, Hashable {
        public var level: Level
        public var text: String

        public init(level: Level, text: String) {
            self.level = level
            self.text = text
        }
    }

    public struct Connection: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable, Hashable {
            case local, ssh
        }

        public var kind: Kind
        public var text: String

        public init(kind: Kind, text: String) {
            self.kind = kind
            self.text = text
        }

        public static let thisMac = Connection(kind: .local, text: "This Mac")
    }

    public var name: String
    public var kind: Kind
    public var status: Status
    public var connection: Connection
    public var model: String
    public var os: String
    public var uptimeSeconds: Double
    public var saturnVersion: String
    public var daemonVersion: String
    public var daemonUpdateAvailable: Bool?
    public var latencyMs: Double?
    public var health: HostHealth
    public var network: MachineNetwork
    public var memoryTopApp: MachineApp?
    public var history: [HealthPoint]
    public var projects: [MachineProject]
    public var agents: [MachineAgent]
    public var tools: [MachineTool]
    public var diagnostics: DiagnosticsReport?

    public init(
        name: String, kind: Kind, status: Status, connection: Connection = .thisMac, model: String, os: String, uptimeSeconds: Double,
        saturnVersion: String, daemonVersion: String = "", daemonUpdateAvailable: Bool? = nil, latencyMs: Double? = nil, health: HostHealth, network: MachineNetwork, memoryTopApp: MachineApp? = nil,
        history: [HealthPoint] = [], projects: [MachineProject] = [], agents: [MachineAgent] = [], tools: [MachineTool] = [],
        diagnostics: DiagnosticsReport? = nil
    ) {
        self.name = name
        self.kind = kind
        self.status = status
        self.connection = connection
        self.model = model
        self.os = os
        self.uptimeSeconds = uptimeSeconds
        self.saturnVersion = saturnVersion
        self.daemonVersion = daemonVersion
        self.daemonUpdateAvailable = daemonUpdateAvailable
        self.latencyMs = latencyMs
        self.health = health
        self.network = network
        self.memoryTopApp = memoryTopApp
        self.history = history
        self.projects = projects
        self.agents = agents
        self.tools = tools
        self.diagnostics = diagnostics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(Kind.self, forKey: .kind)
        status = try c.decode(Status.self, forKey: .status)
        connection = try c.decode(Connection.self, forKey: .connection)
        model = try c.decode(String.self, forKey: .model)
        os = try c.decode(String.self, forKey: .os)
        uptimeSeconds = try c.decode(Double.self, forKey: .uptimeSeconds)
        saturnVersion = try c.decode(String.self, forKey: .saturnVersion)
        daemonVersion = try c.decodeIfPresent(String.self, forKey: .daemonVersion) ?? ""
        daemonUpdateAvailable = try c.decodeIfPresent(Bool.self, forKey: .daemonUpdateAvailable)
        latencyMs = try c.decodeIfPresent(Double.self, forKey: .latencyMs)
        health = try c.decode(HostHealth.self, forKey: .health)
        network = try c.decode(MachineNetwork.self, forKey: .network)
        memoryTopApp = try c.decodeIfPresent(MachineApp.self, forKey: .memoryTopApp)
        history = try c.decode([HealthPoint].self, forKey: .history)
        projects = try c.decode([MachineProject].self, forKey: .projects)
        agents = try c.decode([MachineAgent].self, forKey: .agents)
        tools = try c.decode([MachineTool].self, forKey: .tools)
        diagnostics = try c.decodeIfPresent(DiagnosticsReport.self, forKey: .diagnostics)
    }

    public var isOffline: Bool { status.level == .offline }

    public var isRemovable: Bool { connection.kind == .ssh }

    public func offline() -> MachineDetail {
        var detail = self
        detail.status = Status(level: .offline, text: "Offline")
        detail.latencyMs = nil
        return detail
    }

    public func reached(overSSH destination: String, identityFile: String?, latencyMs: Double?) -> MachineDetail {
        var detail = self
        detail.connection = Connection(kind: .ssh, text: identityFile.map { "SSH · key \($0)" } ?? "SSH · \(destination)")
        detail.latencyMs = latencyMs
        if detail.kind == .desktop { detail.kind = .server }
        return detail
    }
}

public struct MachineNetwork: Codable, Sendable, Hashable {
    public var interface: String
    public var inBytesPerSec: Double
    public var outBytesPerSec: Double

    public init(interface: String, inBytesPerSec: Double = 0, outBytesPerSec: Double = 0) {
        self.interface = interface
        self.inBytesPerSec = inBytesPerSec
        self.outBytesPerSec = outBytesPerSec
    }

    public var totalBytesPerSec: Double { inBytesPerSec + outBytesPerSec }
}

public struct MachineApp: Codable, Sendable, Hashable {
    public var name: String
    public var bytes: Int64

    public init(name: String, bytes: Int64) {
        self.name = name
        self.bytes = bytes
    }
}

public struct HealthPoint: Codable, Sendable, Hashable {
    public var at: Date
    public var cpu: Double
    public var memory: Double
    public var disk: Double
    public var netBytesPerSec: Double

    public init(at: Date, cpu: Double, memory: Double, disk: Double, netBytesPerSec: Double) {
        self.at = at
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.netBytesPerSec = netBytesPerSec
    }
}

public struct MachineProject: Codable, Sendable, Hashable, Identifiable {
    public struct ChatRef: Codable, Sendable, Hashable {
        public var stage: String
        public init(stage: String) { self.stage = stage }
    }

    public struct WorkerRef: Codable, Sendable, Hashable {
        public var role: String
        public init(role: String) { self.role = role }
    }

    public var id: Int64
    public var name: String
    public var path: String
    public var branch: String
    public var chats: [ChatRef]
    public var workers: [WorkerRef]
    public var diskBytes: Int64

    public init(id: Int64, name: String, path: String, branch: String, chats: [ChatRef] = [], workers: [WorkerRef] = [], diskBytes: Int64 = 0) {
        self.id = id
        self.name = name
        self.path = path
        self.branch = branch
        self.chats = chats
        self.workers = workers
        self.diskBytes = diskBytes
    }
}

public struct MachineAgent: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var role: String
    public var project: String
    public var activity: String
    public var cpuPercent: Double
    public var memoryBytes: Int64
    public var startedAt: Date

    public init(id: Int64, name: String, role: String, project: String, activity: String, cpuPercent: Double, memoryBytes: Int64, startedAt: Date) {
        self.id = id
        self.name = name
        self.role = role
        self.project = project
        self.activity = activity
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.startedAt = startedAt
    }
}

public struct MachineTool: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable, Hashable {
        case ok, missing, notRunning
    }

    public var name: String
    public var version: String?
    public var state: State

    public init(name: String, version: String? = nil, state: State) {
        self.name = name
        self.version = version
        self.state = state
    }

    public var displayVersion: String {
        switch state {
        case .ok: version ?? "installed"
        case .missing: "missing"
        case .notRunning: "not running"
        }
    }
}

public struct MachineFixResult: Codable, Sendable, Hashable {
    public var topApps: [MachineApp]?

    public init(topApps: [MachineApp]? = nil) {
        self.topApps = topApps
    }
}

public struct MachineReportText: Codable, Sendable, Hashable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}
