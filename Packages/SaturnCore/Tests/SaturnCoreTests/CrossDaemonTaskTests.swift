import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
private enum CrossDaemonText {
    static let listTasks = "`mcp__saturn__list_tasks`"
    static let readChat = "`mcp__saturn__read_chat`"
    static let messageTask = "`mcp__saturn__message_task`"

    static func activePrompt(task: Int64, daemon: String, title: String, place: String, phrase: String, runsOn: String) -> String {
        "Saturn task update (not written by the user): task \(task) “\(title)” \(place) \(phrase). Link: saturn://chat/\(task)?daemon=\(daemon)\n"
            + "It runs on \(runsOn) (daemon \(daemon)) and its Pilot handles the work. Check it with \(listTasks) or \(readChat) (pass that daemon), "
            + "pass instructions with \(messageTask) (pass that daemon), and tell the user briefly when it matters to them."
    }

    static func finishedPrompt(task: Int64, daemon: String, title: String, place: String) -> String {
        "Saturn task update (not written by the user): task \(task) “\(title)” \(place) finished. Link: saturn://chat/\(task)?daemon=\(daemon)\n"
            + TaskReport.finishedFollowUp(readChat: "\(readChat) (pass daemon \(daemon))")
    }

    static func failedPrompt(task: Int64, daemon: String, title: String, place: String, runsOn: String) -> String {
        "Saturn task update (not written by the user): task \(task) “\(title)” \(place) failed. Link: saturn://chat/\(task)?daemon=\(daemon)\n"
            + "It runs on \(runsOn) (daemon \(daemon)). "
            + TaskReport.failedFollowUp(readChat: "\(readChat) (pass daemon \(daemon))", messageTask: "\(messageTask) (pass daemon \(daemon))")
    }

    static func prompts(in host: SaturnHost, chat: Chat) -> [String] {
        guard let owner = try? host.database.chatOwner(taskId: chat.id!) else { return [] }
        return (host.runtime.session(for: owner)?.transcript.entries ?? []).compactMap { entry in
            guard case .user(let text) = entry.content, text.hasPrefix("Saturn task update") else { return nil }
            return text
        }
    }
}

@MainActor
@Suite(.serialized) struct CrossDaemonTaskSSHTests {
    private func rename(_ task: Chat, to title: String, on host: SaturnHost) async throws {
        try await host.database.writer.write { db in
            try db.execute(sql: "UPDATE task SET title = ? WHERE id = ?", arguments: [title, task.id!])
        }
    }

    @Test func aReportUsesTheRenamedTitleButTheStoredTitleStays() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Colours")
        let id = task.id!
        let daemon = pair.remoteID.uuidString.lowercased()
        let place = "in \(pair.remoteProject.name) · SSH · build-box"
        try await rename(task, to: "Brighter colours", on: pair.remote.host)
        try await pair.local.host.database.writer.write { db in try db.execute(sql: "UPDATE remoteTask SET daemonId = upper(daemonId)") }
        try pair.askQuestion(on: task)
        try await pair.register()

        try await waitUntil(timeout: .seconds(15)) { pair.reports().count == 1 }
        let report = try #require(pair.reports().first)
        #expect(report.text == "Task “Brighter colours” \(place) needs you — saturn://chat/\(id)?daemon=\(daemon)")
        #expect(report.title == "task-report:remote:\(daemon):\(id):needs-you")
        #expect(report.projectId == pair.originChat.projectId && report.kind == .note)

        let expected = CrossDaemonText.activePrompt(
            task: id, daemon: daemon, title: "Brighter colours", place: place, phrase: "needs you", runsOn: "build-box’s daemon"
        )
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat) == [expected])

        try await waitUntil(timeout: .seconds(5)) {
            (try? pair.local.host.database.remoteTasks(originChatId: pair.originChat.id!).first?.lastState) == "needs-you"
        }
        #expect(try pair.local.host.database.remoteTasks(originChatId: pair.originChat.id!).first?.title == "Colours")
        let lines = await pair.local.host.remoteTasks.remoteTaskLines(originChatId: pair.originChat.id!)
        #expect(lines.count == 1 && lines.first?.hasPrefix("- task \(id) “Colours” \(place), daemon \(daemon): status ") == true)
        await pair.cleanUp()
    }

    @Test func aLinkIsTheSameForUpperAndLowerCaseDaemonIdsAndDropsAnUnreadableOne() {
        let id = "0F8FAD5B-D9CB-469F-A165-70867728950E"
        var ref = RemoteTaskRef(
            destination: "build-box", daemonId: id, remoteTaskId: 7, remoteProjectId: 1, projectName: "far", title: "Links", originChatId: 1
        )
        #expect(ref.link == "saturn://chat/7?daemon=0f8fad5b-d9cb-469f-a165-70867728950e")
        ref.daemonId = id
        #expect(ref.link == "saturn://chat/7?daemon=0f8fad5b-d9cb-469f-a165-70867728950e")
        ref.daemonId = "Not-A-Daemon"
        #expect(ref.link == "saturn://chat/7")
    }

    @Test func aFinishedTaskWakesTheCommanderWithTheWholeFollowUp() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Shipped")
        _ = try pair.remote.host.database.setFinished(taskId: task.id!, at: .now)
        try await pair.register()

        let expected = CrossDaemonText.finishedPrompt(
            task: task.id!, daemon: pair.remoteID.uuidString.lowercased(), title: "Shipped", place: "in \(pair.remoteProject.name) · SSH · build-box"
        )
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat) == [expected])
        await pair.cleanUp()
    }

    @Test func aFailedTaskWakesTheCommanderWithTheWholeRecoveryPrompt() async throws {
        let pair = try await FleetPair.make()
        let task = try pair.remoteTask("Broken")
        try await pair.remote.host.database.writer.write { db in
            var run = Run(projectId: task.projectId, taskId: task.id!, workflow: "small-task", status: .failed, startedAt: .now, endedAt: .now)
            try run.insert(db)
        }
        try await pair.register()

        let expected = CrossDaemonText.failedPrompt(
            task: task.id!, daemon: pair.remoteID.uuidString.lowercased(), title: "Broken",
            place: "in \(pair.remoteProject.name) · SSH · build-box", runsOn: "build-box’s daemon"
        )
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.local.host, chat: pair.originChat) == [expected])
        await pair.cleanUp()
    }

    @Test func listLinesCoverIdleRunningGoneAndUnreachableTasks() async throws {
        let pair = try await FleetPair.make()
        let idle = try pair.remoteTask("Idle")
        let running = try pair.remoteTask("Running")
        try await pair.remote.host.database.writer.write { db in
            var run = Run(projectId: running.projectId, taskId: running.id!, workflow: "small-task", currentStep: "check:lint", status: .running, startedAt: .now)
            try run.insert(db)
        }
        try pair.local.host.database.insert(RemoteTaskRef(
            destination: FleetPair.destination, daemonId: pair.remoteID.uuidString, remoteTaskId: 9_999, remoteProjectId: pair.remoteProject.id!,
            projectName: pair.remoteProject.name, title: "Lost", originChatId: pair.originChat.id!, lastState: "failed"
        ))
        try await pair.register()

        let place = "in \(pair.remoteProject.name) · SSH · build-box, daemon \(pair.remoteID.uuidString.lowercased()): "
        let zero = 0.0.formatted(.currency(code: "USD"))
        let online = await pair.local.host.remoteTasks.remoteTaskLines(originChatId: pair.originChat.id!)
        #expect(online == [
            "- task \(idle.id!) “Idle” \(place)status open; stage idle; cost \(zero)",
            "- task \(running.id!) “Running” \(place)status open; stage building; step “lint”; cost \(zero)",
            "- task 9999 “Lost” \(place)gone from build-box",
        ])

        await pair.remote.host.stop()
        try await waitUntil(timeout: .seconds(10)) { pair.local.host.fleet.statuses.first?.state != .connected }
        let offline = await pair.local.host.remoteTasks.remoteTaskLines(originChatId: pair.originChat.id!)
        #expect(offline == [
            "- task \(idle.id!) “Idle” \(place)build-box is unreachable; last report none",
            "- task \(running.id!) “Running” \(place)build-box is unreachable; last report none",
            "- task 9999 “Lost” \(place)build-box is unreachable; last report failed",
        ])
        await pair.cleanUp()
    }
}

@MainActor
@Suite(.serialized) struct CrossDaemonTaskMachineTests {
    private func machineTask(_ title: String, in pair: GuestPair, report: String? = nil) throws -> Int64 {
        let task = try pair.member.host.database.insert(Chat(
            projectId: pair.memberProject.id!, title: title, body: "Do it there.", source: .chat, status: .incoming, kind: .task, createdAt: .now, updatedAt: .now
        ))
        try track(task.id!, title, in: pair, report: report)
        return task.id!
    }

    private func track(_ id: Int64, _ title: String, in pair: GuestPair, report: String? = nil) throws {
        let guest = try #require(pair.home.host.chatSession.guest)
        guest.state.machineTasks.append(GuestCommanderState.MachineTask(
            daemon: pair.memberID, homeProjectID: pair.homeProject.id!, memberProjectID: pair.memberProject.id!, taskID: id, title: title,
            originChatID: pair.chatID, machineName: "Build Box", projectName: pair.homeProject.name, lastState: report, createdAt: .now
        ))
    }

    private func reports(_ pair: GuestPair) -> [ChatMessage] {
        pair.messages().filter { $0.title?.hasPrefix("task-report:remote:") == true }
    }

    @Test func aReportSavesTheRenamedTitleAndUsesTheMachinesCurrentName() async throws {
        let pair = try await GuestPair.make()
        let id = try machineTask("Colours", in: pair)
        let guest = try #require(pair.home.host.chatSession.guest)
        let daemon = pair.memberID.uuidString.lowercased()
        try await pair.member.host.database.writer.write { db in
            try db.execute(sql: "UPDATE task SET title = 'Brighter colours' WHERE id = ?", arguments: [id])
        }
        try pair.member.host.database.createChatRequest(ChatRequest(
            projectId: pair.memberProject.id!, taskId: id, kind: .question, title: "Pilot asks", body: "Blue or green?", createdAt: .now
        ))
        pair.homeDirectory.projects[pair.homeProject.id!]?[1].name = "Forge"

        await guest.syncMachineTasks()

        let place = "in \(pair.homeProject.name) · Forge"
        let report = try #require(reports(pair).first)
        #expect(report.text == "Task “Brighter colours” \(place) needs you — saturn://chat/\(id)?daemon=\(daemon)")
        #expect(report.title == "task-report:remote:\(daemon):\(id):needs-you")
        #expect(report.projectId == pair.homeProject.id && report.kind == .note)
        #expect(guest.state.machineTasks.first?.title == "Brighter colours")
        #expect(guest.state.machineTasks.first?.lastState == "needs-you")
        #expect(guest.state.machineTasks.first?.machineName == "Build Box")

        let expected = CrossDaemonText.activePrompt(
            task: id, daemon: daemon, title: "Brighter colours", place: place, phrase: "needs you", runsOn: "Forge"
        )
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat) == [expected])
        await pair.cleanUp()
    }

    @Test func readyToMergeIsNotedWithoutWakingTheCommanderButFinishingWakesIt() async throws {
        let pair = try await GuestPair.make()
        let id = try machineTask("Shipped", in: pair)
        let guest = try #require(pair.home.host.chatSession.guest)
        let task = try #require(guest.state.machineTasks.first)
        let daemon = pair.memberID.uuidString.lowercased()
        let place = "in \(pair.homeProject.name) · Build Box"

        guest.post(.readyToMerge, for: task)
        guest.post(.finished, for: task)

        let link = "saturn://chat/\(id)?daemon=\(daemon)"
        #expect(reports(pair).map(\.text) == ["Task “Shipped” \(place) is ready to merge — \(link)", "Task “Shipped” \(place) finished — \(link)"])
        #expect(reports(pair).map(\.title) == ["task-report:remote:\(daemon):\(id):ready-to-merge", "task-report:remote:\(daemon):\(id):finished"])
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat) == [
            CrossDaemonText.finishedPrompt(task: id, daemon: daemon, title: "Shipped", place: place)
        ])
        await pair.cleanUp()
    }

    @Test func aFailedTaskWakesTheCommanderWithTheWholeRecoveryPrompt() async throws {
        let pair = try await GuestPair.make()
        let id = try machineTask("Broken", in: pair)
        let guest = try #require(pair.home.host.chatSession.guest)
        guest.post(.failed, for: try #require(guest.state.machineTasks.first))

        let expected = CrossDaemonText.failedPrompt(
            task: id, daemon: pair.memberID.uuidString.lowercased(), title: "Broken", place: "in \(pair.homeProject.name) · Build Box", runsOn: "Build Box"
        )
        try await waitUntil(timeout: .seconds(15)) { !CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat).isEmpty }
        #expect(CrossDaemonText.prompts(in: pair.home.host, chat: pair.chat) == [expected])
        await pair.cleanUp()
    }

    @Test func listLinesCoverIdleGoneUnreachableAndRemovedMachines() async throws {
        let pair = try await GuestPair.make()
        let idle = try machineTask("Idle", in: pair)
        let running = try machineTask("Running", in: pair)
        try await pair.member.host.database.writer.write { db in
            var run = Run(projectId: pair.memberProject.id!, taskId: running, workflow: "small-task", currentStep: "check:lint", status: .running, startedAt: .now)
            try run.insert(db)
        }
        try track(9_999, "Lost", in: pair, report: "failed")
        let guest = try #require(pair.home.host.chatSession.guest)
        let place = "in \(pair.homeProject.name) · Build Box, daemon \(pair.memberID.uuidString.lowercased()): "
        let zero = 0.0.formatted(.currency(code: "USD"))

        #expect(await guest.taskLines(originChatId: pair.chatID) == [
            "- task \(idle) “Idle” \(place)status open; stage idle; cost \(zero)",
            "- task \(running) “Running” \(place)status open; stage building; step “lint”; cost \(zero)",
            "- task 9999 “Lost” \(place)gone from Build Box",
        ])

        pair.homeRouter.offline = [pair.memberID]
        #expect(await guest.taskLines(originChatId: pair.chatID) == [
            "- task \(idle) “Idle” \(place)Build Box is unreachable; last report none",
            "- task \(running) “Running” \(place)Build Box is unreachable; last report none",
            "- task 9999 “Lost” \(place)Build Box is unreachable; last report failed",
        ])

        pair.homeDirectory.projects[pair.homeProject.id!]?[1].removedAt = .now
        #expect(await guest.taskLines(originChatId: pair.chatID) == [
            "- task \(idle) “Idle” \(place)Build Box was removed from this project, so this task is read-only; last report none",
            "- task \(running) “Running” \(place)Build Box was removed from this project, so this task is read-only; last report none",
            "- task 9999 “Lost” \(place)Build Box was removed from this project, so this task is read-only; last report failed",
        ])
        await pair.cleanUp()
    }
}
