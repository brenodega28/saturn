import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct TaskReportTests {
    typealias Setup = RunDriverTests.Setup
    let helper = MainChatTaskTests()

    func reports(_ setup: Setup, in chat: Chat) -> [ChatMessage] {
        helper.messages(setup, chat).filter { $0.title?.hasPrefix("task-report:") == true }
    }

    func question(_ setup: Setup, task: Chat) throws {
        _ = try setup.harness.database.createChatRequest(ChatRequest(
            projectId: task.projectId, taskId: task.id, kind: .question, title: "Pilot asks", body: "Blue or green?", createdAt: .now
        ))
    }

    func make() async throws -> (Setup, ChatSession, SpecReviews, FakeLavish) {
        let result = try await helper.make()
        result.1.taskReport.debounce = .milliseconds(30)
        return result
    }

    @Test func aTaskThatNeedsTheUserPostsOneSilentLinkedUpdate() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Colours")

        try question(setup, task: task)
        try await waitUntil { !reports(setup, in: main).isEmpty }
        try question(setup, task: task)
        chat.taskReport.check()
        try await Task.sleep(for: .milliseconds(40))

        let posted = reports(setup, in: main)
        #expect(posted.map(\.text) == ["Task “Colours” needs you — saturn://chat/\(task.id!)"])
        let unread = try #require(try setup.harness.database.lastActivity(projectId: main.projectId)[main.id!])
        #expect(ChatActivity.isUnread(viewedAt: .now.addingTimeInterval(-60), createdAt: main.createdAt, lastActivity: unread))
        try await Task.sleep(for: .milliseconds(300))
        #expect(!helper.sent(setup, to: owner).contains { $0.contains("Saturn task update (") })

        try await chat.send("Any updates?", to: main, in: setup.project)
        try await waitUntil { helper.sent(setup, to: owner).contains { $0.contains("Saturn task updates since your last turn") && $0.contains("Colours") } }
    }

    @Test func aPendingPermissionPromptReportsNeedsYou() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Needs a curl")

        try setup.harness.database.insert(ChatMessage(
            projectId: task.projectId, taskId: task.id!, kind: .permission, text: "curl example.com", title: "Builder",
            createdAt: .now, permissionRequestId: 1, permissionStatus: .pending, capability: .network
        ))

        try await waitUntil { !reports(setup, in: main).isEmpty }
        #expect(reports(setup, in: main).map(\.text) == ["Task “Needs a curl” needs you — saturn://chat/\(task.id!)"])
        #expect(setup.driver.taskFacts(task).pendingPermissions == 1)
    }

    @Test func finishedAndFailedTasksReportBack() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await helper.mainChat(setup, chat)
        let finished = try helper.task(setup, parent: main, title: "Done")
        let failed = try helper.task(setup, parent: main, title: "Broken")

        try setup.harness.database.setFinished(taskId: finished.id!, at: .now)
        try await setup.harness.database.writer.write { db in
            var run = Run(projectId: main.projectId, taskId: failed.id!, workflow: "small-task", status: .failed, startedAt: .now, endedAt: .now)
            try run.insert(db)
        }

        try await waitUntil { reports(setup, in: main).count == 2 }
        #expect(Set(reports(setup, in: main).map(\.text)) == [
            "Task “Done” finished — saturn://chat/\(finished.id!)",
            "Task “Broken” failed — saturn://chat/\(failed.id!)",
        ])
    }

    @Test func aTaskHeldAtTheFinalApprovalReportsReadyToMerge() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Ship it")
        let database = setup.harness.database

        let runId = try await database.writer.write { db in
            var run = Run(projectId: main.projectId, taskId: task.id!, workflow: "small-task", status: .waitingOnYou, startedAt: .now)
            try run.insert(db)
            return run.id!
        }
        try database.save(RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", message: "Approve?")), runId: runId)
        _ = try database.createChatRequest(ChatRequest(
            projectId: task.projectId, taskId: task.id, runId: runId, kind: .approval, title: "Approve", body: "Merge?", createdAt: .now
        ))

        try await waitUntil { !reports(setup, in: main).isEmpty }
        #expect(reports(setup, in: main).map(\.text) == ["Task “Ship it” is ready to merge — saturn://chat/\(task.id!)"])
        #expect(reports(setup, in: main).first?.title == "task-report:\(task.id!):ready-to-merge")
        try await Task.sleep(for: .milliseconds(40))
        #expect(!helper.sent(setup, to: owner).contains { $0.contains("is ready to merge") })

        // Silent ready-to-merge update is batched onto the next user message.
        try await chat.send("Any updates?", to: main, in: setup.project)
        try await waitUntil { helper.sent(setup, to: owner).contains { $0.contains("Saturn task updates since your last turn") && $0.contains("Ship it") } }
    }

    @Test func eachFinalApprovalStepPostsItsOwnNoteWithRunAndStepIds() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Twice")
        let database = setup.harness.database

        let runId = try await database.writer.write { db in
            var run = Run(projectId: main.projectId, taskId: task.id!, workflow: "small-task", status: .waitingOnYou, startedAt: .now)
            try run.insert(db)
            return run.id!
        }
        try database.save(RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", runStepId: 30, message: "Approve?")), runId: runId)
        try await waitUntil { reports(setup, in: main).count == 1 }
        #expect(reports(setup, in: main).first?.title == "task-report:\(task.id!):ready-to-merge:\(runId):30")

        try database.save(RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", runStepId: 44, message: "Approve?")), runId: runId)
        try await waitUntil { reports(setup, in: main).count == 2 }
        #expect(reports(setup, in: main).map(\.title) == [
            "task-report:\(task.id!):ready-to-merge:\(runId):30", "task-report:\(task.id!):ready-to-merge:\(runId):44",
        ])
        let thread = RequestThread(task: main, messages: helper.messages(setup, main), runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(thread.items.allSatisfy { if case .message = $0 { true } else { false } })

        chat.taskReport.check()
        try await Task.sleep(for: .milliseconds(40))
        #expect(reports(setup, in: main).count == 2)
    }

    @Test func eachGatesHoldPostsAGateDecisionNoteWithoutWakingTheCommander() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Padder")
        let database = setup.harness.database

        let runId = try await database.writer.write { db in
            var run = Run(projectId: main.projectId, taskId: task.id!, workflow: "small-task", status: .waitingOnYou, startedAt: .now)
            try run.insert(db)
            return run.id!
        }
        try database.save(RunEngineState(hold: RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, runStepId: 30, message: "Gates")), runId: runId)
        try await waitUntil { reports(setup, in: main).count == 1 }
        #expect(reports(setup, in: main).map(\.text) == ["Task “Padder” needs your decision on gate findings — saturn://chat/\(task.id!)"])
        #expect(reports(setup, in: main).first?.title == "task-report:\(task.id!):gate-decision:\(runId):30")
        try await Task.sleep(for: .milliseconds(300))
        #expect(!helper.sent(setup, to: owner).contains { $0.contains("Saturn task update (") })

        try database.save(RunEngineState(hold: RunHold(reason: .gates, stepId: DeliveryPipeline.gatesID, runStepId: 44, message: "Gates")), runId: runId)
        try await waitUntil { reports(setup, in: main).count == 2 }
        let thread = RequestThread(task: main, messages: helper.messages(setup, main), runs: [], timelines: [:], requests: [], heldRunIDs: [])
        #expect(thread.items.allSatisfy { if case .message = $0 { true } else { false } })

        chat.taskReport.check()
        try await Task.sleep(for: .milliseconds(40))
        #expect(reports(setup, in: main).count == 2)
    }

    @Test func anArchivedParentStillGetsTheUpdateAndItsExistingPilotWakesOnFailure() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Keeps running")
        let fresh = try setup.harness.database.startNewMainChat(projectId: main.projectId, reusingEmpty: true)

        try await setup.harness.database.writer.write { db in
            var run = Run(projectId: main.projectId, taskId: task.id!, workflow: "small-task", status: .failed, startedAt: .now, endedAt: .now)
            try run.insert(db)
        }

        try await waitUntil { reports(setup, in: main).count == 1 }
        #expect(reports(setup, in: fresh).isEmpty)
        try await waitUntil { helper.sent(setup, to: owner).contains { $0.contains("Keeps running") && $0.contains("failed") } }
        #expect(try setup.harness.database.chatOwner(taskId: fresh.id!) == nil)
    }

    @Test func anArchivedParentWithoutAPilotOnlyStoresTheUpdate() async throws {
        let (setup, _, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let database = setup.harness.database
        let old = try database.insert(Chat(projectId: setup.project.id!, title: "Old", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        _ = try database.startNewMainChat(projectId: setup.project.id!)
        let task = try helper.task(setup, parent: old, title: "Orphan")

        try database.setFinished(taskId: task.id!, at: .now)

        try await waitUntil { reports(setup, in: old).count == 1 }
        #expect(try database.chatOwner(taskId: old.id!) == nil)
    }

    @Test func aTaskReportsAgainOnlyAfterLeavingThatState() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, _) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Loop")
        let database = setup.harness.database

        try database.setFinished(taskId: task.id!, at: .now)
        try await waitUntil { reports(setup, in: main).count == 1 }
        try database.setFinished(taskId: task.id!, at: .now)
        try await Task.sleep(for: .milliseconds(40))
        #expect(reports(setup, in: main).count == 1)

        try database.setClosed(taskId: task.id!, reason: nil, at: .now)
        chat.taskReport.check()
        try database.setFinished(taskId: task.id!, at: .now)
        try await waitUntil { reports(setup, in: main).count == 2 }
    }

    @Test func reportStatesFollowTheTaskStage() throws {
        let state = TaskReportState.of(ChatStage.Facts(isFinished: true))
        #expect(state == .finished)
        #expect(TaskReportState.of(ChatStage.Facts(latestRun: Run(projectId: 1, taskId: 1, workflow: "w", status: .failed, startedAt: .now))) == .failed)
        #expect(TaskReportState.of(ChatStage.Facts(openRequests: [.question])) == .needsYou)
        #expect(TaskReportState.of(ChatStage.Facts(hold: RunHold(reason: .approval, stepId: "approve", message: "x"), openRequests: [.approval])) == .readyToMerge)
        #expect(TaskReportState.readyToMerge.rawValue == "ready-to-merge")
        #expect(TaskReportState.readyToMerge.phrase == "is ready to merge")
        #expect(TaskReport.reportWokeCommander(noteTitle: "task-report:5:finished") == true)
        #expect(TaskReport.reportWokeCommander(noteTitle: "task-report:remote:abc:9:finished") == true)
        #expect(TaskReport.reportWokeCommander(noteTitle: "task-report:5:needs-you") == false)
        #expect(TaskReport.reportWokeCommander(noteTitle: "task-report:5:failed") == true)
        #expect(TaskReport.reportWokeCommander(noteTitle: "task-report:remote:abc:9:needs-you") == true)
        #expect(TaskReport.reportWokeCommander(noteTitle: "Merged") == nil)
        #expect(TaskReport.reportWokeCommander(noteTitle: "merge-report:5:resolved") == false)
        #expect(TaskReport.reportWokeCommander(noteTitle: "merge-report:5:blocked") == true)
        #expect(TaskReport.reportWokeCommander(noteTitle: "merge-report:5:needs-user") == true)
        #expect(TaskReportState.of(ChatStage.Facts(hold: RunHold(reason: .stepFailed, stepId: "build", message: "x", handledBy: .pilot))) == nil)
    }

    @Test func wakeFlagsForEveryState() {
        let local = Dictionary(uniqueKeysWithValues: TaskReportState.allCases.map { ($0, $0.wakesCommander) })
        let remote = Dictionary(uniqueKeysWithValues: TaskReportState.allCases.map { ($0, $0.wakesCommanderForRemoteTask) })
        #expect(local == [.readyToMerge: false, .needsYou: false, .gateDecision: false, .finished: true, .failed: true])
        #expect(remote == [.readyToMerge: false, .needsYou: true, .gateDecision: true, .finished: true, .failed: true])
    }

    func wakes(_ setup: Setup, owner: Agent, task: Chat) -> [String] {
        helper.sent(setup, to: owner).filter { $0.contains("Saturn task update (not written by the user): task \(task.id!) ") }
    }

    @Test func aFinishedTaskWakesTheCommanderOnceWithAFollowUpPrompt() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let (main, owner) = try await helper.mainChat(setup, chat)
        let task = try helper.task(setup, parent: main, title: "Done")
        let database = setup.harness.database

        try database.setFinished(taskId: task.id!, at: .now)
        try await waitUntil { wakes(setup, owner: owner, task: task).count == 1 }
        #expect(wakes(setup, owner: owner, task: task).first == TaskReport.chatOwnerPrompt(task, state: .finished))
        #expect(try chat.pendingTaskUpdatesNote(taskId: main.id!)?.contains("Done") != true)

        try database.setFinished(taskId: task.id!, at: .now)
        chat.taskReport.check()
        let restarted = TaskReport(chat: chat, now: .distantPast)
        restarted.check()
        try await Task.sleep(for: .milliseconds(300))
        #expect(reports(setup, in: main).count == 1)
        #expect(wakes(setup, owner: owner, task: task).count == 1)
    }

    @Test func pendingUpdatesLeaveOutNotesThatWokeTheCommander() async throws {
        let (setup, chat, reviews, _) = try await make()
        defer { reviews.stopListening(); setup.harness.cleanUp() }
        let database = setup.harness.database
        let main = try database.insert(Chat(projectId: setup.project.id!, title: "Quiet", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now))
        for (text, title) in [("Task “Done” finished", "task-report:7:finished"), ("Task “Ship” is ready to merge", "task-report:8:ready-to-merge"),
                              ("Task “Far” finished", "task-report:remote:abc:9:finished")] {
            try database.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .note, text: text, title: title, createdAt: .now))
        }
        #expect(try chat.pendingTaskUpdatesNote(taskId: main.id!) == "Saturn task updates since your last turn (not written by the user):\n- Task “Ship” is ready to merge")
    }

    @Test func theFinishedPromptAsksForAFollowUpAndANoteToTheUser() throws {
        let task = Chat(id: 5, projectId: 1, title: "Ship", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
        let prompt = TaskReport.chatOwnerPrompt(task, state: .finished)
        #expect(prompt.hasPrefix("Saturn task update (not written by the user): task 5 “Ship” finished. Link: saturn://chat/5"))
        #expect(prompt.contains("read the task's chat with `mcp__saturn__read_chat`"))
        #expect(prompt.contains("check the project's merge queue with `mcp__saturn__merge_queue`"))
        #expect(prompt.contains("for a decision only the user can make, ask with `mcp__saturn__ask_human`"))
        #expect(prompt.contains("Always end with a short message to the user saying the task finished and what happens next, or that nothing does."))
        let failed = TaskReport.chatOwnerPrompt(task, state: .failed)
        let find = try #require(failed.range(of: HandoffTool.readChat.qualifiedName))
        let fix = try #require(failed.range(of: HandoffTool.messageTask.qualifiedName))
        #expect(find.lowerBound < fix.lowerBound)
        #expect(!failed.contains("Always end with a short message to the user"))

        let monitor = "wake you as Saturn task updates when they fail or finish. When a task finishes, follow up"
        let tellUser = "always tell the user briefly that it finished and what happens next"
        #expect(AgentKind.commanderPrompt.contains(monitor) && AgentKind.commanderPrompt.contains(tellUser))
        #expect(General.prompt.contains(monitor) && General.prompt.contains(tellUser))
    }

    @Test func theCommanderPromptSaysTaskCardsReachTheUserDirectly() {
        let task = Chat(id: 5, projectId: 1, title: "Ship", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
        let prompt = TaskReport.chatOwnerPrompt(task, state: .failed)
        #expect(prompt.contains("already show in this chat, and the user answers them there directly"))
        #expect(prompt.contains("don't re-ask them with `mcp__saturn__ask_human`"))
        #expect(AgentKind.commanderPrompt.contains("the user answers it here directly"))
        #expect(AgentRuntime.taskCardsGuide.contains("either answer resolves it in both"))
    }
}
