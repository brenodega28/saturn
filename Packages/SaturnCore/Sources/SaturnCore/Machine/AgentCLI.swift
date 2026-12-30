import Foundation

public struct AgentCLI: Codable, Sendable, Hashable {
    public enum Provider: String, Codable, Sendable, Hashable, CaseIterable {
        case claude
        case antigravity

        public var name: String {
            switch self {
            case .claude: "Claude Code"
            case .antigravity: "Antigravity"
            }
        }

        public var command: String {
            switch self {
            case .claude: "claude"
            case .antigravity: "agy"
            }
        }

        public init(_ provider: AgentProvider) {
            switch provider {
            case .claude: self = .claude
            case .antigravity: self = .antigravity
            }
        }
    }

    public enum State: String, Codable, Sendable, Hashable {
        case idle
        case checking
        case updating
        case failed
    }

    public var provider: Provider
    public var name: String
    public var installedVersion: String?
    public var latestVersion: String?
    public var updateAvailable: Bool
    public var state: State
    public var error: String?
    public var checkedAt: Date?

    public init(
        provider: Provider, name: String? = nil, installedVersion: String? = nil, latestVersion: String? = nil,
        updateAvailable: Bool = false, state: State = .idle, error: String? = nil, checkedAt: Date? = nil
    ) {
        self.provider = provider
        self.name = name ?? provider.name
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.updateAvailable = updateAvailable
        self.state = state
        self.error = error
        self.checkedAt = checkedAt
    }

    mutating func recomputeUpdateAvailable() {
        guard let installed = installedVersion.flatMap(AgentCLIVersion.init),
              let latest = latestVersion.flatMap(AgentCLIVersion.init) else {
            updateAvailable = false
            return
        }
        updateAvailable = latest > installed
    }
}

public struct AgentCLIInstall: Sendable, Hashable {
    public var provider: AgentCLI.Provider
    public var executable: URL

    public init(provider: AgentCLI.Provider, executable: URL) {
        self.provider = provider
        self.executable = executable
    }
}

public struct AgentCLIVersion: Sendable, Comparable, CustomStringConvertible {
    public let numbers: [Int]
    public let prerelease: [String]

    public init?(_ output: String) {
        guard let core = MachineTools.version(in: output), let range = output.range(of: core) else { return nil }
        numbers = core.split(separator: ".").compactMap { Int($0) }
        let suffix = output[range.upperBound...].prefixMatch(of: /-([0-9A-Za-z]+(?:\.[0-9A-Za-z]+)*)/)
        prerelease = suffix.map { $0.1.split(separator: ".").map(String.init) } ?? []
    }

    public static func display(in output: String) -> String? {
        AgentCLIVersion(output)?.description
    }

    public var description: String {
        let core = numbers.map(String.init).joined(separator: ".")
        return prerelease.isEmpty ? core : core + "-" + prerelease.joined(separator: ".")
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        compare(lhs, rhs) == .orderedSame
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        compare(lhs, rhs) == .orderedAscending
    }

    static func compare(_ lhs: Self, _ rhs: Self) -> ComparisonResult {
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left < right ? .orderedAscending : .orderedDescending }
        }
        return comparePrerelease(lhs.prerelease, rhs.prerelease)
    }

    static func comparePrerelease(_ lhs: [String], _ rhs: [String]) -> ComparisonResult {
        if lhs.isEmpty || rhs.isEmpty {
            if lhs.isEmpty == rhs.isEmpty { return .orderedSame }
            return lhs.isEmpty ? .orderedDescending : .orderedAscending
        }
        for (left, right) in zip(lhs, rhs) where left != right {
            switch (Int(left), Int(right)) {
            case let (l?, r?): return l < r ? .orderedAscending : .orderedDescending
            case (.some, nil): return .orderedAscending
            case (nil, .some): return .orderedDescending
            case (nil, nil): return left < right ? .orderedAscending : .orderedDescending
            }
        }
        if lhs.count == rhs.count { return .orderedSame }
        return lhs.count < rhs.count ? .orderedAscending : .orderedDescending
    }
}
