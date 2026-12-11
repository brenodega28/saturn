import Foundation

public struct HealthHistory: Sendable, Hashable {
    public static let capacity = 120
    public static let window: TimeInterval = 3600
    public static let spacing: TimeInterval = 30

    public private(set) var points: [HealthPoint] = []

    public init(points: [HealthPoint] = [], now: Date = .now) {
        self.points = points.sorted { $0.at < $1.at }
        prune(now: now)
    }

    public func isDue(at date: Date) -> Bool {
        guard let last = points.last else { return true }
        return date.timeIntervalSince(last.at) >= Self.spacing - 1
    }

    public mutating func append(_ point: HealthPoint) {
        points.append(point)
        prune(now: point.at)
    }

    public mutating func prune(now: Date) {
        points.removeAll { now.timeIntervalSince($0.at) > Self.window }
        if points.count > Self.capacity { points.removeFirst(points.count - Self.capacity) }
    }

    public func recent(now: Date = .now) -> [HealthPoint] {
        points.filter { now.timeIntervalSince($0.at) <= Self.window }
    }
}

public struct HealthHistoryStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load(now: Date = .now) -> HealthHistory {
        guard let data = try? Data(contentsOf: url),
              let points = try? CommandCoding.decoder.decode([HealthPoint].self, from: data) else { return HealthHistory(now: now) }
        return HealthHistory(points: points, now: now)
    }

    public func save(_ history: HealthHistory) {
        guard let data = try? CommandCoding.encoder.encode(history.points) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
