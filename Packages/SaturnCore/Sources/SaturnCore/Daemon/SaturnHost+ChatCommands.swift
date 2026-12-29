import Foundation

extension SaturnHost {
    func registerChatCommands() {
        registerGuestCommanderCommands()
        router.register(ChatCommands.Create.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            return try await chatSession.createRequest(
                command.text, attachments: command.attachments, in: project,
                chatModel: command.chatModel, chatEffort: command.chatEffort
            )
        }
        router.register(ChatCommands.CreateEmpty.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return try database.startNewMainChat(projectId: command.projectID, title: command.title, body: command.body)
        }
        router.register(ChatCommands.Send.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            try await chatSession.send(command.text, attachments: command.attachments, to: chat, in: try requireProject(chat.projectId))
            return Done()
        }
        router.register(ChatCommands.Close.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            let project = try requireProject(chat.projectId)
            let git = try requireGit(for: project)
            return try await Self.refusingDependents {
                try await chatSession.close(chat, as: command.reason, withDependents: command.withDependents, in: project, git: git)
            }
        }
        router.register(ChatCommands.Dependents.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            let dependents = try database.openDependents(of: command.chatID)
            return ChatCommands.DependentTasks(dependents: dependents.compactMap { task in task.id.map { .init(id: $0, title: task.title) } })
        }
        router.register(ChatCommands.ReviewSpec.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            return await specReviews.status(taskId: command.chatID, draftId: command.draftID)
        }
        router.register(ChatCommands.ApproveSpec.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            if chat.isClosed {
                throw CommandFailure(code: .failed, message: "This request is closed. Send a message to reopen it first.")
            }
            guard let runID = try await approveSpec(SpecKey(taskId: command.chatID, draftId: command.draftID)) else {
                throw CommandFailure(code: .failed, message: "The run started without an id.")
            }
            return runID
        }
        router.register(ChatCommands.DenySpec.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            try await chatSession.denySpec(chatId: command.chatID, draftId: command.draftID)
            return Done()
        }
        router.register(ChatCommands.UpdateSpecWorker.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            let edit = SpecWorkerEdit(
                chatId: command.chatID, draftId: command.draftID, taskKey: command.taskKey, index: command.index, role: command.role, model: command.model
            )
            return try SpecWorkerEditor(database: database, paths: paths).apply(edit)
        }
        router.register(ChatCommands.StopTask.self) { [unowned self] command in
            ChatCommands.TaskStopped(stoppedAt: try await chatSession.stopTask(try requireChat(command.chatID)))
        }
        router.register(ChatCommands.NewMainChat.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return try database.startNewMainChat(projectId: command.projectID, reusingEmpty: true)
        }
        router.register(ChatCommands.MainChat.self) { [unowned self] command in
            _ = try requireProject(command.projectID)
            return try database.ensureMainChat(projectId: command.projectID)
        }
        router.register(ChatCommands.GeneralChat.self) { [unowned self] _ in
            try database.generalChat()
        }
        router.register(ChatCommands.NewGeneralChat.self) { [unowned self] _ in
            try database.startNewMainChat(projectId: try database.globalProject().id ?? -1, reusingEmpty: true)
        }
        router.register(ChatCommands.Read.self) { [unowned self] command in
            var request = command.request
            request.daemon = nil
            return try ChatReader(database: database, paths: paths).read(request)
        }
        router.register(ChatCommands.SetPeers.self) { [unowned self] command in
            chatRelay.peers = command.peers.filter { $0.id != identity.id }
            return Done()
        }
        router.register(ChatCommands.AnswerRelay.self) { [unowned self] command in
            chatRelay.answer(command.answer)
            return Done()
        }
        router.register(ChatCommands.Finish.self) { [unowned self] command in
            try chatSession.finish(try requireChat(command.chatID))
            return Done()
        }
        router.register(ChatCommands.Reopen.self) { [unowned self] command in
            try chatSession.reopen(try requireChat(command.chatID))
            return Done()
        }
        router.register(ChatCommands.Delete.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            let project = try requireProject(chat.projectId)
            let git = try requireGit(for: project)
            try await Self.refusingDependents {
                try await chatSession.delete(chat, withDependents: command.withDependents, in: project, git: git)
            }
            return Done()
        }
        router.register(ChatCommands.Rename.self) { [unowned self] command in
            _ = try database.renameChat(id: command.chatID, to: command.title)
            return Done()
        }
        router.register(ChatCommands.MarkViewed.self) { [unowned self] command in
            try database.markViewed(chatId: command.chatID)
            return Done()
        }
        router.register(ChatCommands.SetChatModel.self) { [unowned self] command in
            try chatSession.setChatModel(model: command.model, effort: command.effort, for: try requireChat(command.chatID))
            return Done()
        }
        router.register(ChatCommands.SetPlanOptions.self) { [unowned self] command in
            try chatSession.setPlanOptions(mode: command.planMode, grill: command.grillLevel, for: try requireChat(command.chatID))
            return Done()
        }
        router.register(ChatCommands.StartProposal.self) { [unowned self] command in
            guard let proposal = try database.chatMessage(id: command.messageID) else { throw CommandFailure.notFound("The proposal") }
            guard proposal.status == .open else { throw CommandFailure.alreadyAnswered("This proposal") }
            if try database.task(id: proposal.taskId)?.isClosed == true {
                throw CommandFailure(code: .failed, message: "This request is closed. Send a message to reopen it first.")
            }
            let project = try requireProject(proposal.projectId)
            return try await chatSession.start(proposal, in: project)
        }
        router.register(ChatCommands.RejectProposal.self) { [unowned self] command in
            guard let proposal = try database.chatMessage(id: command.messageID) else { throw CommandFailure.notFound("The proposal") }
            guard proposal.status == .open else { throw CommandFailure.alreadyAnswered("This proposal") }
            try chatSession.reject(proposal)
            return Done()
        }
        router.register(ChatCommands.DismissProposal.self) { [unowned self] command in
            guard let proposal = try database.chatMessage(id: command.messageID) else { throw CommandFailure.notFound("The proposal") }
            guard proposal.status == .open else { throw CommandFailure.alreadyAnswered("This proposal") }
            try chatSession.dismiss(proposal)
            return Done()
        }
        router.register(ChatCommands.ApplySetupProposal.self) { [unowned self] command in
            guard let message = try database.chatMessage(id: command.messageID) else { throw CommandFailure.notFound("The setup") }
            guard message.status == .open else { throw CommandFailure.alreadyAnswered("This setup") }
            _ = try chatSession.applySetup(message, in: try requireProject(message.projectId))
            return Done()
        }
        router.register(ChatCommands.DismissSetupProposal.self) { [unowned self] command in
            guard let message = try database.chatMessage(id: command.messageID) else { throw CommandFailure.notFound("The setup") }
            guard message.status == .open else { throw CommandFailure.alreadyAnswered("This setup") }
            try chatSession.dismissSetup(message)
            return Done()
        }
        router.register(ChatCommands.RerateRepo.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            try await chatSession.rerateRepo(in: chat, project: try requireProject(chat.projectId))
            return Done()
        }
        router.register(ChatCommands.StartFixChats.self) { [unowned self] command in
            do {
                return try await chatSession.startFixChats(ratingId: command.ratingID, fixIds: command.fixIDs)
            } catch RepoRatingError.notFound {
                throw CommandFailure.notFound("The rating")
            }
        }
        router.register(ChatCommands.Activity.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            return try activityFeed.lines(taskId: command.chatID, working: Set(live.agents.filter(\.value.isRunning).map(\.key)))
        }
        router.register(ChatCommands.RepoRating.self) { [unowned self] command in
            guard let rating = try database.repoRating(id: command.ratingID) else { throw CommandFailure.notFound("The rating") }
            return rating.detail(previous: try database.previousRating(before: rating))
        }
        router.register(ChatCommands.OpenOnboarding.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            guard !project.isGlobal else { throw CommandFailure(code: .failed, message: ChatSessionError.globalOnboarding.localizedDescription) }
            guard !project.isRemote else { throw CommandFailure(code: .failed, message: "Remote projects aren’t onboarded with the Commander.") }
            let scan = ProjectScanner.scanFiles(repository: project.filesRoot)
            return try await chatSession.openOnboarding(in: project, scan: scan)
        }
        router.register(ChatCommands.RerunOnboarding.self) { [unowned self] command in
            let chat = try requireChat(command.chatID)
            let project = try requireProject(chat.projectId)
            try chatSession.checkCanRerunOnboarding(chat, in: project)
            let scan = try await runSetup(for: project)
            return try await chatSession.rerunOnboarding(in: chat, project: try requireProject(chat.projectId), scan: scan)
        }
        router.register(ChatCommands.Clear.self) { [unowned self] command in
            try await chatSession.clear(chat: try requireChat(command.chatID))
        }
        router.register(ChatCommands.ClearedHistory.self) { [unowned self] command in
            _ = try requireChat(command.chatID)
            return try database.clearedHistory(chatId: command.chatID)
        }
        router.register(ChatCommands.PostNotice.self) { [unowned self] command in
            _ = try database.createChatRequest(command.request)
            return Done()
        }
    }

    func heldRun(_ runID: Int64, requestID: Int64?, reasons: Set<HoldReason>) throws -> Run {
        let run = try requireRun(runID)
        let hold = engine.holds[runID] ?? (try? database.engineState(runId: runID))?.hold
        guard let hold, reasons.contains(hold.reason) else { throw CommandFailure.alreadyAnswered("This approval") }
        if let requestID {
            guard hold.requestId == nil || hold.requestId == requestID else { throw CommandFailure.alreadyAnswered("This approval") }
            if let request = try database.chatRequest(id: requestID), request.status != .open {
                throw CommandFailure.alreadyAnswered("This approval")
            }
        }
        return run
    }

    static func refusingDependents<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as TaskDependencyError {
            throw CommandFailure(code: .hasDependents, message: error.localizedDescription)
        }
    }
}
