import Foundation

public struct MachineFacts: Sendable, Hashable {
    public var kind: MachineDetail.Kind
    public var model: String
    public var memoryBytes: Int64
    public var os: String
    public var bootedAt: Date?
    public var interfaceNames: [String: String]

    public init(kind: MachineDetail.Kind, model: String, memoryBytes: Int64, os: String, bootedAt: Date?, interfaceNames: [String: String] = [:]) {
        self.kind = kind
        self.model = model
        self.memoryBytes = memoryBytes
        self.os = os
        self.bootedAt = bootedAt
        self.interfaceNames = interfaceNames
    }
}

public struct ProcessStats: Sendable, Hashable {
    public var cpuPercent: Double
    public var memoryBytes: Int64
    public var elapsed: TimeInterval

    public init(cpuPercent: Double, memoryBytes: Int64, elapsed: TimeInterval) {
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.elapsed = elapsed
    }
}

public enum DockerStatus: Sendable, Hashable {
    case missing
    case notRunning(version: String?)
    case running(version: String)
}

public protocol MachineProbe: Sendable {
    func facts() async -> MachineFacts
    func toolVersion(_ name: String) async -> String?
    func docker() async -> DockerStatus
    func processes(_ pids: [Int32]) async -> [Int32: ProcessStats]
    func topMemoryApps(limit: Int) async -> [MachineApp]
    func diskUsage(of url: URL) async -> Int64?
    func gitIdentity() async -> String?
    func isWritable(_ url: URL) async -> Bool
    func busyPorts(in range: ClosedRange<Int>) async -> [Int]
    func clockOffset() async -> Double?
    func openDocker() async throws
}

public enum MachineTools {
    public static let names = ["Claude CLI", "git", "Node", "Python", "uv", "pnpm", "Docker"]

    static let commands: [String: (tool: String, arguments: [String])] = [
        "Claude CLI": ("claude", ["--version"]),
        "git": ("git", ["--version"]),
        "Node": ("node", ["--version"]),
        "Python": ("python3", ["--version"]),
        "uv": ("uv", ["--version"]),
        "pnpm": ("pnpm", ["--version"]),
    ]

    public static func collect(using probe: any MachineProbe) async -> [MachineTool] {
        await withTaskGroup(of: (Int, MachineTool).self) { group in
            for (index, name) in names.enumerated() {
                group.addTask {
                    if name == "Docker" { return (index, tool(docker: await probe.docker())) }
                    let version = await probe.toolVersion(name)
                    return (index, MachineTool(name: name, version: version, state: version == nil ? .missing : .ok))
                }
            }
            var tools: [(Int, MachineTool)] = []
            for await entry in group { tools.append(entry) }
            return tools.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    static func tool(docker: DockerStatus) -> MachineTool {
        switch docker {
        case .missing: MachineTool(name: "Docker", state: .missing)
        case .notRunning(let version): MachineTool(name: "Docker", version: version, state: .notRunning)
        case .running(let version): MachineTool(name: "Docker", version: version, state: .ok)
        }
    }

    public static func version(in output: String) -> String? {
        output.firstMatch(of: /\d+(?:\.\d+)+/).map { String($0.output) }
    }
}
