import SaturnCore
import Foundation
import Testing
@testable import Saturn

struct CommanderPaneTests {
    private func line(_ name: String, running: Bool, actions: [ActivityAction]) -> TaskActivityLine {
        TaskActivityLine(id: name, agentId: 1, agentName: name, role: "checker", startedAt: .now, updatedAt: .now, isRunning: running, failureCount: 0, actions: actions, tools: [])
    }

    @Test func groupsFollowTheSectionOrderAndFoldQueuedTasksIntoReady() {
        let summaries = [
            ProjectMergeTests.summary(1, stage: .finished),
            ProjectMergeTests.summary(2, stage: .building),
            ProjectMergeTests.summary(3, stage: .needsYou),
            ProjectMergeTests.summary(4, stage: .readyToMerge),
            ProjectMergeTests.summary(5, stage: .queuedToMerge, queue: (.queued, 1)),
        ]
        let groups = CommanderTasks.groups(summaries, showsProject: false)
        #expect(groups.map(\.section) == [.needsYou, .running, .readyToMerge])
        #expect(groups[2].rows.map(\.summary.chat.id) == [4, 5])
    }

    @Test func groupsDropFinishedTasks() {
        let finished = [ProjectMergeTests.summary(1, stage: .finished)]
        #expect(CommanderTasks.groups(finished, showsProject: false).isEmpty)
        let mixed = finished + [ProjectMergeTests.summary(2, stage: .building)]
        #expect(CommanderTasks.groups(mixed, showsProject: false).flatMap(\.rows).map(\.summary.chat.id) == [2])
    }

    @Test func emptyMessageDependsOnFinishedTasks() {
        #expect(CommanderTasks.emptyMessage([ProjectMergeTests.summary(1, stage: .finished)]) == "No active tasks.")
        #expect(CommanderTasks.emptyMessage([]) == "No tasks yet. Ask the Commander to start one.")
        #expect(CommanderTasks.emptyMessage([ProjectMergeTests.summary(2, stage: .building)]) == "No tasks yet. Ask the Commander to start one.")
    }

    @Test func projectNameShowsOnlyForTheGeneral() {
        let summaries = [ProjectMergeTests.summary(1, stage: .building)]
        #expect(CommanderTasks.groups(summaries, showsProject: true)[0].rows[0].projectName == "p1")
        #expect(CommanderTasks.groups(summaries, showsProject: false)[0].rows[0].projectName == nil)
    }

    @Test func stepNamesTheRunningAgentAndItsLastAction() {
        let lines = [line("Builder 3", running: false, actions: [.builtApp]), line("Checker 28", running: true, actions: [.read(files: ["a"]), .ranTests])]
        #expect(CommanderTasks.step(lines) == "Checker 28 · Ran tests")
        #expect(CommanderTasks.step([line("Checker 28", running: true, actions: [])]) == "Checker 28")
        #expect(CommanderTasks.step([line("Builder 3", running: false, actions: [.builtApp])]) == nil)
    }

    @Test func reorderMovesWithinBounds() {
        #expect(CommanderQueue.shifted([1, 2, 3], moving: 3, by: -1) == [1, 3, 2])
        #expect(CommanderQueue.shifted([1, 2, 3], moving: 1, by: -1) == [1, 2, 3])
        #expect(CommanderQueue.reordered([1, 2, 3], moving: 1, to: 2) == [2, 3, 1])
    }

    @Test func limitBarsReadClaudeWindows() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 42), week: .init(utilization: 86)))
        let bars = CommanderLimits(limits).bars
        #expect(bars.map(\.percent) == [42, 86])
        #expect(bars[1].severity == .warning)
        #expect(CommanderLimits(nil).note != nil)
    }

    private func antigravity(_ gemini: (fiveHour: Double, weekly: Double), _ other: (fiveHour: Double, weekly: Double)) -> AntigravityLimits {
        AntigravityLimits(quotas: [
            AntigravityQuota(group: "Gemini Models", window: .fiveHour, remaining: gemini.fiveHour),
            AntigravityQuota(group: "Gemini Models", window: .weekly, remaining: gemini.weekly),
            AntigravityQuota(group: "Claude and GPT models", window: .fiveHour, remaining: other.fiveHour),
            AntigravityQuota(group: "Claude and GPT models", window: .weekly, remaining: other.weekly),
        ])
    }

    @Test func unusedAntigravityGroupsAreHiddenWhenOnlyClaudeIsUsed() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 42), week: .init(utilization: 86)), antigravity: antigravity((100, 100), (100, 100)))
        #expect(CommanderLimits(limits).bars.map(\.title) == ["Claude 5-hour", "Claude weekly"])
    }

    @Test func aUsedAntigravityGroupShowsBothRowsAndOthersStayHidden() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 10), week: .init(utilization: 20)), antigravity: antigravity((100, 60), (100, 100)))
        #expect(CommanderLimits(limits).bars.map(\.title) == ["Claude 5-hour", "Claude weekly", "Gemini Models 5-hour", "Gemini Models weekly"])
    }

    @Test func onlyGeminiUsedHidesClaude() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 0), week: .init(utilization: 0)), antigravity: antigravity((90, 100), (100, 100)))
        #expect(CommanderLimits(limits).bars.map(\.title) == ["Gemini Models 5-hour", "Gemini Models weekly"])
    }

    @Test func aGroupWithOneUsedWindowShowsBothRows() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 0), week: .init(utilization: 5)))
        #expect(CommanderLimits(limits).bars.map(\.percent) == [0, 5])
    }

    @Test func noUsageShowsTheYetNote() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 0), week: .init(utilization: 0.2)), antigravity: antigravity((100, 100), (100, 100)))
        let result = CommanderLimits(limits)
        #expect(result.bars.isEmpty)
        #expect(result.note == "No plan usage yet")
        #expect(CommanderLimits(PlanLimits()).note == "No plan usage reported")
    }

    @Test func signInAndKeychainNotesWinOverTheYetNote() {
        let signedOut = PlanLimits(claude: .init(session: .init(utilization: 0), needsSignIn: true))
        #expect(CommanderLimits(signedOut).note == "Claude is not signed in")
        let locked = PlanLimits(claude: .init(session: .init(utilization: 0), needsKeychainAccess: true))
        #expect(CommanderLimits(locked).note == "Claude needs keychain access")
    }

    @Test func originCountsReadAsNotPushedAndBehind() {
        let status = OriginStatus(branch: "main", upstream: "origin/main", ahead: 3, behind: 1, recent: [], checkedAt: .now)
        #expect(OriginSummary.counts(status) == "3 commits not pushed / 1 behind")
    }
}
