import Foundation

@MainActor
public final class PlanLimitsPoller {
    public typealias ClaudeFetch = @MainActor () async throws -> PlanLimits.Claude
    public typealias AntigravityFetch = @MainActor () async throws -> AntigravityLimits

    public static let interval: Duration = .seconds(5 * 60)
    public static let maximumBackoff: Duration = .seconds(60 * 60)

    public private(set) var limits: PlanLimits?
    public private(set) var consecutiveFailures = 0
    public var onChange: (@MainActor (PlanLimits) -> Void)?

    private let claude: ClaudeFetch
    private let antigravity: AntigravityFetch
    private let interval: Duration
    private let clock: @MainActor () -> Date
    private var loop: Task<Void, Never>?
    private var inFlight: Task<PlanLimits, Never>?

    public init(
        claude: @escaping ClaudeFetch,
        antigravity: @escaping AntigravityFetch,
        interval: Duration = PlanLimitsPoller.interval,
        clock: @escaping @MainActor () -> Date = { .now }
    ) {
        self.claude = claude
        self.antigravity = antigravity
        self.interval = interval
        self.clock = clock
    }

    public var isRunning: Bool { loop != nil }

    public var nextDelay: Duration {
        guard consecutiveFailures > 0 else { return interval }
        let factor = 1 << min(consecutiveFailures, 8)
        return min(interval * factor, max(Self.maximumBackoff, interval))
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                _ = await self.refresh()
                try? await Task.sleep(for: self.nextDelay)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    @discardableResult
    public func refresh() async -> PlanLimits {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.poll() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func poll() async -> PlanLimits {
        async let claudeResult = Self.attempt(claude)
        async let antigravityResult = Self.attempt(antigravity)
        let (claude, antigravity) = await (claudeResult, antigravityResult)
        var next = limits ?? PlanLimits(updatedAt: clock())
        var failed = false
        switch claude {
        case .success(let value): next.claude = value
        case .failure: failed = true
        }
        switch antigravity {
        case .success(let value): next.antigravity = value
        case .failure: failed = true
        }
        consecutiveFailures = failed ? consecutiveFailures + 1 : 0
        next.updatedAt = clock()
        limits = next
        onChange?(next)
        return next
    }

    private static func attempt<Value: Sendable>(_ fetch: @MainActor () async throws -> Value) async -> Result<Value, Error> {
        do {
            return .success(try await fetch())
        } catch {
            return .failure(error)
        }
    }
}
