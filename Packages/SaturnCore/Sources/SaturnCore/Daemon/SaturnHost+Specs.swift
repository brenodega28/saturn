import Foundation

extension SaturnHost {
    func wireSpecReviews() {
        SpecStore(paths: paths, database: database).adoptMigratedTaskSpecs()
        driver.specReviews = specReviews
        specReviews.makeRuntime = { [weak self] in
            guard let self else { throw LavishError.packageMissing }
            return try await self.lavishRuntime()
        }
        specReviews.deliver = { [weak self] key, message in
            try? await self?.chatSession.deliverSpecFeedback(message, taskId: key.taskId)
        }
        specReviews.approve = { [weak self] key in
            guard let self else { throw SpecReviewError.approvalUnavailable }
            try await approveSpec(key)
        }
        specReviews.drafted = { [weak self] projectId, taskId, path in
            self?.server?.broadcast(.event(.specDrafted(projectId: projectId, taskId: taskId, path: path)))
        }
        specReviews.ended = { [weak self] taskId in
            self?.server?.broadcast(.event(.specReviewEnded(taskId: taskId)))
        }
        specReviews.feedbackSent = { [weak self] taskId in
            self?.server?.broadcast(.event(.specFeedbackSent(taskId: taskId)))
        }
    }

    @discardableResult
    func approveSpec(_ key: SpecKey) async throws -> Int64? {
        guard let chat = try database.task(id: key.taskId), let project = try database.project(id: chat.projectId) else { throw SpecReviewError.noDraft }
        if chat.isClosed { throw SpecReviewError.closed }
        if chat.isMainChat {
            let task = try await chatSession.approveMainChatSpec(chatId: key.taskId, draftId: key.draftId, in: project)
            guard let taskId = task.id else { return 0 }
            return try database.runs(taskId: taskId).last?.id
        }
        return try await chatSession.approveSpec(taskId: key.taskId, in: project).id
    }

    func wireChatRelay() {
        driver.daemonID = identity.id
        driver.chatRouting = chatRelay
    }

    func lavishRuntime() async throws -> LavishRuntime {
        let environment = runtime.processEnvironment
        let lavish = try LavishRuntime.locate(paths: paths, environment: environment, launch: options.lavishLauncher ?? LavishRuntime.launchProcess)
        guard options.lavishLauncher == nil else { return lavish }
        let version = await LavishRuntime.nodeVersion(lavish.node, runner: CommandRunner(environment: environment))
        if let version, let major = LavishRuntime.major(of: version), major < LavishRuntime.requiredNodeMajor {
            throw LavishError.nodeTooOld(found: version, required: LavishRuntime.requiredNodeMajor)
        }
        return lavish
    }
}
