import SaturnCore
import Foundation

enum DraftSlot: Hashable {
    case newChat(UUID)
    case chat(Int64)
}

struct NewChatOptions: Hashable {
    var model: String?
    var effort: ChatEffort?
    var plan: PlanOptions?
}

extension DaemonWorkspace {
    func draftMessage(_ slot: DraftSlot) -> PendingMessage {
        switch slot {
        case .newChat(let id): draftStore.newDraft(id: id)?.message ?? PendingMessage(text: "")
        case .chat(let id): draftStore.chatDraft(chatID: id) ?? PendingMessage(text: "")
        }
    }

    func setDraftMessage(_ message: PendingMessage, for slot: DraftSlot) {
        switch slot {
        case .newChat(let id): draftStore.updateNewDraft(id: id, with: message)
        case .chat(let id): draftStore.setChatDraft(message, chatID: id)
        }
    }

    func newChatOptions(for project: Project) -> NewChatOptions {
        project.id.flatMap { newChatOptionsByProject[$0] } ?? NewChatOptions()
    }

    func setNewChatOptions(_ options: NewChatOptions, for project: Project) {
        guard let id = project.id else { return }
        newChatOptionsByProject[id] = options
    }

    func chatModel(for chat: Chat?, in project: Project) -> String {
        chat?.chatModel ?? chat.flatMap { ownerSession(for: $0)?.agent.model } ?? newChatOptions(for: project).model ?? ownerRole(in: project).model
    }

    func chatEffort(for chat: Chat?, in project: Project) -> ChatEffort {
        chat?.chatEffort ?? newChatOptions(for: project).effort ?? .medium
    }

    func setChatModel(model: String, effort: ChatEffort, for chat: Chat?, in project: Project) {
        guard let chat else {
            var options = newChatOptions(for: project)
            options.model = model
            options.effort = effort
            setNewChatOptions(options, for: project)
            return
        }
        guard let chatID = chat.id else { return }
        dispatch("Couldn’t change the chat’s model", ChatCommands.SetChatModel(chatID: chatID, model: model, effort: effort))
        chatRevision += 1
    }

    func planOptions(for chat: Chat?, in project: Project) -> PlanOptions {
        if let chat { return PlanOptions(chat) }
        if let draft = newChatOptions(for: project).plan { return draft }
        return chats(in: project).filter(\.isMainChat).max { $0.createdAt < $1.createdAt }.map(PlanOptions.init) ?? PlanOptions()
    }

    func setPlanOptions(_ options: PlanOptions, for chat: Chat?, in project: Project) {
        guard let chat else {
            var draft = newChatOptions(for: project)
            draft.plan = options
            setNewChatOptions(draft, for: project)
            return
        }
        guard let chatID = chat.id else { return }
        sendPlanOptions(options, chatID: chatID, previous: PlanOptions(chat))
    }

    func sendPlanOptions(_ options: PlanOptions, chatID: Int64, previous: PlanOptions?) {
        dispatch(
            "Couldn’t change the chat’s mode",
            ChatCommands.SetPlanOptions(
                chatID: chatID,
                planMode: options.mode == previous?.mode ? nil : options.mode,
                grillLevel: options.grill == previous?.grill ? nil : options.grill
            )
        )
        chatRevision += 1
    }

    func isOwnerBusy(_ chat: Chat?) -> Bool {
        guard let session = chat.flatMap(ownerSession(for:)) else { return false }
        return session.isRunning || session.isQueued
    }

    func stopOwner(_ chat: Chat) {
        ownerSession(for: chat)?.stop()
        for session in workingSessions(for: chat) { session.stop() }
    }

    func runLocalCommand(_ command: ChatCommand, in chat: Chat?) {
        guard let chat else { return }
        switch command {
        case .stop:
            stopOwner(chat)
        case .retry:
            guard let run = latestRun(of: chat), heldForFailure(run) else {
                alert = AppAlert(title: "Nothing to retry", message: "No step in this chat is waiting after a failure.")
                return
            }
            resolveFailure(run, retry: true)
        default:
            return
        }
    }

    func projectFiles(_ project: Project) async -> [String] {
        guard let id = project.id else { return [] }
        if let cached = projectFileLists[id] { return cached }
        guard let git = git(for: project) else { return [] }
        let output = (try? await git.run(["ls-files"], in: project.url)) ?? ""
        let files = output.split(separator: "\n").map(String.init)
        projectFileLists[id] = files
        return files
    }
}

extension DaemonWorkspace {
    func commitsAhead(of run: Run) async -> Int? {
        guard let base = run.baseBranch, let project = project(withID: run.projectId), let git = git(for: project) else { return nil }
        guard let output = try? await git.run(["rev-list", "--count", "origin/\(base)..\(base)"], in: project.url) else { return nil }
        return Int(output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
