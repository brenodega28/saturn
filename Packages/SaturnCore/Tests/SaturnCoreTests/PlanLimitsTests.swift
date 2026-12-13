import Foundation
import Security
import Synchronization
import Testing
@testable import SaturnCore

@Suite struct PlanLimitsTests {
    static let sample = PlanLimits(
        claude: PlanLimits.Claude(
            session: PlanLimits.Window(utilization: 27, resetsAt: UsageReportTests.date("2026-12-10T22:00:00Z")),
            week: PlanLimits.Window(utilization: 41.5, resetsAt: nil)
        ),
        antigravity: AntigravityLimits(quotas: [
            AntigravityQuota(group: "Gemini Models", window: .fiveHour, remaining: 1, resetsAt: UsageReportTests.date("2026-12-11T00:40:07Z")),
        ]),
        updatedAt: UsageReportTests.date("2026-12-10T12:00:00Z")
    )

    @Test func encodesTheDocumentedJSONShape() throws {
        let data = try ProtocolMessage.encoder.encode(Self.sample)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["updatedAt"] as? String == "2026-12-10T12:00:00Z")
        let claude = try #require(json["claude"] as? [String: Any])
        #expect(claude["needsSignIn"] as? Bool == false)
        let session = try #require(claude["session"] as? [String: Any])
        #expect(session["utilization"] as? Double == 27)
        #expect(session["resetsAt"] as? String == "2026-12-10T22:00:00Z")
        let antigravity = try #require(json["antigravity"] as? [String: Any])
        #expect(antigravity["notInstalled"] as? Bool == false)
        let quota = try #require((antigravity["quotas"] as? [[String: Any]])?.first)
        #expect(quota["group"] as? String == "Gemini Models")
        #expect(quota["window"] as? String == "fiveHour")
        #expect(quota["remaining"] as? Double == 1)
        #expect(quota["resetsAt"] as? String == "2026-12-11T00:40:07Z")
    }

    @Test func roundTripsAndToleratesMissingFlags() throws {
        let data = try ProtocolMessage.encoder.encode(Self.sample)
        #expect(try ProtocolMessage.decoder.decode(PlanLimits.self, from: data) == Self.sample)
        let sparse = try ProtocolMessage.decoder.decode(PlanLimits.self, from: Data(#"{"claude":{},"antigravity":{"quotas":[]}}"#.utf8))
        #expect(sparse.claude == PlanLimits.Claude())
        #expect(sparse.antigravity == AntigravityLimits())
    }

    @Test func liveStateCarriesSpendAndLimitsAndOlderStatesStillDecode() throws {
        var live = LiveState()
        live.spend = SpendSummary(weekUSD: 257, monthUSD: 900)
        live.planLimits = Self.sample
        live.mergeQueue = []
        live.startedAt = Date(timeIntervalSince1970: 1_800_000_200)
        let data = try ProtocolMessage.encode(.live(live))
        guard case .live(let decoded) = try ProtocolMessage.decode(data) else {
            Issue.record("Expected a live message")
            return
        }
        #expect(decoded == live)

        let older = try ProtocolMessage.decode(Data(LiveStateCompatibilityTests.olderDaemonLiveMessage.utf8))
        guard case .live(let olderLive) = older else {
            Issue.record("Expected a live message")
            return
        }
        #expect(olderLive.spend == nil)
        #expect(olderLive.planLimits == nil)
    }

    @Test func claudeWithoutATokenNeedsSignIn() async throws {
        let limits = try await PlanLimits.Claude.fetch(readToken: { nil }) { _ in
            Issue.record("Should not fetch without a token")
            return PlanUsage()
        }
        #expect(limits == .signedOut)
        let rejected = try await PlanLimits.Claude.fetch(readToken: { "t" }) { _ in throw PlanUsageError.unauthorized }
        #expect(rejected == .signedOut)
        let fetched = try await PlanLimits.Claude.fetch(readToken: { "t" }) { _ in
            PlanUsage(session: PlanUsageWindow(utilization: 12), week: nil)
        }
        #expect(fetched == PlanLimits.Claude(session: PlanLimits.Window(utilization: 12)))
        await #expect(throws: PlanUsageError.self) {
            try await PlanLimits.Claude.fetch(readToken: { "t" }) { _ in throw PlanUsageError.failed("down") }
        }
    }

    @Test func aKeychainErrorNeedsKeychainAccessNotSignIn() async throws {
        let limits = try await PlanLimits.Claude.fetch(readToken: { throw KeychainError(status: errSecInteractionNotAllowed) }) { _ in
            Issue.record("Should not fetch without a token")
            return PlanUsage()
        }
        #expect(limits == .keychainLocked)
        #expect(!limits.needsSignIn)
    }

    @Test func readsTheTokenWithTheSecurityToolAndTimesOut() async throws {
        let found = try AntigravityUsageTests.fakeAgy(#"[ "$1 $2 $3 $4" = "find-generic-password -s Claude Code-credentials -w" ] || exit 9; echo '{"claudeAiOauth":{"accessToken":"sk-ant-oat-x"}}'"#)
        let missing = try AntigravityUsageTests.fakeAgy("echo 'item could not be found' >&2; exit 44")
        let denied = try AntigravityUsageTests.fakeAgy("exit 51")
        let hung = try AntigravityUsageTests.fakeAgy("exec sleep 30")
        defer {
            for script in [found, missing, denied, hung] { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        }
        #expect(try await SecurityCommandTokenReader(executable: found).token() == "sk-ant-oat-x")
        #expect(try await SecurityCommandTokenReader(executable: missing).token() == nil)
        await #expect(throws: SecurityCommandTokenReader.Failure(exitCode: 51)) {
            try await SecurityCommandTokenReader(executable: denied).token()
        }
        let started = ContinuousClock.now
        await #expect(throws: AntigravityUsageError.self) {
            try await SecurityCommandTokenReader(executable: hung, timeout: .milliseconds(300)).token()
        }
        #expect(ContinuousClock.now - started < .seconds(5))
        let locked = try await PlanLimits.Claude.fetch(readToken: { try await SecurityCommandTokenReader(executable: denied).token() }) { _ in PlanUsage() }
        #expect(locked == .keychainLocked)
    }
}

@MainActor
@Suite struct PlanLimitsPollerTests {
    @Test func publishesBothProvidersAndKeepsTheLastValueWhenOneFails() async {
        let failClaude = Mutex(false)
        var published: [PlanLimits] = []
        let poller = PlanLimitsPoller(
            claude: {
                if failClaude.withLock({ $0 }) { throw PlanUsageError.failed("down") }
                return PlanLimits.Claude(session: PlanLimits.Window(utilization: 30))
            },
            antigravity: { AntigravityLimits(quotas: AntigravityUsage.parse(AntigravityUsageTests.realOutput)) },
            clock: { UsageReportTests.date("2026-12-10T12:00:00Z") }
        )
        poller.onChange = { published.append($0) }

        let first = await poller.refresh()
        #expect(first.claude?.session?.utilization == 30)
        #expect(first.antigravity?.quotas.count == 4)
        #expect(poller.consecutiveFailures == 0)
        #expect(poller.nextDelay == poller.pollInterval)

        failClaude.withLock { $0 = true }
        let second = await poller.refresh()
        #expect(second.claude?.session?.utilization == 30)
        #expect(poller.consecutiveFailures == 1)
        #expect(poller.nextDelay == poller.pollInterval * 2)
        _ = await poller.refresh()
        #expect(poller.nextDelay == poller.pollInterval * 4)
        #expect(published.count == 6)

        failClaude.withLock { $0 = false }
        _ = await poller.refresh()
        #expect(poller.consecutiveFailures == 0)
    }

    @Test func backoffIsCapped() async {
        let poller = PlanLimitsPoller(claude: { throw PlanUsageError.failed("down") }, antigravity: { throw AntigravityUsageError.timedOut })
        for _ in 0..<12 { _ = await poller.refresh() }
        #expect(poller.nextDelay == PlanLimitsPoller.maximumBackoff)
        #expect(poller.limits?.claude == nil)
    }

    @Test func aHungAntigravityTimesOutWithoutLosingClaude() async throws {
        let agy = try AntigravityUsageTests.fakeAgy("exec sleep 30")
        defer { try? FileManager.default.removeItem(at: agy.deletingLastPathComponent()) }
        let poller = PlanLimitsPoller(
            claude: { PlanLimits.Claude(week: PlanLimits.Window(utilization: 5)) },
            antigravity: { try await AntigravityUsage.fetch(agy: agy, environment: [:], timeout: .milliseconds(300)) }
        )
        let limits = await poller.refresh()
        #expect(limits.claude?.week?.utilization == 5)
        #expect(limits.antigravity == nil)
        #expect(poller.consecutiveFailures == 1)
    }

    @Test func aHungClaudeDoesNotHoldBackAntigravity() async throws {
        var published: [PlanLimits] = []
        let poller = PlanLimitsPoller(
            claude: {
                try await Task.sleep(for: .seconds(30))
                return PlanLimits.Claude()
            },
            antigravity: { AntigravityLimits(quotas: AntigravityUsage.parse(AntigravityUsageTests.realOutput)) },
            providerTimeout: .milliseconds(300)
        )
        poller.onChange = { published.append($0) }
        let started = ContinuousClock.now
        let limits = await poller.refresh()
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(published.first?.antigravity?.quotas.count == 4)
        #expect(published.first?.claude == nil)
        #expect(limits.antigravity?.quotas.count == 4)
        #expect(poller.consecutiveFailures == 1)
    }
}

@Suite struct SpendSummaryTests {
    @Test func summarisesTheWeekAndMonthWithTheUsagePeriodStarts() throws {
        let database = try AppDatabase.inMemory()
        let calendar = UsageReportTests.calendar()
        let now = UsageReportTests.date("2026-10-22T12:00:00Z")
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/shopfront"))
        for (cost, at) in [(6.0, "2026-10-19T09:00:00Z"), (9, "2026-10-02T09:00:00Z"), (2, "2026-10-21T09:00:00Z"), (100, "2026-09-30T09:00:00Z")] {
            try database.record(UsageEntry(projectId: project.id!, model: "claude-sonnet-5-5", costUSD: cost, recordedAt: UsageReportTests.date(at)))
        }
        let summary = try database.spendSummary(at: now, calendar: calendar)
        #expect(summary == SpendSummary(weekUSD: 8, monthUSD: 17))
        #expect(summary.weekUSD == (try database.spend(since: UsagePeriod.week.start(at: now, calendar: calendar)!)))
    }

    @Test func sumsEveryMacIncludingOfflineOnes() {
        let macs = [
            MacSpend(id: "local", name: "This Mac", spend: SpendSummary()),
            MacSpend(id: "remote", name: "SSH · studio", spend: SpendSummary(weekUSD: 257, monthUSD: 410)),
            MacSpend(id: "old", name: "SSH · old", spend: SpendSummary(weekUSD: 3, monthUSD: 9), isOffline: true),
        ]
        #expect(MacSpend.total(macs) == SpendSummary(weekUSD: 260, monthUSD: 419))
        #expect(MacSpend.total([]) == SpendSummary())
    }

    @Test func resolvesLiveLastKnownAndReplicaValues() {
        let live = SpendSummary(weekUSD: 5, monthUSD: 6)
        let last = SpendSummary(weekUSD: 1, monthUSD: 2)
        let replica = SpendSummary(weekUSD: 9, monthUSD: 9)
        #expect(MacSpend.resolve(live: live, lastKnown: last, isConnected: true) { replica } == (live, false))
        #expect(MacSpend.resolve(live: nil, lastKnown: last, isConnected: false) { replica } == (last, true))
        #expect(MacSpend.resolve(live: nil, lastKnown: nil, isConnected: true) { replica } == (replica, false))
        #expect(MacSpend.resolve(live: nil, lastKnown: nil, isConnected: false) { replica } == (replica, true))
    }
}

@MainActor
@Suite(.serialized) struct PlanLimitsDaemonTests {
    @Test func theDaemonPublishesSpendAndLimitsAndRefreshesOnCommand() async throws {
        let data = DaemonTestPaths.shortDirectory("pl")
        let polls = Mutex(0)
        let options = HostOptions(
            processEnvironment: ["PATH": ToolLocator().searchPath, "HOME": NSHomeDirectory()],
            livePublishInterval: .milliseconds(50),
            runsBackgroundLoops: false,
            providerMode: .claudeSignIn,
            claudeLimits: {
                let count = polls.withLock { $0 += 1; return $0 }
                return PlanLimits.Claude(session: PlanLimits.Window(utilization: Double(count * 10)))
            },
            antigravityLimits: { .signedOut },
            skipsInitialEnvironmentCheck: true,
            remoteAccessShutdownGrace: .milliseconds(100)
        )
        let host = try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
        let client = DaemonClient(
            transport: .socket(AppPaths(root: data).daemonSocket),
            replicasDirectory: data.appending(path: "client-replicas", directoryHint: .isDirectory)
        )
        defer { try? FileManager.default.removeItem(at: data) }
        client.start()
        try await client.waitUntilConnected()

        try await waitUntil { client.live.spend == SpendSummary() }
        #expect(client.live.planLimits == nil)

        let project = try host.database.openProject(at: URL(fileURLWithPath: "/tmp/spend-project"))
        try host.database.record(UsageEntry(projectId: project.id!, model: "claude-sonnet-5-5", costUSD: 257, recordedAt: .now))
        host.runtime.usageDidChange()
        try await waitUntil { client.live.spend?.weekUSD == 257 && client.live.spend?.monthUSD == 257 }

        let limits = try await client.send(UsageCommands.RefreshLimits())
        #expect(limits.claude?.session?.utilization == 10)
        #expect(limits.antigravity?.needsSignIn == true)
        try await waitUntil { client.live.planLimits?.claude?.session?.utilization == 10 }

        let again = try await client.send(UsageCommands.RefreshLimits())
        #expect(again.claude?.session?.utilization == 20)

        client.stop()
        await host.stop()
    }
}

@Suite struct PlanLimitsDisplayTests {
    @Test func groupsQuotasByGroupInOrder() {
        let groups = PlanLimitsDisplay.groups(AntigravityUsage.parse(AntigravityUsageTests.realOutput))
        #expect(groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        #expect(groups[0].fiveHour?.remaining == 1)
        #expect(groups[0].weekly?.remaining == 74)
        #expect(groups[1].weekly?.resetsAt == nil)
    }

    @Test func formatsPercentsAndResets() {
        let utc = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        #expect(PlanLimitsDisplay.used(PlanLimits.Window(utilization: 41.6)) == "42% used")
        #expect(PlanLimitsDisplay.left(AntigravityQuota(group: "g", window: .weekly, remaining: 74)) == "74% left")
        #expect(PlanLimitsDisplay.resets(nil, showsDay: false) == nil)
        let reset = PlanLimitsDisplay.resets(UsageReportTests.date("2026-12-17T19:40:07Z"), showsDay: true, timeZone: utc, locale: locale)
        #expect(reset?.hasPrefix("resets Thu") == true)
        #expect(reset?.contains("7:40") == true)
    }
}
