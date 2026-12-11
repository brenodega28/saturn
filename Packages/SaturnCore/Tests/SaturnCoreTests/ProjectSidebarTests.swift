import Foundation
import Testing
@testable import SaturnCore

struct ProjectSidebarTests {
    struct Item {
        let name: String
        let project: String
        let stage: ChatStage
        let minutesAgo: Double
        var isCommander = false
        var isClosed = false
    }

    let now = Date(timeIntervalSince1970: 1_000_000)

    func sections(_ projects: [String], _ items: [Item], needsYouOnly: Bool = false) -> ProjectSidebar.Result<String, Item> {
        ProjectSidebar.sections(
            projects: projects, chats: items, needsYouOnly: needsYouOnly,
            projectId: { $0 }, name: { $0 }, chatProject: \.project,
            chat: { item in
                Chat(
                    projectId: 1, title: item.name, body: "", source: .chat, status: .incoming,
                    closedAt: item.isClosed ? now : nil, kind: item.isCommander ? .chat : .task, createdAt: now, updatedAt: now
                )
            },
            stage: \.stage,
            lastActivity: { now.addingTimeInterval(-$0.minutesAgo * 60) }
        )
    }

    @Test func needsYouProjectBeatsANewerRunningProject() {
        let result = sections(["run", "need"], [
            Item(name: "b", project: "run", stage: .building, minutesAgo: 1),
            Item(name: "n", project: "need", stage: .needsYou, minutesAgo: 60),
        ])
        #expect(result.projects.map(\.projectId) == ["need", "run"])
        #expect(result.projects.map(\.rank) == [0, 1])
    }

    @Test func runningBeatsIdle() {
        let result = sections(["idle", "run"], [
            Item(name: "i", project: "idle", stage: .idle, minutesAgo: 1),
            Item(name: "r", project: "run", stage: .inReview, minutesAgo: 60),
        ])
        #expect(result.projects.map(\.projectId) == ["run", "idle"])
        #expect(result.projects.map(\.rank) == [1, 2])
    }

    @Test func tiesBreakByLatestActivityThenName() {
        let result = sections(["old", "Zeta", "alpha", "new"], [
            Item(name: "o", project: "old", stage: .idle, minutesAgo: 90),
            Item(name: "n", project: "new", stage: .idle, minutesAgo: 5),
            Item(name: "z", project: "Zeta", stage: .idle, minutesAgo: 30),
            Item(name: "a", project: "alpha", stage: .idle, minutesAgo: 30),
        ])
        #expect(result.projects.map(\.projectId) == ["new", "alpha", "Zeta", "old"])
    }

    @Test func stuckCountsAsNeedsYouAndANeedsYouCommanderAddsOne() {
        let result = sections(["p"], [
            Item(name: "s", project: "p", stage: .stuck, minutesAgo: 1),
            Item(name: "b", project: "p", stage: .building, minutesAgo: 2),
            Item(name: "commander", project: "p", stage: .needsYou, minutesAgo: 3, isCommander: true),
        ])
        let entry = result.projects[0]
        #expect(entry.needsYouCount == 2)
        #expect(entry.runningCount == 1)
        #expect(entry.rank == 0)
        #expect(entry.chats.map(\.name) == ["s", "b"])
        #expect(result.needsYouTotal == 2)
    }

    @Test func filterOnKeepsOnlyNeedsYouProjectsAndChats() {
        let items = [
            Item(name: "n", project: "a", stage: .needsYou, minutesAgo: 9),
            Item(name: "s", project: "a", stage: .stuck, minutesAgo: 1),
            Item(name: "b", project: "a", stage: .building, minutesAgo: 1),
            Item(name: "i", project: "a", stage: .idle, minutesAgo: 1),
            Item(name: "r", project: "b", stage: .building, minutesAgo: 1),
            Item(name: "n2", project: "c", stage: .needsYou, minutesAgo: 5),
        ]
        let result = sections(["a", "b", "c"], items, needsYouOnly: true)
        #expect(result.projects.map(\.projectId) == ["a", "c"])
        #expect(result.projects.map { $0.chats.map(\.name) } == [["n", "s"], ["n2"]])
        #expect(result.needsYouTotal == 3)
        #expect(sections(["a", "b", "c"], items).projects.count == 3)
    }

    @Test func readyToMergeAndFinishedOrClosedChatsAreLeftOut() {
        let result = sections(["p"], [
            Item(name: "ready", project: "p", stage: .readyToMerge, minutesAgo: 1),
            Item(name: "fin", project: "p", stage: .finished, minutesAgo: 1),
            Item(name: "done", project: "p", stage: .done, minutesAgo: 1, isClosed: true),
            Item(name: "dropped", project: "p", stage: .dropped, minutesAgo: 1, isClosed: true),
            Item(name: "queued", project: "p", stage: .queuedToMerge, minutesAgo: 1),
            Item(name: "idle", project: "p", stage: .idle, minutesAgo: 2),
        ])
        #expect(result.projects[0].chats.map(\.name) == ["queued", "idle"])
        #expect(result.projects[0].rank == 2)
    }

    @Test func projectWithNoActiveChatsGetsAnEmptyList() {
        let result = sections(["empty", "busy"], [
            Item(name: "commander", project: "empty", stage: .idle, minutesAgo: 1, isCommander: true),
            Item(name: "b", project: "busy", stage: .building, minutesAgo: 1),
        ])
        #expect(result.projects.map(\.projectId) == ["busy", "empty"])
        #expect(result.projects[1].chats.isEmpty)
        #expect(result.projects[1].needsYouCount == 0)
        #expect(result.needsYouTotal == 0)
    }

    @Test func chatsSortByStageThenNewestFirst() {
        let result = sections(["p"], [
            Item(name: "idle", project: "p", stage: .idle, minutesAgo: 1),
            Item(name: "review", project: "p", stage: .inReview, minutesAgo: 1),
            Item(name: "build", project: "p", stage: .building, minutesAgo: 1),
            Item(name: "stuck", project: "p", stage: .stuck, minutesAgo: 1),
            Item(name: "need-old", project: "p", stage: .needsYou, minutesAgo: 9),
            Item(name: "need-new", project: "p", stage: .needsYou, minutesAgo: 2),
        ])
        #expect(result.projects[0].chats.map(\.name) == ["need-new", "need-old", "stuck", "build", "review", "idle"])
    }

    @Test func buildingCommanderCountsAsRunning() {
        let result = sections(["p"], [Item(name: "c", project: "p", stage: .building, minutesAgo: 1, isCommander: true)])
        #expect(result.projects[0].runningCount == 1)
        #expect(result.projects[0].rank == 1)
        #expect(ProjectSidebar.opensByDefault(rank: 1))
        #expect(!ProjectSidebar.opensByDefault(rank: 2))
    }

    @Test func storageKeysMatchTheContract() {
        #expect(ProjectSidebar.needsYouOnlyKey == "sidebar.needsYouOnly")
        #expect(ProjectSidebar.openKey(daemonId: "D", projectId: 4) == "sidebar.projectOpen.D-4")
    }
}
