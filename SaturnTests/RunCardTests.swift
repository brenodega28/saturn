import AppKit
import Foundation
import SaturnCore
import Testing
@testable import Saturn

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func instance(
    _ state: AppInstanceState,
    name: String = "api",
    branch: String? = "main",
    ports: [Int] = [],
    startedAt: Date? = nil,
    exitCode: Int32? = nil,
    error: String? = nil,
    memory: Int64? = nil,
    lastLog: AppLogLine? = nil
) -> AppInstance {
    AppInstance(
        projectId: 1, name: name, command: "npm run dev", directory: "/tmp/\(name)", branch: branch, state: state, ports: ports,
        startedAt: startedAt, exitCode: exitCode, error: error, memoryBytes: memory, lastLog: lastLog
    )
}

private func line(_ text: String, secondsAgo: TimeInterval = 0) -> AppLogLine {
    AppLogLine(date: now.addingTimeInterval(-secondsAgo), text: text, isError: false)
}

struct RunCardSummaryTests {
    @Test func titlePrefersRunningThenStartingThenCrashed() {
        #expect(RunCardSummary([instance(.running), instance(.failed)]).title == "Running 1 app")
        #expect(RunCardSummary([instance(.running), instance(.running), instance(.starting)]).title == "Running 2 apps")
        #expect(RunCardSummary([instance(.starting), instance(.failed)]).title == "Starting 1 app")
        #expect(RunCardSummary([instance(.starting), instance(.starting)]).title == "Starting 2 apps")
        #expect(RunCardSummary([instance(.failed), instance(.stopped)]).title == "An app crashed")
        #expect(RunCardSummary([instance(.stopped)]).title == "Nothing running")
    }

    @Test func subtitleLeavesOutZeroCountsAndNamesTheMachine() {
        let all = RunCardSummary([instance(.running), instance(.starting), instance(.failed), instance(.stopped)])
        #expect(all.subtitle(host: nil) == "1 running · 1 starting · 1 crashed · 1 stopped · on this Mac")
        #expect(RunCardSummary([instance(.running)]).subtitle(host: "studio") == "1 running · on studio")
    }

    @Test func toneIsTheWorstState() {
        #expect(RunCardSummary([instance(.running), instance(.starting), instance(.failed)]).tone == .stuck)
        #expect(RunCardSummary([instance(.starting), instance(.running), instance(.stopped)]).tone == .done)
        #expect(RunCardSummary([instance(.starting), instance(.stopped)]).tone == .build)
        #expect(RunCardSummary([instance(.stopped)]).tone == .idle)
    }

    @Test func stopAllNeedsAnOpenCardAndMoreThanOneLiveApp() {
        let two = RunCardSummary([instance(.running), instance(.starting)])
        #expect(two.showsStopAll(isOpen: true))
        #expect(!two.showsStopAll(isOpen: false))
        #expect(!RunCardSummary([instance(.running), instance(.failed), instance(.stopped)]).showsStopAll(isOpen: true))
    }
}

struct RunCardTextTests {
    @Test func labelsTheState() {
        #expect(RunCardText.stateLabel(instance(.running)) == "Running")
        #expect(RunCardText.stateLabel(instance(.starting)) == "Starting…")
        #expect(RunCardText.stateLabel(instance(.stopped)) == "Stopped")
        #expect(RunCardText.stateLabel(instance(.failed, exitCode: 1)) == "Crashed · exit 1")
        #expect(RunCardText.stateLabel(instance(.failed, error: "No such file")) == "Crashed")
    }

    @Test func metaShowsWhatTheInstanceHas() {
        let running = instance(.running, startedAt: now.addingTimeInterval(-245), memory: 128 * 1_048_576)
        #expect(RunCardText.meta(running, now: now) == [.branch("main"), .text("up 4m"), .text("128 MB")])
        #expect(RunCardText.meta(instance(.running, branch: nil), now: now) == [])
        #expect(RunCardText.meta(instance(.starting, startedAt: now.addingTimeInterval(-18)), now: now) == [.branch("main"), .text("started 18s ago")])
        #expect(RunCardText.meta(instance(.stopped, lastLog: line("bye", secondsAgo: 7200)), now: now) == [.branch("main"), .text("last output 2h ago")])
        #expect(RunCardText.meta(instance(.failed), now: now) == [.branch("main")])
    }

    @Test func formatsAgesAndMemory() {
        #expect(RunCardText.age(from: now, to: now.addingTimeInterval(-5)) == "0s")
        #expect(RunCardText.age(from: now, to: now.addingTimeInterval(59)) == "59s")
        #expect(RunCardText.age(from: now, to: now.addingTimeInterval(3599)) == "59m")
        #expect(RunCardText.age(from: now, to: now.addingTimeInterval(200_000)) == "2d")
        #expect(RunCardText.logAge(from: now, to: now.addingTimeInterval(2)) == "now")
        #expect(RunCardText.logAge(from: now, to: now.addingTimeInterval(240)) == "4m ago")
        #expect(RunCardText.memory(1_610_612_736) == "1.5 GB")
        #expect(RunCardText.url(port: 5173)?.absoluteString == "http://localhost:5173")
    }

    @Test func logStripPrefersTheErrorWhenACrashHasNoExitCode() {
        let launchFailure = instance(.failed, error: "No such file", lastLog: line("old output"))
        #expect(RunCardText.logLine(launchFailure) == RunCardLogLine(text: "No such file", date: nil))
        let exited = instance(.failed, exitCode: 1, error: "Exited with code 1.", lastLog: line("boom"))
        #expect(RunCardText.logLine(exited).text == "boom")
        #expect(RunCardText.logLine(instance(.running)).text == "No output yet")
    }

    @Test func rowActionsFollowTheState() {
        #expect(RunCardAction.shown(for: .running) == [.logs, .restart, .stop])
        #expect(RunCardAction.shown(for: .starting) == [.logs, .stop])
        #expect(RunCardAction.shown(for: .failed) == [.logs, .restart])
        #expect(RunCardAction.shown(for: .stopped) == [.logs, .start])
    }

    @MainActor
    @Test func startRestartsTheStoppedEntrySoTheDaemonKeepsItsPort() {
        let request = DaemonWorkspace.startRequest(for: instance(.stopped), projectID: 1)
        #expect(request.projectID == 1)
        #expect(request.name == "api")
    }

    @Test func fixMessageCarriesTheNameExitCodeAndLastTwentyLines() {
        let lines = (1...25).map { line("line \($0)") }
        let message = RunCardText.fixMessage(for: instance(.failed, exitCode: 1), lines: lines)
        #expect(message.hasPrefix("The app “api” exited with code 1."))
        #expect(!message.contains("line 5\n"))
        #expect(message.contains("```\nline 6\n"))
        #expect(message.hasSuffix("line 25\n```"))
    }

    @Test func fixMessageFallsBackToTheErrorAndTheLastLine() {
        let failed = instance(.failed, error: "No such file", lastLog: line("sh: vite: not found"))
        let message = RunCardText.fixMessage(for: failed, lines: nil)
        #expect(message.contains("crashed: No such file."))
        #expect(message.contains("sh: vite: not found"))
        #expect(RunCardText.fixMessage(for: instance(.failed, exitCode: 2), lines: []).hasSuffix("No output was captured."))
    }

    @Test func fixMessageFenceOutlastsBackticksInTheOutput() {
        let message = RunCardText.fixMessage(for: instance(.failed, exitCode: 1), lines: [line("```js")])
        #expect(message.hasSuffix("````\n```js\n````"))
    }
}

@MainActor
struct RunSnapshotTests {
    private func key(port: Int = 5173, startedAt: Date = now) throws -> RunSnapshotKey {
        try #require(RunSnapshotKey(instance(.running, ports: [port], startedAt: startedAt)))
    }

    @Test func keyIgnoresMemoryAndOutputButFollowsRestartsAndPorts() throws {
        let quiet = instance(.running, ports: [5173], startedAt: now)
        let busy = instance(.running, ports: [5173], startedAt: now, memory: 5_000_000, lastLog: line("hi"))
        #expect(RunSnapshotKey(quiet) == RunSnapshotKey(busy))
        #expect(try key() != key(port: 5174))
        #expect(try key() != key(startedAt: now.addingTimeInterval(1)))
        #expect(RunSnapshotKey(instance(.starting, ports: [5173])) == nil)
        #expect(RunSnapshotKey(instance(.running)) == nil)
    }

    @Test func schedulesTheFirstShotSoonThenEveryMinute() {
        #expect(RunSnapshotSchedule.wait(runningSince: now, lastAttempt: nil, hasImage: false, now: now) == 3)
        #expect(RunSnapshotSchedule.wait(runningSince: now, lastAttempt: nil, hasImage: false, now: now.addingTimeInterval(5)) == 0)
        #expect(RunSnapshotSchedule.wait(runningSince: now, lastAttempt: now, hasImage: true, now: now.addingTimeInterval(20)) == 40)
        #expect(RunSnapshotSchedule.wait(runningSince: now, lastAttempt: now, hasImage: false, now: now) == 10)
    }

    @Test func firstShotCountsFromWhenTheAppIsSeenRunningNotFromLaunch() throws {
        let store = RunSnapshotStore(capture: { _ in nil }, isVisible: { true })
        let slowStart = try key(startedAt: now.addingTimeInterval(-20))
        store.prune(projectID: 1, keeping: [instance(.running, ports: [5173], startedAt: now.addingTimeInterval(-20))], now: now)
        let seen = store.firstSeenRunning(slowStart, now: now.addingTimeInterval(30))
        #expect(seen == now)
        #expect(RunSnapshotSchedule.wait(runningSince: seen, lastAttempt: nil, hasImage: false, now: now) == 3)
        store.prune(projectID: 1, keeping: [instance(.stopped)])
        #expect(store.firstSeenRunning(slowStart, now: now.addingTimeInterval(60)) == now.addingTimeInterval(60))
    }

    @Test func keepsTheLastGoodImageAndDropsItWhenTheAppStops() async throws {
        var results: [NSImage?] = [NSImage(size: NSSize(width: 1, height: 1)), nil]
        let store = RunSnapshotStore(capture: { _ in results.removeFirst() }, isVisible: { true })
        let key = try key()
        await store.refresh(key)
        await store.refresh(key)
        #expect(store.image(for: key) != nil)
        store.prune(projectID: 1, keeping: [instance(.running, ports: [5173], startedAt: now)])
        #expect(store.image(for: key) != nil)
        store.prune(projectID: 1, keeping: [instance(.stopped)])
        #expect(store.image(for: key) == nil)
    }
}
