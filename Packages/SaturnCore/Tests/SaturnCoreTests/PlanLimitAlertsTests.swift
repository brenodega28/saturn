import Foundation
import Synchronization
import Testing
@testable import SaturnCore

@MainActor
@Suite struct PlanLimitAlertsTests {
    static let start = UsageReportTests.date("2026-12-10T12:00:00Z")
    static let reset = UsageReportTests.date("2026-12-10T17:00:00Z")
    static let nextReset = UsageReportTests.date("2026-12-10T22:00:00Z")

    static func claudeSession(_ utilization: Double, resetsAt: Date? = reset) -> PlanLimits {
        PlanLimits(claude: PlanLimits.Claude(session: PlanLimits.Window(utilization: utilization, resetsAt: resetsAt)))
    }

    static func minutes(_ count: Double) -> Date {
        start.addingTimeInterval(count * 60)
    }

    static func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "plan-alerts-\(UUID().uuidString).json")
    }

    @Test func firesEachThresholdOncePerPeriodAndANewResetRearms() {
        let alerts = PlanLimitAlerts(url: nil)
        #expect(alerts.record(Self.claudeSession(10), now: Self.minutes(0)).isEmpty)
        #expect(alerts.record(Self.claudeSession(30), now: Self.minutes(5)).map { $0.threshold } == [25])
        #expect(alerts.record(Self.claudeSession(30), now: Self.minutes(10)).isEmpty)
        #expect(alerts.record(Self.claudeSession(55), now: Self.minutes(15)).map { $0.threshold } == [50])
        #expect(alerts.record(Self.claudeSession(80), now: Self.minutes(20)).map { $0.threshold } == [75])
        #expect(alerts.record(Self.claudeSession(90), now: Self.minutes(25)).isEmpty)

        let rearmed = alerts.record(Self.claudeSession(30, resetsAt: Self.nextReset), now: Self.minutes(30))
        #expect(rearmed.map { $0.threshold } == [25])
        #expect(alerts.alerts.map { $0.threshold } == [25, 50, 75, 25])
        #expect(Set(alerts.alerts.map(\.id)).count == 4)
    }

    @Test func aJumpPastSeveralThresholdsFiresOnlyTheHighest() throws {
        let alerts = PlanLimitAlerts(url: nil)
        alerts.record(Self.claudeSession(10), now: Self.minutes(0))
        let fired = alerts.record(Self.claudeSession(80), now: Self.minutes(5))
        #expect(fired.count == 1)
        let alert = try #require(fired.first)
        #expect(alert.threshold == 75)
        #expect(alert.provider == "claude")
        #expect(alert.window == "session")
        #expect(alert.utilization == 80)
        #expect(alert.resetsAt == Self.reset)
        #expect(alert.id == "claude-session-75-\(Int(Self.reset.timeIntervalSince1970))")
        #expect(alerts.record(Self.claudeSession(60), now: Self.minutes(10)).isEmpty)
    }

    @Test func aRestartFromPersistedStateDoesNotRefire() {
        let url = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = PlanLimitAlerts(url: url)
        #expect(first.record(Self.claudeSession(55), now: Self.minutes(0)).map { $0.threshold } == [50])

        let restarted = PlanLimitAlerts(url: url)
        #expect(restarted.alerts.map { $0.threshold } == [50])
        #expect(restarted.record(Self.claudeSession(55), now: Self.minutes(5)).isEmpty)
        #expect(restarted.record(Self.claudeSession(30), now: Self.minutes(10)).isEmpty)
        #expect(restarted.record(Self.claudeSession(76), now: Self.minutes(15)).map { $0.threshold } == [75])
    }

    @Test func providersAndWindowsAreIndependent() {
        let alerts = PlanLimitAlerts(url: nil)
        let limits = PlanLimits(
            claude: PlanLimits.Claude(
                session: PlanLimits.Window(utilization: 30, resetsAt: Self.reset),
                week: PlanLimits.Window(utilization: 52, resetsAt: Self.nextReset)
            ),
            antigravity: AntigravityLimits(quotas: [
                AntigravityQuota(group: "Gemini Models", window: .fiveHour, remaining: 20, resetsAt: Self.reset),
                AntigravityQuota(group: "Claude and GPT models", window: .fiveHour, remaining: 90, resetsAt: Self.reset),
                AntigravityQuota(group: "Gemini Models", window: .weekly, remaining: 70, resetsAt: nil),
            ])
        )
        let fired = alerts.record(limits, now: Self.minutes(0))
        #expect(fired.map { "\($0.provider)/\($0.window)/\($0.threshold)" } == [
            "claude/session/25", "claude/week/50", "antigravity/session/75", "antigravity/week/25",
        ])
        #expect(fired.last?.id == "antigravity-week-25-none")

        var moreWeek = limits
        moreWeek.claude?.week?.utilization = 77
        #expect(alerts.record(moreWeek, now: Self.minutes(5)).map(\.id) == ["claude-week-75-\(Int(Self.nextReset.timeIntervalSince1970))"])
    }

    @Test func keepsOnlyTheLastDayOfAlerts() {
        let url = Self.temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let alerts = PlanLimitAlerts(url: url)
        alerts.record(Self.claudeSession(30), now: Self.minutes(0))
        alerts.record(Self.claudeSession(55), now: Self.minutes(60 * 23))
        #expect(alerts.alerts.map { $0.threshold } == [25, 50])
        alerts.record(Self.claudeSession(55), now: Self.minutes(60 * 24 + 1))
        #expect(alerts.alerts.map { $0.threshold } == [50])
        #expect(PlanLimitAlerts(url: url).alerts.map { $0.threshold } == [50])
    }

    @Test func forgetsFiredPeriodsNotSeenForOverAWeek() {
        let alerts = PlanLimitAlerts(url: nil)
        alerts.record(Self.claudeSession(30, resetsAt: nil), now: Self.minutes(0))
        alerts.record(PlanLimits(), now: Self.minutes(60 * 24 * 9))
        #expect(alerts.record(Self.claudeSession(30, resetsAt: nil), now: Self.minutes(60 * 24 * 9 + 5)).map { $0.threshold } == [25])
    }

    @Test func liveStateDecodesWithoutPlanAlerts() throws {
        let state = try ProtocolMessage.decoder.decode(LiveState.self, from: Data("{}".utf8))
        #expect(state.planAlerts.isEmpty)
        var live = LiveState()
        live.planAlerts = [PlanLimitAlert(provider: "claude", window: "week", threshold: 50, utilization: 51, resetsAt: Self.reset, at: Self.start)]
        let data = try ProtocolMessage.encoder.encode(live)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let alert = try #require((json["planAlerts"] as? [[String: Any]])?.first)
        #expect(alert["id"] as? String == "claude-week-50-\(Int(Self.reset.timeIntervalSince1970))")
        #expect(alert["resetsAt"] as? String == "2026-12-10T17:00:00Z")
        #expect(alert["at"] as? String == "2026-12-10T12:00:00Z")
        #expect(try ProtocolMessage.decoder.decode(LiveState.self, from: data).planAlerts == live.planAlerts)
    }
}

final class Utilization: Sendable {
    let value = Mutex(10.0)
}

@MainActor
@Suite(.serialized) struct PlanLimitAlertsDaemonTests {
    func start(_ data: URL, utilization: Utilization) async throws -> SaturnHost {
        let options = HostOptions(
            processEnvironment: ["PATH": ToolLocator().searchPath, "HOME": NSHomeDirectory()],
            livePublishInterval: .milliseconds(50),
            runsBackgroundLoops: false,
            providerMode: .claudeSignIn,
            claudeLimits: {
                PlanLimits.Claude(session: PlanLimits.Window(utilization: utilization.value.withLock { $0 }, resetsAt: PlanLimitAlertsTests.reset))
            },
            antigravityLimits: { .notInstalledLimits },
            skipsInitialEnvironmentCheck: true,
            remoteAccessShutdownGrace: .milliseconds(100)
        )
        return try await SaturnHost.start(paths: AppPaths(root: data), secrets: InMemorySecretStore(), options: options)
    }

    @Test func theDaemonPublishesAlertsAndARestartDoesNotRepeatThem() async throws {
        let data = DaemonTestPaths.shortDirectory("pa")
        defer { try? FileManager.default.removeItem(at: data) }
        let utilization = Utilization()
        let host = try await start(data, utilization: utilization)
        let client = DaemonClient(
            transport: .socket(AppPaths(root: data).daemonSocket),
            replicasDirectory: data.appending(path: "client-replicas", directoryHint: .isDirectory)
        )
        client.start()
        try await client.waitUntilConnected()

        for (value, expected) in [(10.0, [Int]()), (30, [25]), (55, [25, 50]), (80, [25, 50, 75])] {
            utilization.value.withLock { $0 = value }
            _ = try await client.send(UsageCommands.RefreshLimits())
            try await waitUntil { client.live.planAlerts.map { $0.threshold } == expected }
        }
        #expect(client.live.planAlerts.allSatisfy { $0.provider == "claude" && $0.window == "session" })
        client.stop()
        await host.stop()

        let restarted = try await start(data, utilization: utilization)
        #expect(restarted.live.planAlerts.map { $0.threshold } == [25, 50, 75])
        await restarted.planLimits.refresh()
        #expect(restarted.planAlerts.alerts.map { $0.threshold } == [25, 50, 75])
        #expect(restarted.live.planAlerts.map { $0.threshold } == [25, 50, 75])
        await restarted.stop()
    }
}

@Suite struct PlanLimitAlertNoticeTests {
    static let alert = PlanLimitAlert(
        provider: "claude", window: "week", threshold: 75, utilization: 76.4,
        resetsAt: UsageReportTests.date("2026-12-17T19:40:07Z"), at: UsageReportTests.date("2026-12-11T12:00:00Z")
    )

    @Test func titlesNameTheProviderWindowAndThreshold() {
        #expect(PlanLimitAlertNotice.title(Self.alert) == "Claude weekly limit at 75%")
        var session = Self.alert
        session.provider = "antigravity"
        session.window = "session"
        session.threshold = 25
        #expect(PlanLimitAlertNotice.title(session) == "Antigravity session limit at 25%")
    }

    @Test func bodyCarriesTheResetTime() {
        let body = PlanLimitAlertNotice.body(Self.alert, timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_US"))
        #expect(body.hasPrefix("76% used · resets Thu"))
        #expect(body.contains("7:40"))
        var noReset = Self.alert
        noReset.resetsAt = nil
        #expect(PlanLimitAlertNotice.body(noReset) == "76% used")
    }

    @Test func seenAlertsAreTakenOnceAndForgottenAfterRetention() throws {
        var seen = SeenPlanAlerts()
        let now = Self.alert.at
        #expect(seen.take([Self.alert], now: now).map(\.id) == [Self.alert.id])
        #expect(seen.take([Self.alert], now: now).isEmpty)
        #expect(seen.take([], now: now).isEmpty)
        let restored = try JSONDecoder().decode(SeenPlanAlerts.self, from: JSONEncoder().encode(seen))
        var reloaded = restored
        #expect(reloaded.take([Self.alert], now: now.addingTimeInterval(60)).isEmpty)
        _ = reloaded.take([], now: now.addingTimeInterval(SeenPlanAlerts.retention + 1))
        #expect(reloaded.seenAt.isEmpty)
    }
}
