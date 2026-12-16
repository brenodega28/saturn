import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct ChatClearTests {
    func withHarness(_ body: (DaemonHarness) async throws -> Void) async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        do {
            try await body(h)
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    func commanderChat(_ h: DaemonHarness) throws -> Chat {
        let project = try h.host.database.openProject(at: h.repo.root)
        return try h.host.database.ensureMainChat(projectId: project.id!)
    }

    func turns(_ h: DaemonHarness) -> [String] {
        ((try? String(contentsOf: h.bin.appending(path: "turns.log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func launches(_ h: DaemonHarness) -> [String] {
        ((try? String(contentsOf: h.bin.appending(path: "args.log"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func visible(_ h: DaemonHarness, _ chat: Chat) throws -> [String] {
        try h.host.database.chatMessages(taskId: chat.id!).map(\.text)
    }

    func sendAndWaitForReply(_ h: DaemonHarness, _ text: String, to chat: Chat) async throws {
        let before = try h.host.database.chatMessages(taskId: chat.id!).filter { $0.kind == .agent }.count
        try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: text))
        try await waitUntil(timeout: .seconds(20)) {
            ((try? h.host.database.chatMessages(taskId: chat.id!)) ?? []).filter { $0.kind == .agent }.count > before
        }
        let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
        try await waitUntil(timeout: .seconds(20)) { h.host.runtime.session(for: owner)?.isRunning == false }
    }

    @Test func clearingTheCommanderHidesTheThreadAndStartsAFreshSession() async throws {
        try await withHarness { h in
            let chat = try commanderChat(h)
            try await sendAndWaitForReply(h, "remember the word PELICAN", to: chat)
            let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
            let oldSession = try #require(owner.sessionId)

            let cleared = try await h.host.perform(ChatCommands.Clear(chatID: chat.id!))

            #expect(cleared.hasClearedHistory)
            #expect(try visible(h, chat) == [ChatSession.clearedNote])
            let stored = try h.host.database.allChatMessages(taskId: chat.id!)
            #expect(stored.contains { $0.text == "remember the word PELICAN" && $0.clearedAt != nil })
            #expect(try h.host.database.agent(id: owner.id!)?.sessionId == nil)

            let launchesBefore = launches(h).count
            try await sendAndWaitForReply(h, "what now", to: chat)
            let launch = try #require(launches(h).dropFirst(launchesBefore).first)
            #expect(!launch.contains("--resume"))
            #expect(!launch.contains(oldSession))
            let firstTurn = try #require(turns(h).last)
            #expect(firstTurn.contains("what now"))
            #expect(!firstTurn.contains("PELICAN"))
            #expect(!firstTurn.contains("fresh session to keep context lean"))
            #expect(try visible(h, chat).first == ChatSession.clearedNote)
        }
    }

    @Test func clearingMidTurnStopsTheTurnBeforeStamping() async throws {
        try await withHarness { h in
            let chat = try commanderChat(h)
            try await h.host.perform(ChatCommands.Send(chatID: chat.id!, text: "SLOW-CHAT take your time"))
            let owner = try #require(try h.host.database.chatOwner(taskId: chat.id!))
            try await waitUntil(timeout: .seconds(20)) {
                (h.host.runtime.session(for: owner)?.transcript.entries ?? []).contains {
                    if case .assistant(let text) = $0.content { text.contains("Late output") } else { false }
                }
            }

            _ = try await h.host.perform(ChatCommands.Clear(chatID: chat.id!))

            #expect(h.host.runtime.session(for: owner)?.isRunning == false)
            try await Task.sleep(for: .milliseconds(80))
            #expect(try visible(h, chat) == [ChatSession.clearedNote])
            let late = try h.host.database.allChatMessages(taskId: chat.id!).filter { $0.text.contains("Late output") }
            #expect(!late.isEmpty && late.allSatisfy { $0.clearedAt != nil })
            #expect(try h.host.database.agent(id: owner.id!)?.sessionId == nil)
        }
    }

    @Test func aGeneralChatCanBeCleared() async throws {
        try await withHarness { h in
            let chat = try h.host.database.generalChat()
            try await sendAndWaitForReply(h, "hello General", to: chat)

            _ = try await h.host.perform(ChatCommands.Clear(chatID: chat.id!))

            #expect(try visible(h, chat) == [ChatSession.clearedNote])
        }
    }

    @Test func aPilotChatIsRefusedWithoutChanges() async throws {
        try await withHarness { h in
            let main = try commanderChat(h)
            let now = Date()
            let task = try h.host.database.insert(Chat(
                projectId: main.projectId, title: "Fix it", body: "", source: .chat, status: .incoming, kind: .task, parentChatId: main.id, createdAt: now, updatedAt: now
            ))
            try h.host.database.insert(ChatMessage(projectId: main.projectId, taskId: task.id!, kind: .user, text: "keep me", createdAt: now))

            do {
                _ = try await h.host.perform(ChatCommands.Clear(chatID: task.id!))
                Issue.record("Clearing a Pilot chat should fail")
            } catch {
                #expect(error.localizedDescription.contains(ChatSessionError.clearOnlyMainChats.errorDescription!))
            }

            #expect(try visible(h, task) == ["keep me"])
            #expect(try h.host.database.task(id: task.id!)?.hasClearedHistory == false)
        }
    }

    @Test func clearingLeavesTasksApprovalsAndReadChatAlone() async throws {
        try await withHarness { h in
            let main = try commanderChat(h)
            let now = Date()
            let task = try h.host.database.insert(Chat(
                projectId: main.projectId, title: "Fix it", body: "", source: .chat, status: .incoming, kind: .task, parentChatId: main.id, createdAt: now, updatedAt: now
            ))
            try h.host.database.insert(ChatMessage(projectId: main.projectId, taskId: task.id!, kind: .agent, text: "task work", createdAt: now))
            try h.host.database.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .user, text: "plan the work", createdAt: now))
            let question = try h.host.database.createChatRequest(ChatRequest(projectId: main.projectId, taskId: main.id, kind: .question, title: "Ship it?", createdAt: now))
            let reader = ChatReader(database: h.host.database, paths: h.paths)
            let taskRead = try reader.read(ChatReadRequest(requestID: task.id!, section: .messages))
            let mainRead = try reader.read(ChatReadRequest(requestID: main.id!, section: .messages))

            _ = try await h.host.perform(ChatCommands.Clear(chatID: main.id!))

            #expect(try h.host.database.tasks(parentChatId: main.id!).map(\.id) == [task.id])
            #expect(try h.host.database.chatRequests(taskId: main.id!).first { $0.id == question.id }?.status == .open)
            #expect(try visible(h, task) == ["task work"])
            #expect(try reader.read(ChatReadRequest(requestID: task.id!, section: .messages)) == taskRead)
            #expect(try reader.read(ChatReadRequest(requestID: main.id!, section: .messages)).contains("plan the work"))
            #expect(mainRead.contains("plan the work"))
        }
    }

    @Test func clearingDeniesOpenSpecsButKeepsProposalsSetupAndPermissionCards() async throws {
        try await withHarness { h in
            let main = try commanderChat(h)
            let db = h.host.database
            let now = Date()
            try db.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .user, text: "draft a spec", createdAt: now))
            try db.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .proposal, text: "old idea", title: "Old", status: .dismissed, createdAt: now))
            let proposal = try db.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .proposal, text: "build it", title: "Build", status: .open, createdAt: now))
            let setup = try db.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .setupProposal, text: "{}", title: "Project setup", status: .open, createdAt: now))
            let permission = try db.insert(ChatMessage(projectId: main.projectId, taskId: main.id!, kind: .permission, text: "curl example.com", createdAt: now, permissionStatus: .pending))
            let store = SpecStore(paths: h.paths, database: db)
            let document = SpecDocument(title: "Refunds")
            try store.write(document, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "refunds"))
            let draft = try db.insertSpecDraft(
                projectId: main.projectId, taskId: main.id!, title: "Refunds",
                info: SpecDraftInfo(document: document, review: SpecReviewStatus(), draftId: "refunds"), at: now
            )

            _ = try await h.host.perform(ChatCommands.Clear(chatID: main.id!))

            let ids = try db.chatMessages(taskId: main.id!).map(\.id)
            #expect(ids.contains(proposal.id) && ids.contains(setup.id) && ids.contains(permission.id))
            #expect(!ids.contains(draft.id))
            #expect(try visible(h, main).filter { $0 == "draft a spec" || $0 == "old idea" }.isEmpty)
            #expect(try db.openSpecDraft(taskId: main.id!) == nil)
            #expect(try db.openSpecDrafts(chatId: main.id!).isEmpty)
            #expect(try db.chatMessage(id: draft.id!)?.status == .denied)
            #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "refunds")?.status == .rejected)
            let history = try await h.host.perform(ChatCommands.ClearedHistory(chatID: main.id!))
            #expect(history.sections.first?.messages.contains { $0.id == draft.id && $0.status == .denied } == true)
            #expect(try db.openProposalChatIDs(projectId: main.projectId).contains(main.id!))
            let cleared = try #require(try db.task(id: main.id!))
            let thread = RequestThread(task: cleared, messages: try db.chatMessages(taskId: main.id!), runs: [], timelines: [:], requests: [], heldRunIDs: [])
            let threadIDs = thread.items.map(\.id)
            #expect(threadIDs.contains("message-\(proposal.id!)"))
            #expect(!threadIDs.contains("message-\(draft.id!)"))

            await #expect(throws: (any Error).self) {
                _ = try await h.host.perform(ChatCommands.ApproveSpec(chatID: main.id!, draftID: "refunds"))
            }
        }
    }

    @Test func denySpecThroughTheDaemonClosesTheCardAndBlocksApproval() async throws {
        try await withHarness { h in
            let main = try commanderChat(h)
            let db = h.host.database
            let store = SpecStore(paths: h.paths, database: db)
            let document = SpecDocument(title: "Refunds")
            try store.write(document, to: store.draftURL(projectId: main.projectId, taskId: main.id!, draftId: "refunds"))
            let draft = try db.insertSpecDraft(
                projectId: main.projectId, taskId: main.id!, title: "Refunds",
                info: SpecDraftInfo(document: document, review: SpecReviewStatus(), draftId: "refunds")
            )

            _ = try await h.host.perform(ChatCommands.DenySpec(chatID: main.id!))

            #expect(try db.chatMessage(id: draft.id!)?.status == .denied)
            #expect(try store.draft(projectId: main.projectId, taskId: main.id!, draftId: "refunds")?.status == .rejected)
            do {
                _ = try await h.host.perform(ChatCommands.ApproveSpec(chatID: main.id!, draftID: "refunds"))
                Issue.record("Approving a denied spec should fail")
            } catch {
                #expect(error.localizedDescription.contains(SpecDenyError.denied.errorDescription!))
            }
            #expect(try db.tasks(parentChatId: main.id!).isEmpty)
        }
    }

    @Test func clearedHistoryGroupsEachClearNewestFirst() async throws {
        try await withHarness { h in
            let chat = try commanderChat(h)
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            try h.host.database.insert(ChatMessage(projectId: chat.projectId, taskId: chat.id!, kind: .user, text: "first", createdAt: start))
            _ = try await h.host.chatSession.clear(chat: chat, now: start.addingTimeInterval(60))
            try h.host.database.insert(ChatMessage(projectId: chat.projectId, taskId: chat.id!, kind: .user, text: "second", createdAt: start.addingTimeInterval(120)))
            _ = try await h.host.chatSession.clear(chat: chat, now: start.addingTimeInterval(180))

            let history = try await h.host.perform(ChatCommands.ClearedHistory(chatID: chat.id!))

            #expect(history.sections.count == 2)
            #expect(history.sections.map(\.clearedAt) == [start.addingTimeInterval(180), start.addingTimeInterval(60)])
            #expect(history.sections[0].messages.map(\.text) == [ChatSession.clearedNote, "second"])
            #expect(history.sections[1].messages.map(\.text) == ["first"])
            #expect(try visible(h, chat) == [ChatSession.clearedNote])
        }
    }

    @Test func aChatNeverClearedHasNoHistory() async throws {
        try await withHarness { h in
            let chat = try commanderChat(h)
            #expect(!chat.hasClearedHistory)
            #expect(try await h.host.perform(ChatCommands.ClearedHistory(chatID: chat.id!)).sections.isEmpty)
        }
    }
}

@Suite struct ChatClearStorageTests {
    @Test func theMigrationAddsNullableClearedColumnsAndKeepsOldMessagesVisible() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v39-resolve-retired-requests")
        let now = Date()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt) VALUES (1, 'p', '/tmp/p', 1, ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, createdAt, updatedAt) VALUES (10, 1, 'Commander', 'chat', 'incoming', 'chat', ?, ?)", arguments: [now, now])
            try db.execute(sql: "INSERT INTO chatMessage (projectId, taskId, kind, text, createdAt) VALUES (1, 10, 'user', 'old', ?)", arguments: [now])
        }

        let database = try AppDatabase(queue)

        let columns = try database.writer.read { db in try db.columns(in: "chatMessage").first { $0.name == "clearedAt" } }
        #expect(columns?.isNotNull == false)
        let taskColumn = try database.writer.read { db in try db.columns(in: "task").first { $0.name == "lastClearedAt" } }
        #expect(taskColumn?.isNotNull == false)
        #expect(try database.chatMessages(taskId: 10).map(\.text) == ["old"])
        #expect(try database.task(id: 10)?.hasClearedHistory == false)
    }

    @Test func theThreadQueryHidesClearedMessages() throws {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: URL(fileURLWithPath: "/tmp/clear-\(UUID().uuidString)"))
        let chat = try database.ensureMainChat(projectId: project.id!)
        let now = Date()
        try database.insert(ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .user, text: "before", createdAt: now))
        let cleared = try #require(try database.clearChatMessages(chatId: chat.id!, note: ChatSession.clearedNote, at: now.addingTimeInterval(1)))
        try database.insert(ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .user, text: "after", createdAt: now.addingTimeInterval(2)))

        #expect(try database.chatMessages(taskId: chat.id!).map(\.text) == [ChatSession.clearedNote, "after"])
        #expect(try database.allChatMessages(taskId: chat.id!).map(\.text) == ["before", ChatSession.clearedNote, "after"])
        #expect(cleared.hasClearedHistory)
        #expect(try database.task(id: chat.id!)?.lastClearedAt != nil)
    }

    @Test func theThreadHidesRunsAndAnsweredQuestionsFromBeforeTheClear() throws {
        let now = Date()
        var chat = Chat(id: 1, projectId: 1, title: "Commander", body: "", source: .chat, status: .incoming, createdAt: now, updatedAt: now)
        chat.lastClearedAt = now.addingTimeInterval(10)
        let ended = Run(id: 1, projectId: 1, taskId: 1, workflow: "w", status: .succeeded, startedAt: now, endedAt: now.addingTimeInterval(5))
        let active = Run(id: 2, projectId: 1, taskId: 1, workflow: "w", status: .running, startedAt: now)
        let answered = ChatRequest(id: 1, projectId: 1, taskId: 1, kind: .question, title: "Old?", status: .answered, createdAt: now, resolvedAt: now)
        let note = ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .note, text: ChatSession.clearedNote, createdAt: now.addingTimeInterval(10))

        let thread = RequestThread(task: chat, messages: [note], runs: [ended, active], timelines: [:], requests: [answered], heldRunIDs: [])

        #expect(thread.items.map(\.id) == ["run-2", "message-1"])
    }

    @Test func recentExchangesStartAfterTheLastClear() {
        var transcript = Transcript(lines: [])
        transcript.apply(.userMessage("old question"))
        transcript.apply(.assistantText("old answer"))
        transcript.apply(.notice(.cleared, detail: nil))
        transcript.apply(.userMessage("new question"))
        transcript.apply(.assistantText("new answer"))

        let exchanges = ProviderFailover.recentExchanges(from: transcript, excludingLastUserText: "", maxChars: 8_000)

        #expect(exchanges == "User: new question\n\nAssistant: new answer")
    }
}
