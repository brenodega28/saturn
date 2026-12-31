import Foundation

extension MergeQueue {
    func title(of item: MergeQueueItem) -> String {
        (try? database.task(id: item.taskId))??.title ?? "task \(item.taskId)"
    }

    func ownerChat(of item: MergeQueueItem) -> Chat? {
        let parent = item.parentChatId.flatMap { try? database.task(id: $0) }
        if let parent, parent.closedAt == nil { return parent }
        return logged("opening the main chat") { try database.ensureMainChat(projectId: parent?.projectId ?? item.projectId) }
    }

    func post(_ text: String, for item: MergeQueueItem) {
        guard let chat = ownerChat(of: item), let chatId = chat.id else { return }
        logged("posting a note") { try database.insert(ChatMessage(projectId: chat.projectId, taskId: chatId, kind: .note, text: text, createdAt: clock())) }
    }

    func postInTask(_ text: String, for item: MergeQueueItem) {
        logged("posting a note") { try database.insert(ChatMessage(projectId: item.projectId, taskId: item.taskId, kind: .note, text: text, createdAt: clock())) }
    }

    @discardableResult
    func rewakeMergeAgent(_ item: MergeQueueItem, extra: String? = nil) -> Bool {
        guard let prompt = mergeAgentPrompt(for: item) else { return false }
        let full = extra.map { "\(prompt)\n\n\($0)" } ?? prompt
        mergeAgents.reassign(taskId: item.taskId, projectId: item.projectId, prompt: full)
        return true
    }

    func mergeAgentPrompt(for item: MergeQueueItem) -> String? {
        let title = title(of: item)
        switch item.state {
        case .conflict, .resolving:
            return Self.conflictPrompt(item, title: title, base: (try? database.run(id: item.runId))??.baseBranch ?? "the base branch")
        case .failed:
            let error = item.error ?? "the merge failed."
            guard error.hasPrefix(Self.blockedPrefix) else { return Self.failurePrompt(item, title: title, error: error) }
            return Self.blockedPrompt(item, title: title, reason: String(error.dropFirst(Self.blockedPrefix.count)))
        default:
            return nil
        }
    }

    func commanderChat(projectId: Int64) -> Chat? {
        logged("opening the main chat") { try database.ensureMainChat(projectId: projectId) }
    }

    enum RetryPlan: Equatable {
        case retry(Int)
        case spent
        case userMustFixCheckout
        case nothingToRetry
    }

    func planRetry(of taskId: Int64) -> RetryPlan {
        guard let item = try? item(taskId: taskId), [.conflict, .resolving, .failed].contains(item.state) else { return .nothingToRetry }
        if item.error?.hasPrefix(Self.blockedPrefix) == true { return .userMustFixCheckout }
        return mergeAgents.grantRetry(taskId: taskId).map(RetryPlan.retry) ?? .spent
    }

    func mergeAgentStopped(projectId: Int64, taskId: Int64, reason: String) {
        guard let chat = commanderChat(projectId: projectId), let chatId = chat.id else { return }
        logged("posting a note") { try database.insert(ChatMessage(
            projectId: projectId, taskId: chatId, kind: .note, text: "\(reason) Task \(taskId) waits in the merge queue.",
            title: MergeReportTitle(taskId: taskId, state: .blocked).text, createdAt: clock()
        )) }
        wakeCommander?(chat, Self.stoppedPrompt(taskId: taskId, reason: reason, plan: planRetry(of: taskId)))
    }

    func report(_ report: MergeReport, taskId: Int64, projectId: Int64) -> MergeReportState {
        let item = try? item(taskId: taskId)
        let state = MergeReportState.of(report, item: item)
        let title = item.map { self.title(of: $0) } ?? "task \(taskId)"
        if state == .resolved { mergeAgents.resetRetries(taskId: taskId) }
        if let chat = commanderChat(projectId: projectId), let chatId = chat.id {
            var text = "Merge agent · “\(title)”: \(report.summary)"
            if let question = report.question, report.needsUser { text += "\nQuestion: \(question)" }
            logged("posting a note") { try database.insert(ChatMessage(
                projectId: projectId, taskId: chatId, kind: .note, text: text, title: MergeReportTitle(taskId: taskId, state: state).text, createdAt: clock()
            )) }
            switch state {
            case .resolved: break
            case .needsUser:
                let blocksCheckout = item?.error?.hasPrefix(Self.blockedPrefix) == true
                wakeCommander?(chat, Self.questionPrompt(report, taskId: taskId, title: title, checkoutIsBlocked: blocksCheckout))
            case .blocked:
                wakeCommander?(chat, Self.blockedReportPrompt(report, taskId: taskId, title: title, plan: planRetry(of: taskId)))
            }
        }
        if state == .needsUser {
            mergeAgents.awaitUser(projectId: projectId)
        } else {
            mergeAgents.finish(projectId: projectId)
        }
        return state
    }

    static func conflictPrompt(_ item: MergeQueueItem, title: String, base: String) -> String {
        """
        Saturn merge queue (not written by the user): merging task \(item.taskId) “\(title)” into \(base) conflicts in \(item.conflictFiles.joined(separator: ", ")). The queue moved on to the next item. Resolve it:
        1. Call `\(HandoffTool.takeMergeConflict.qualifiedName)` with task_id \(item.taskId). It gives you a worktree on the task’s delivery branch with the latest \(base) merged in and the conflict markers left in.
        2. Resolve every conflict so both sides’ changes keep working, and remove every marker.
        3. Run the test suites for the areas the conflicting files touch, each under `timeout` (start long suites in the background and wait with an until-loop, as AGENTS.md says), plus the builds of those areas.
        4. Commit, then call `\(HandoffTool.requeueMerge.qualifiedName)` with a short summary and the commands you ran. The task goes back to its old place in the queue.
        5. Call `\(HandoffTool.reportToCommander.qualifiedName)` with what you resolved and the checks you ran.
        Report with needs_user only if the two sides make incompatible product choices you can’t reconcile. Never ask about merge mechanics.
        """
    }

    static func blockedPrompt(_ item: MergeQueueItem, title: String, reason: String) -> String {
        """
        Saturn merge queue (not written by the user): the project’s main checkout is blocked, so task \(item.taskId) “\(title)” can’t merge and the queue has stopped. \(reason)
        Don’t change the main checkout yourself. Call `\(HandoffTool.reportToCommander.qualifiedName)` once with needs_user true and a question asking the user to fix it. When the Commander tells you it’s fixed, call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(item.taskId) and the queue resumes, then report again.
        """
    }

    static func failurePrompt(_ item: MergeQueueItem, title: String, error: String) -> String {
        """
        Saturn merge queue (not written by the user): task \(item.taskId) “\(title)” couldn’t merge: \(error)
        The queue moved on. Find the cause with `\(HandoffTool.readChat.qualifiedName)` or git, fix it, call `\(HandoffTool.requeueMerge.qualifiedName)` with task_id \(item.taskId), then `\(HandoffTool.reportToCommander.qualifiedName)`. Report with needs_user only if it needs the user’s decision.
        """
    }

    static func questionPrompt(_ report: MergeReport, taskId: Int64, title: String, checkoutIsBlocked: Bool) -> String {
        let answer = "`\(HandoffTool.messageMergeAgent.qualifiedName)`"
        let ask = "`\(HandoffTool.askHuman.qualifiedName)`"
        let next = checkoutIsBlocked
            ? "The project’s main checkout is blocked and agents must not change it, so this needs the user. Ask them with \(ask), saying exactly what to fix there, then tell the merge agent with \(answer) once it’s fixed."
            : "Settle it yourself first, from the code, both tasks’ specs and their chats, and answer the merge agent with \(answer). Only if you can’t, because it’s a product decision with materially different outcomes, ask the user with \(ask), saying what you checked, then pass their answer on with \(answer)."
        return """
            \(reportHead(report, taskId: taskId, title: title, state: .needsUser))
            It asks: \(report.question ?? report.summary)
            \(next)
            """
    }

    static func blockedReportPrompt(_ report: MergeReport, taskId: Int64, title: String, plan: RetryPlan) -> String {
        "\(reportHead(report, taskId: taskId, title: title, state: .blocked))\n\(nextStep(taskId: taskId, plan: plan))"
    }

    static func stoppedPrompt(taskId: Int64, reason: String, plan: RetryPlan) -> String {
        "Saturn merge queue (not written by the user): \(reason) \(nextStep(taskId: taskId, plan: plan))"
    }

    private static func reportHead(_ report: MergeReport, taskId: Int64, title: String, state: MergeReportState) -> String {
        "Saturn merge report (not written by the user): the project’s merge agent \(state.phrase) task \(taskId) “\(title)”: \(report.summary)"
    }

    private static func nextStep(taskId: Int64, plan: RetryPlan) -> String {
        let message = "`\(HandoffTool.messageMergeAgent.qualifiedName)`"
        switch plan {
        case .retry(let number):
            return "Task \(taskId) waits in the merge queue. Look into it yourself with `\(HandoffTool.mergeQueue.qualifiedName)` and `\(HandoffTool.readChat.qualifiedName)`, then call \(message), naming task \(taskId) and what to do differently; Saturn hands the task to a merge agent again. This is retry \(number) of \(MergeAgents.retryLimit). Don’t resolve the conflict yourself, and don’t tell the user while retries are left."
        case .spent:
            return "Task \(taskId) waits in the merge queue, and its \(MergeAgents.retryLimit) retries are used up, so don’t retry it on your own. Tell the user what was tried and exactly what you need from them; when they answer, pass it on with \(message) and Saturn hands the task to a merge agent again."
        case .userMustFixCheckout:
            return "Task \(taskId) can’t merge because the project’s main checkout is blocked, and agents must not change it. Ask the user with `\(HandoffTool.askHuman.qualifiedName)` to fix it, saying exactly what to do; once it’s fixed, call \(message) and Saturn hands the task to a merge agent again."
        case .nothingToRetry:
            return "Task \(taskId) isn’t in conflict or failed in the merge queue any more, so there is nothing to retry. Check `\(HandoffTool.mergeQueue.qualifiedName)` and end your turn unless something needs you."
        }
    }
}
