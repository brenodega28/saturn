import Foundation

public enum MemoryPressure: String, Codable, Sendable, Hashable {
    case normal, warn, critical
}

public enum HostHealthLevel: String, Codable, Sendable, Hashable, Comparable {
    case green, amber, red

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .green: 0
        case .amber: 1
        case .red: 2
        }
    }
}

public struct HostHealthSample: Codable, Sendable, Hashable {
    public var cpuPercent: Double
    public var load1: Double
    public var load5: Double
    public var cores: Int
    public var memoryPercent: Double
    public var memoryPressure: MemoryPressure
    public var diskPercent: Double
    public var diskFreeBytes: Int64
    public var sampledAt: Date

    public init(
        cpuPercent: Double = 0, load1: Double = 0, load5: Double = 0, cores: Int = 1, memoryPercent: Double = 0,
        memoryPressure: MemoryPressure = .normal, diskPercent: Double = 0, diskFreeBytes: Int64 = 0, sampledAt: Date = .now
    ) {
        self.cpuPercent = cpuPercent
        self.load1 = load1
        self.load5 = load5
        self.cores = cores
        self.memoryPercent = memoryPercent
        self.memoryPressure = memoryPressure
        self.diskPercent = diskPercent
        self.diskFreeBytes = diskFreeBytes
        self.sampledAt = sampledAt
    }
}

public struct HostHealth: Codable, Sendable, Hashable {
    public static let staleAfter: TimeInterval = 30
    public static let sustainedLoadWindow: TimeInterval = 5 * 60
    public static let criticalDiskFreeBytes: Int64 = 10_000_000_000

    public var cpuPercent: Double
    public var load1: Double
    public var load5: Double
    public var cores: Int
    public var memoryPercent: Double
    public var memoryPressure: MemoryPressure
    public var diskPercent: Double
    public var diskFreeBytes: Int64
    public var level: HostHealthLevel
    public var problems: [String]
    public var sampledAt: Date
    public var offlineSince: Date?

    private enum CodingKeys: String, CodingKey {
        case cpuPercent, load1, load5, cores, memoryPercent, memoryPressure, diskPercent, diskFreeBytes, level, problems, sampledAt
    }

    public init(sample: HostHealthSample, history: [HostHealthSample] = []) {
        cpuPercent = sample.cpuPercent
        load1 = sample.load1
        load5 = sample.load5
        cores = sample.cores
        memoryPercent = sample.memoryPercent
        memoryPressure = sample.memoryPressure
        diskPercent = sample.diskPercent
        diskFreeBytes = sample.diskFreeBytes
        sampledAt = sample.sampledAt
        (level, problems) = Self.status(sample: sample, history: history, now: sample.sampledAt)
    }

    public static func offline(since: Date) -> HostHealth {
        var health = HostHealth(sample: HostHealthSample(sampledAt: since))
        health.level = .red
        health.problems = ["Offline since \(clockTime(since))"]
        health.offlineSince = since
        return health
    }

    public static func shown(reported: HostHealth?, isConnected: Bool, disconnectedAt: Date?, now: Date = .now) -> HostHealth? {
        if !isConnected { return offline(since: disconnectedAt ?? reported?.sampledAt ?? now) }
        guard let reported else { return nil }
        if now.timeIntervalSince(reported.sampledAt) > staleAfter { return offline(since: reported.sampledAt) }
        return reported
    }

    public var isOffline: Bool { offlineSince != nil }

    public var summary: String {
        if isOffline { return "Offline" }
        let ram = Self.percent(memoryPercent) + (memoryPressure == .normal ? "" : " (pressure)")
        return "CPU \(Self.percent(cpuPercent)) · Load \(Self.loadText(load1))/\(cores) · RAM \(ram) · Disk \(Self.percent(diskPercent))"
    }

    public var wrappingSummary: String {
        summary.components(separatedBy: " · ").map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " · ")
    }

    public var hoverLines: [String] { problems.isEmpty ? ["Healthy"] : problems }

    public static func status(sample: HostHealthSample, history: [HostHealthSample], now: Date) -> (level: HostHealthLevel, problems: [String]) {
        var level = HostHealthLevel.green
        var problems: [String] = []
        func flag(_ problemLevel: HostHealthLevel, _ problem: String) {
            level = max(level, problemLevel)
            problems.append(problem)
        }
        if isDiskCritical(sample) {
            flag(.red, diskProblem(sample))
        } else if sample.diskPercent >= 85 {
            flag(.amber, diskProblem(sample))
        }
        switch sample.memoryPressure {
        case .critical: flag(.red, "Memory pressure: critical")
        case .warn: flag(.amber, "Memory pressure: warning")
        case .normal: break
        }
        if let since = overloadedSince(sample: sample, history: history), now.timeIntervalSince(since) >= sustainedLoadWindow {
            let minutes = Int(now.timeIntervalSince(since) / 60)
            flag(.amber, "Load \(loadText(sample.load1)) on \(sample.cores) cores for \(minutes) min")
        } else if sample.load1 >= Double(max(sample.cores, 1)) {
            flag(.amber, "Load \(loadText(sample.load1)) on \(sample.cores) cores")
        }
        return (level, problems)
    }

    static func isDiskCritical(_ sample: HostHealthSample) -> Bool {
        sample.diskPercent >= 95 || (sample.diskPercent > 0 && sample.diskFreeBytes < criticalDiskFreeBytes)
    }

    static func overloadedSince(sample: HostHealthSample, history: [HostHealthSample]) -> Date? {
        func isOverloaded(_ entry: HostHealthSample) -> Bool { entry.load1 > 2 * Double(max(entry.cores, 1)) }
        guard isOverloaded(sample) else { return nil }
        var since = sample.sampledAt
        for entry in history.reversed() where entry.sampledAt < sample.sampledAt {
            guard isOverloaded(entry) else { break }
            since = entry.sampledAt
        }
        return since
    }

    private static func diskProblem(_ sample: HostHealthSample) -> String {
        "Disk \(percent(sample.diskPercent)) used (\(bytesText(sample.diskFreeBytes)) free)"
    }

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func loadText(_ load: Double) -> String {
        load >= 10 ? "\(Int(load.rounded()))" : String(format: "%.1f", load)
    }

    static func bytesText(_ bytes: Int64) -> String {
        let gigabytes = Double(bytes) / 1_000_000_000
        if gigabytes >= 1 { return "\(Int(gigabytes.rounded())) GB" }
        return "\(Int((Double(bytes) / 1_000_000).rounded())) MB"
    }

    static func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
