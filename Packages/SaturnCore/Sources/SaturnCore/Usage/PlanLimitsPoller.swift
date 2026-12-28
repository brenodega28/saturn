import Foundation

@MainActor
public final class PlanLimitsPoller {
    public typealias ClaudeFetch = @MainActor () async throws -> PlanLimits.Claude
    public typealias AntigravityFetch = @MainActor () async throws -> AntigravityLimits

    public static let interval: Duration = .seconds(5 * 60)
    public static let busyInterval: Duration = .seconds(60)
    public static let maximumBackoff: Duration = .seconds(60 * 60)
    public static let providerTimeout: Duration = .seconds(60)

    public private(set) var limits: PlanLimits?
    public private(set) var consecutiveFailures = 0
    public private(set) var guards: [PlanLimitGuard] = []
    public var onChange: (@MainActor (PlanLimits) -> Void)?
    public var onGuardsChange: (@MainActor ([PlanLimitGuard]) -> Void)?
    public var threshold = PlanLimitGuard.defaultThreshold {
        didSet { updateGuards() }
    }

    private let claude: ClaudeFetch
    private let antigravity: AntigravityFetch
    private let interval: Duration
    private let busyInterval: Duration
    private let providerTimeout: Duration
    private let clock: @MainActor () -> Date
    private var loop: Task<Void, Never>?
    private var inFlight: Task<PlanLimits, Never>?

    public init(
        claude: @escaping ClaudeFetch,
        antigravity: @escaping AntigravityFetch,
        interval: Duration = PlanLimitsPoller.interval,
        busyInterval: Duration = PlanLimitsPoller.busyInterval,
        providerTimeout: Duration = PlanLimitsPoller.providerTimeout,
        clock: @escaping @MainActor () -> Date = { .now }
    ) {
        self.claude = claude
        self.antigravity = antigravity
        self.interval = interval
        self.busyInterval = busyInterval
        self.providerTimeout = providerTimeout
        self.clock = clock
    }

    public var isRunning: Bool { loop != nil }

    public var pollInterval: Duration {
        PlanLimitGuard.maxUtilization(limits) >= PlanLimitGuard.busyUtilization ? min(busyInterval, interval) : interval
    }

    public var nextDelay: Duration {
        let base = pollInterval
        guard consecutiveFailures > 0 else { return base }
        let factor = 1 << min(consecutiveFailures, 8)
        return min(base * factor, max(Self.maximumBackoff, base))
    }

    var delayUntilNextCheck: Duration {
        let now = clock()
        let resets = guards.compactMap(\.resetsAt).filter { $0 > now }.map { $0.timeIntervalSince(now) + 1 }
        guard let soonest = resets.min() else { return nextDelay }
        return min(nextDelay, .seconds(soonest))
    }

    private var hasGuardReading = false

    private var currentGuards: [PlanLimitGuard] {
        let now = clock()
        return limits.map { PlanLimitGuard.tripped(limits: $0, threshold: threshold) }?.filter { !$0.isCleared(now: now, threshold: threshold) } ?? []
    }

    public func updateGuards() {
        let next = currentGuards
        let isFirstReading = limits != nil && !hasGuardReading
        guard next != guards || isFirstReading else { return }
        hasGuardReading = hasGuardReading || limits != nil
        guards = next
        onGuardsChange?(next)
    }

    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                _ = await self.refresh()
                try? await Task.sleep(for: self.delayUntilNextCheck)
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

    @discardableResult
    public func refreshNow() async -> PlanLimits {
        if let inFlight { _ = await inFlight.value }
        return await refresh()
    }

    private enum Outcome {
        case claude(Result<PlanLimits.Claude, Error>)
        case antigravity(Result<AntigravityLimits, Error>)
    }

    private func poll() async -> PlanLimits {
        var failed = false
        await withTaskGroup(of: Outcome.self) { group in
            group.addTask { .claude(await self.attempt(self.claude)) }
            group.addTask { .antigravity(await self.attempt(self.antigravity)) }
            for await outcome in group {
                var next = limits ?? PlanLimits(updatedAt: clock())
                switch outcome {
                case .claude(.success(let value)): next.claude = value
                case .antigravity(.success(let value)): next.antigravity = value
                case .claude(.failure), .antigravity(.failure): failed = true
                }
                next.updatedAt = clock()
                limits = next
                onChange?(next)
            }
        }
        consecutiveFailures = failed ? consecutiveFailures + 1 : 0
        updateGuards()
        return limits ?? PlanLimits(updatedAt: clock())
    }

    private func attempt<Value: Sendable>(_ fetch: @escaping @MainActor () async throws -> Value) async -> Result<Value, Error> {
        let deadline = providerTimeout
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let timer = Task {
                try await Task.sleep(for: deadline)
                once.resume(returning: .failure(PlanLimitsTimeoutError()))
            }
            Task { @MainActor in
                do {
                    once.resume(returning: .success(try await fetch()))
                } catch {
                    once.resume(returning: .failure(error))
                }
                timer.cancel()
            }
        }
    }
}

public struct PlanLimitsTimeoutError: Error, Sendable {}
