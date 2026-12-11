import Foundation
import Testing
@testable import SaturnCore

@Suite struct AntigravityUsageTests {
    static let realOutput = """
    Gemini Models\tWeekly Limit Remaining\t74%\t2026-12-17T19:40:07Z
    Gemini Models\tFive Hour Limit Remaining\t1%\t2026-12-11T00:40:07Z
    Claude and GPT models\tWeekly Limit Remaining\t100%\t
    Claude and GPT models\tFive Hour Limit Remaining\t100%\t

    """

    @Test func parsesTheRealAgyUsageOutput() {
        let quotas = AntigravityUsage.parse(Self.realOutput)
        #expect(quotas == [
            AntigravityQuota(group: "Gemini Models", window: .weekly, remaining: 74, resetsAt: UsageReportTests.date("2026-12-17T19:40:07Z")),
            AntigravityQuota(group: "Gemini Models", window: .fiveHour, remaining: 1, resetsAt: UsageReportTests.date("2026-12-11T00:40:07Z")),
            AntigravityQuota(group: "Claude and GPT models", window: .weekly, remaining: 100, resetsAt: nil),
            AntigravityQuota(group: "Claude and GPT models", window: .fiveHour, remaining: 100, resetsAt: nil),
        ])
    }

    @Test func skipsUnknownWindowsBlankAndGarbageLines() {
        let output = """

        Gemini Models\tMonthly Limit Remaining\t50%\t2026-12-17T19:40:07Z
        not a quota line at all
        Gemini Models\tWeekly Limit Remaining\tlots\t
        \t\t\t
        Gemini Models\tWeekly Limit Remaining\t12.5%
        """
        #expect(AntigravityUsage.parse(output) == [AntigravityQuota(group: "Gemini Models", window: .weekly, remaining: 12.5)])
    }

    @Test func readsThePercentWithOrWithoutTheSign() {
        #expect(AntigravityUsage.percent("74%") == 74)
        #expect(AntigravityUsage.percent("0") == 0)
        #expect(AntigravityUsage.percent("%") == nil)
    }

    @Test func classifiesTheCommandResult() {
        func result(_ code: Int32, _ output: String, _ error: String = "") -> CommandResult {
            CommandResult(exitCode: code, standardOutput: output, standardError: error)
        }
        #expect(AntigravityUsage.limits(from: result(0, Self.realOutput)).quotas.count == 4)
        #expect(AntigravityUsage.limits(from: result(1, Self.realOutput)) == .signedOut)
        #expect(AntigravityUsage.limits(from: result(0, "  \n")) == .signedOut)
        #expect(AntigravityUsage.limits(from: result(0, "Please run agy login first")) == .signedOut)
        #expect(AntigravityUsage.limits(from: result(0, "nothing to report")) == AntigravityLimits())
    }

    @Test func aMissingAgyIsNotInstalled() async throws {
        let limits = try await AntigravityUsage.fetch(agy: nil, environment: [:])
        #expect(limits == .notInstalledLimits)
        let missing = try await AntigravityUsage.fetch(agy: URL(fileURLWithPath: "/nonexistent/agy"), environment: [:])
        #expect(missing.notInstalled)
    }

    @Test func runsAFakeAgyAndParsesItsOutput() async throws {
        let agy = try Self.fakeAgy("printf 'Gemini Models\\tWeekly Limit Remaining\\t74%%\\t2026-12-17T19:40:07Z\\n'")
        defer { try? FileManager.default.removeItem(at: agy.deletingLastPathComponent()) }
        let limits = try await AntigravityUsage.fetch(agy: agy, environment: [:])
        #expect(limits.quotas.map(\.remaining) == [74])
        #expect(!limits.needsSignIn)
    }

    @Test func aLoggedOutAgyNeedsSignIn() async throws {
        let agy = try Self.fakeAgy("echo 'Not signed in. Run agy login.' >&2; exit 1")
        defer { try? FileManager.default.removeItem(at: agy.deletingLastPathComponent()) }
        #expect(try await AntigravityUsage.fetch(agy: agy, environment: [:]) == .signedOut)
    }

    @Test func aHungAgyIsKilledAtTheTimeout() async throws {
        let agy = try Self.fakeAgy("echo $$ > \"$(dirname \"$0\")/pid\"; exec sleep 30")
        defer { try? FileManager.default.removeItem(at: agy.deletingLastPathComponent()) }
        let clock = ContinuousClock()
        let started = clock.now
        await #expect(throws: AntigravityUsageError.timedOut) {
            try await AntigravityUsage.fetch(agy: agy, environment: [:], timeout: .milliseconds(500))
        }
        #expect(clock.now - started < .seconds(5))
        let pidText = try String(contentsOf: agy.deletingLastPathComponent().appending(path: "pid"), encoding: .utf8)
        let pid = try #require(Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        try await waitUntil(timeout: .seconds(5)) { kill(pid, 0) != 0 }
    }

    @Test @MainActor func aHungAgyDoesNotBlockTheMainActor() async throws {
        let agy = try Self.fakeAgy("exec sleep 30")
        defer { try? FileManager.default.removeItem(at: agy.deletingLastPathComponent()) }
        let fetch = Task { @MainActor in try? await AntigravityUsage.fetch(agy: agy, environment: [:], timeout: .milliseconds(250)) }
        var ticks = 0
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(15))
            ticks += 1
        }
        #expect(ticks == 8)
        _ = await fetch.value
    }

    static func fakeAgy(_ body: String) throws -> URL {
        let directory = DaemonTestPaths.shortDirectory("agy")
        let script = directory.appending(path: "agy")
        try "#!/bin/sh\n\(body)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}
