import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct ChatNotificationFeedTests {
    let launch = Date(timeIntervalSince1970: 1_800_000_000)

    func at(_ minutes: Double) -> Date {
        launch.addingTimeInterval(minutes * 60)
    }

    func message(_ id: Int64, _ kind: ChatMessageKind, minutes: Double, text: String = "Hello", title: String? = nil, status: ProposalStatus? = nil) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 7, kind: kind, text: text, title: title, status: status ?? (kind == .proposal ? .open : nil), createdAt: at(minutes))
    }

    func run(_ id: Int64, _ status: RunStatus, endedMinutes: Double?, title: String = "Ship it") -> Run {
        Run(id: id, projectId: 1, taskId: 7, workflow: "feature-delivery", status: status, startedAt: at(-30), endedAt: endedMinutes.map(at), title: title)
    }

    func collect(_ feed: ChatNotificationFeed) -> () -> [ChatNotification] {
        final class Box { var items: [ChatNotification] = [] }
        let box = Box()
        feed.onNew = { box.items += $0 }
        return { box.items }
    }

    @Test func detectsAllFourEvents() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        let longReply = String(repeating: "word ", count: 60)

        feed.receive(
            messages: [
                message(1, .permission, minutes: 1, text: "git push origin main", title: "Builder 2"),
                message(2, .proposal, minutes: 2, text: "Build the feed", title: "Notify for chat events"),
                message(3, .agent, minutes: 3, text: longReply),
                message(4, .user, minutes: 4),
                message(5, .note, minutes: 5),
            ],
            runs: [run(10, .succeeded, endedMinutes: 6), run(11, .failed, endedMinutes: 7), run(12, .cancelled, endedMinutes: 8)]
        )
        feed.receiveChatTurnEnd(messages: [message(20, .user, minutes: 9), message(21, .agent, minutes: 10, text: longReply)], runs: [])

        let items = notified()
        try #require(items.count == 6)
        #expect(items.map(\.event) == [.permissionCard, .runProposal, .runFinished, .runFinished, .runFinished, .chatReply])
        #expect(items[0].title.contains("Builder 2"))
        #expect(items[0].body == "git push origin main")
        #expect(items[1].title.contains("Notify for chat events"))
        #expect(items[2].title == "Ship it")
        #expect(items[2...4].map(\.body) == ["Run succeeded", "Run failed", "Run cancelled"])
        #expect(items[5].body.count <= ChatNotification.excerptLength + 1)
        #expect(longReply.hasPrefix(String(items[5].body.dropLast())))
        #expect(items[5].body.hasSuffix("…"))
        #expect(items.allSatisfy { $0.projectId == 1 && $0.taskId == 7 })
        #expect(Set(items.map(\.dedupeKey)).count == items.count)
    }

    @Test func pilotRowsAloneNeverNotify() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)

        feed.receive(messages: [message(1, .user, minutes: 1), message(2, .agent, minutes: 2)], runs: [])

        #expect(notified().isEmpty)
    }

    @Test func pilotReplyWaitsUntilNoRunIsInProgress() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        let chat = [message(1, .user, minutes: 1), message(2, .agent, minutes: 2, text: "Planning step done")]

        feed.receiveChatTurnEnd(messages: chat, runs: [run(1, .running, endedMinutes: nil)])
        #expect(notified().isEmpty)

        for (index, status) in [RunStatus.pending, .running, .paused, .interrupted].enumerated() {
            let id = Int64(3 + index)
            let reply = message(id, .agent, minutes: Double(id), text: "Step \(id)")
            feed.receiveChatTurnEnd(messages: chat + [reply], runs: [run(1, .succeeded, endedMinutes: 2), run(2, status, endedMinutes: nil)])
        }
        #expect(notified().isEmpty)

        for (index, status) in [RunStatus.waitingOnYou, .succeeded, .failed, .cancelled].enumerated() {
            let id = Int64(10 + index)
            let reply = message(id, .agent, minutes: Double(id), text: "Over to you \(id)")
            feed.receiveChatTurnEnd(messages: chat + [message(id * 10, .user, minutes: Double(id) - 0.5), reply], runs: [run(1, status, endedMinutes: nil)])
        }
        #expect(notified().map(\.body) == ["Over to you 10", "Over to you 11", "Over to you 12", "Over to you 13"])
    }

    @Test func pilotReplySkipsTurnsThatRaisedAProposalOrPermissionCard() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        var chat = [message(1, .user, minutes: 1), message(2, .proposal, minutes: 2, title: "Plan"), message(3, .agent, minutes: 3)]

        feed.receiveChatTurnEnd(messages: chat, runs: [])
        chat += [message(4, .permission, minutes: 4, title: "Ada"), message(5, .agent, minutes: 5, text: "Ada asked to push")]
        feed.receiveChatTurnEnd(messages: chat, runs: [run(1, .waitingOnYou, endedMinutes: nil)])
        #expect(notified().isEmpty)

        chat += [message(6, .user, minutes: 6), message(7, .note, minutes: 6.5), message(8, .agent, minutes: 7, text: "Done")]
        feed.receiveChatTurnEnd(messages: chat, runs: [])
        #expect(notified().map(\.body) == ["Done"])
    }

    @Test func pilotReplyNotifiesOnceAndIgnoresTurnsWithoutANewReply() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        let chat = [message(1, .user, minutes: 1), message(2, .agent, minutes: 2, text: "Hi")]

        feed.receiveChatTurnEnd(messages: chat, runs: [])
        feed.receiveChatTurnEnd(messages: chat, runs: [])
        feed.receiveChatTurnEnd(messages: chat + [message(3, .user, minutes: 3)], runs: [])
        feed.receiveChatTurnEnd(messages: [message(1, .agent, minutes: 9)], runs: [])

        #expect(notified().map(\.dedupeKey) == ["chat-message-2"])
    }

    @Test func aReplySkippedDuringARunDoesNotNotifyLater() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        let chat = [message(1, .user, minutes: 1), message(2, .agent, minutes: 2)]

        feed.receiveChatTurnEnd(messages: chat, runs: [run(1, .running, endedMinutes: nil)])
        feed.receiveChatTurnEnd(messages: chat, runs: [run(1, .succeeded, endedMinutes: 3)])

        #expect(notified().isEmpty)
    }

    @Test func ignoresRunsThatAreNotFinished() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)

        feed.receive(messages: [], runs: [
            run(1, .running, endedMinutes: nil),
            run(2, .interrupted, endedMinutes: 1),
            run(3, .paused, endedMinutes: 1),
            run(4, .waitingOnYou, endedMinutes: nil),
            run(5, .succeeded, endedMinutes: nil),
        ])

        #expect(notified().isEmpty)
    }

    struct LiveChat {
        let database: AppDatabase
        let projectId: Int64
        let taskIds: [Int64]

        init(tasks: Int = 1) throws {
            database = try AppDatabase.inMemory()
            let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/chat-notify-\(UUID().uuidString)"))
            projectId = try #require(project.id)
            let database = database
            let projectId = projectId
            taskIds = try (0..<tasks).map { index in
                try #require(try database.insert(Chat(projectId: projectId, title: "T\(index)", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now)).id)
            }
        }

        @discardableResult
        func add(_ kind: ChatMessageKind, _ text: String, task: Int = 0, at date: Date = .now) throws -> ChatMessage {
            try database.insert(ChatMessage(projectId: projectId, taskId: taskIds[task], kind: kind, text: text, title: text, status: kind == .proposal ? .open : nil, createdAt: date))
        }

        func startRun(_ title: String, task: Int = 0) async throws -> Run {
            let run = Run(projectId: projectId, taskId: taskIds[task], workflow: "feature-delivery", status: .running, startedAt: .now, title: title)
            return try await database.writer.write { db in try run.inserted(db) }
        }

        func finish(_ run: Run, _ status: RunStatus, at date: Date = .now) async throws {
            var finished = run
            finished.status = status
            finished.endedAt = date
            let row = finished
            try await database.writer.write { db in try row.update(db) }
        }
    }

    @Test func rowsPresentAtStartAreTheBaselineWhateverTheirClock() async throws {
        let chat = try LiveChat()
        let future = Date.now.addingTimeInterval(3600)
        try chat.add(.proposal, "Old plan", at: future)
        try chat.add(.agent, "Old reply", at: future)
        let finished = try await chat.startRun("Done before")
        try await chat.finish(finished, .succeeded, at: future)
        let unfinished = try await chat.startRun("Still going")

        let feed = ChatNotificationFeed(database: chat.database)
        let notified = collect(feed)
        feed.start()
        feed.chatTurnEnded(taskId: chat.taskIds[0])
        #expect(notified().isEmpty)
        #expect(feed.baseline.lastReplies[chat.taskIds[0]] != nil)

        let past = Date.now.addingTimeInterval(-36000)
        try chat.add(.permission, "Ada", at: past)
        try await chat.finish(unfinished, .failed, at: past)
        try await waitUntil { notified().count == 2 }
        #expect(notified().map(\.event) == [.permissionCard, .runFinished])
        #expect(notified().last?.title == "Still going")
        feed.stop()
    }

    @Test func aTurnEndWithoutANewReplyWaitsForTheObservation() async throws {
        let chat = try LiveChat()
        let feed = ChatNotificationFeed(database: chat.database)
        let notified = collect(feed)
        feed.start()

        feed.chatTurnEnded(taskId: chat.taskIds[0])
        #expect(feed.pendingTurnEndTaskIds == [chat.taskIds[0]])
        try chat.add(.user, "Hi")
        try chat.add(.agent, "Arrived late")
        try await waitUntil { !notified().isEmpty }
        #expect(feed.pendingTurnEndTaskIds.isEmpty)

        feed.chatTurnEnded(taskId: chat.taskIds[0])
        try chat.add(.note, "Note")
        try await Task.sleep(for: .milliseconds(100))
        #expect(notified().map(\.body) == ["Arrived late"])
        feed.stop()
    }

    @Test func aPendingTurnEndGivesUpAfterItsWait() async throws {
        let chat = try LiveChat()
        let feed = ChatNotificationFeed(database: chat.database, turnEndWait: .milliseconds(150))
        let notified = collect(feed)
        feed.start()

        feed.chatTurnEnded(taskId: chat.taskIds[0])
        try await waitUntil { feed.pendingTurnEndTaskIds.isEmpty }
        try chat.add(.user, "Hi")
        try chat.add(.agent, "Next turn")
        try await Task.sleep(for: .milliseconds(150))
        #expect(notified().isEmpty)

        feed.chatTurnEnded(taskId: chat.taskIds[0])
        #expect(notified().map(\.body) == ["Next turn"])
        feed.stop()
    }

    @Test func rebaselineAnnouncesTheLatestMissedItemPerTaskOnce() async throws {
        let chat = try LiveChat(tasks: 3)
        let feed = ChatNotificationFeed(database: chat.database)
        let notified = collect(feed)
        feed.start()
        try chat.add(.proposal, "Seen plan")
        try await waitUntil { notified().count == 1 }

        feed.pause()
        let now = Date.now
        try chat.add(.proposal, "Missed plan", at: now)
        let run = try await chat.startRun("Missed run")
        try await chat.finish(run, .failed, at: now.addingTimeInterval(1))
        try chat.add(.user, "Hello", task: 1)
        try chat.add(.agent, "Missed reply", task: 1)
        try chat.add(.user, "Still busy?", task: 2)
        try await Task.sleep(for: .milliseconds(100))
        feed.chatTurnEnded(taskId: chat.taskIds[1])
        #expect(notified().count == 1)

        feed.rebaseline()
        #expect(notified().dropFirst().map(\.body) == ["Missed reply", "Run failed"])

        feed.chatTurnEnded(taskId: chat.taskIds[1])
        feed.pause()
        feed.rebaseline()
        try await Task.sleep(for: .milliseconds(100))
        #expect(notified().count == 3)

        feed.pause()
        try chat.add(.permission, "Quiet")
        feed.rebaseline(announcing: false)
        try chat.add(.permission, "Loud")
        try await waitUntil { notified().count == 4 }
        #expect(notified().last?.title == "Loud needs your OK")
        feed.stop()
    }

    @Test func dedupesAcrossRepeatedReceives() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)
        let first = message(1, .proposal, minutes: 1, title: "Plan")
        let finished = run(1, .succeeded, endedMinutes: 2)

        feed.receive(messages: [first], runs: [finished])
        feed.receive(messages: [first], runs: [finished])
        feed.receive(messages: [first, message(2, .permission, minutes: 3)], runs: [finished])
        feed.receive(messages: [], runs: [run(1, .succeeded, endedMinutes: 2)])

        #expect(notified().map(\.dedupeKey) == ["chat-message-1", "run-1", "chat-message-2"])
    }

    @Test func messageAndRunWithTheSameIdBothNotify() throws {
        let feed = ChatNotificationFeed(database: try AppDatabase.inMemory())
        let notified = collect(feed)

        feed.receive(messages: [message(5, .proposal, minutes: 1)], runs: [run(5, .failed, endedMinutes: 1)])

        #expect(notified().map(\.event) == [.runProposal, .runFinished])
    }

    @Test func liveFeedReportsNewRowsOnce() async throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/chat-notify-\(UUID().uuidString)"))
        let projectId = try #require(project.id)
        let task = try database.insert(Chat(projectId: projectId, title: "T", body: "", source: .chat, status: .incoming, createdAt: at(-60), updatedAt: at(-60)))
        let taskId = try #require(task.id)
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .agent, text: "Old", createdAt: at(-5)))

        let feed = ChatNotificationFeed(database: database)
        let notified = collect(feed)
        feed.start()
        #expect(notified().isEmpty)

        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .user, text: "Hi", createdAt: at(1)))
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .agent, text: "Hello back", createdAt: at(2)))
        try await Task.sleep(for: .milliseconds(100))
        #expect(notified().isEmpty)
        feed.chatTurnEnded(taskId: taskId)
        #expect(notified().map(\.event) == [.chatReply])
        #expect(notified().first?.body == "Hello back")

        let running = Run(projectId: projectId, taskId: taskId, workflow: "feature-delivery", status: .running, startedAt: at(1), title: "Deliver")
        var row = try await database.writer.write { db in try running.inserted(db) }
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .agent, text: "Step done", createdAt: at(2.5)))
        feed.chatTurnEnded(taskId: taskId)
        #expect(notified().count == 1)
        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .agent, text: "Live state says waiting", createdAt: at(2.6)))
        feed.chatTurnEnded(taskId: taskId) { run in
            var live = run
            live.status = .waitingOnYou
            return live
        }
        #expect(notified().map(\.body) == ["Hello back", "Live state says waiting"])
        row.status = .succeeded
        row.endedAt = at(3)
        let finished = row
        try await database.writer.write { db in try finished.update(db) }
        try await waitUntil { notified().count == 3 }
        #expect(notified().last?.event == .runFinished)
        #expect(notified().last?.title == "Deliver")

        try database.insert(ChatMessage(projectId: projectId, taskId: taskId, kind: .note, text: "Note", createdAt: at(4)))
        try await Task.sleep(for: .milliseconds(100))
        #expect(notified().count == 3)
        feed.stop()
    }

    @Test(arguments: [
        NotificationTarget.chat(projectId: 3, taskId: 9),
        NotificationTarget.chatRequest(id: 42),
    ])
    func targetRoundTripsThroughUserInfo(target: NotificationTarget) {
        #expect(NotificationTarget(userInfo: target.userInfo) == target)
    }

    @Test func targetDecodesBridgedNumbersAndRejectsGarbage() {
        let bridged: [AnyHashable: Any] = ["target": "chat", "projectId": NSNumber(value: 3), "taskId": 9]
        #expect(NotificationTarget(userInfo: bridged) == .chat(projectId: 3, taskId: 9))
        #expect(NotificationTarget(userInfo: [:]) == nil)
        #expect(NotificationTarget(userInfo: ["target": "chat", "projectId": 3]) == nil)
        #expect(NotificationTarget(userInfo: ["target": "chatRequest"]) == nil)
        #expect(NotificationTarget(userInfo: ["target": "other", "requestId": 1]) == nil)
    }

    @Test func suppressionTruthTable() {
        let visible: (projectId: Int64, taskId: Int64) = (1, 7)
        let cases: [(appActive: Bool, visible: (projectId: Int64, taskId: Int64)?, target: (projectId: Int64, taskId: Int64?), suppressed: Bool)] = [
            (true, visible, (1, 7), true),
            (false, visible, (1, 7), false),
            (true, nil, (1, 7), false),
            (true, visible, (1, 8), false),
            (true, visible, (2, 7), false),
            (true, visible, (1, nil), false),
            (false, nil, (1, nil), false),
        ]
        for entry in cases {
            #expect(NotificationSuppression.shouldSuppress(appActive: entry.appActive, visibleChat: entry.visible, target: entry.target) == entry.suppressed)
        }
    }
}
