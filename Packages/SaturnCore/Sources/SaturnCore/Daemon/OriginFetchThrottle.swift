import Foundation

@MainActor
public final class OriginFetchThrottle {
    public struct Fetch: Sendable, Hashable {
        public var at: Date
        public var error: String?
    }

    public static let interval: TimeInterval = 60
    var now: @Sendable () -> Date = { .now }
    private var fetches: [Int64: Fetch] = [:]

    func fetchIfDue(projectId: Int64, _ fetch: () async -> String?) async -> Fetch {
        let now = now()
        if let last = fetches[projectId], now.timeIntervalSince(last.at) < Self.interval { return last }
        fetches[projectId] = Fetch(at: now, error: nil)
        let done = Fetch(at: now, error: await fetch())
        fetches[projectId] = done
        return done
    }

    func invalidate(projectId: Int64) {
        fetches[projectId] = nil
    }
}
