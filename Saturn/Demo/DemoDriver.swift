#if DEBUG
import AppKit
import Foundation
import SaturnCore

enum DemoOutcome {
    case merged(movie: URL?)
    case stopped(movie: URL?)
    case failed(step: String, reason: String, movie: URL?)
}

enum DemoDriverError: LocalizedError {
    case gitUnavailable
    case projectMissing
    case cardMissing

    var errorDescription: String? {
        switch self {
        case .gitUnavailable: "git isn’t available."
        case .projectMissing: "The demo project isn’t open."
        case .cardMissing: "The card to answer has gone."
        }
    }
}

@MainActor
final class DemoDriver {
    private let model: AppModel
    private let recorder: DemoRecorder
    private let clock = ContinuousClock()
    private var startInstant: ContinuousClock.Instant
    private var scenario = DemoScenario()
    private var repoURL: URL
    private var promptSentAt: Date?

    init(model: AppModel, now: Date = .now) {
        self.model = model
        startInstant = clock.now
        recorder = DemoRecorder(outputURL: DemoRecorder.defaultOutputURL(at: now))
        repoURL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: DemoScript.repoFolderName, directoryHint: .isDirectory)
            .appending(path: DemoScript.repoName(at: now), directoryHint: .isDirectory)
    }

    private var workspace: DaemonWorkspace { model.local }

    func run() async -> DemoOutcome {
        guard let window = Self.mainWindow() else {
            return .failed(step: "Start the recording", reason: DemoRecorderError.windowNotFound.localizedDescription, movie: nil)
        }
        window.makeKeyAndOrderFront(nil)
        do {
            try await recorder.start(recording: window)
        } catch {
            _ = await recorder.stop()
            return .failed(step: "Start the recording", reason: error.localizedDescription, movie: nil)
        }
        startInstant = clock.now
        let result = await drive()
        let movie = await recorder.stop()
        switch result {
        case .merged: return .merged(movie: movie)
        case .stopped: return .stopped(movie: movie)
        case .failed(let step, let reason, _): return .failed(step: step, reason: reason, movie: movie)
        }
    }

    private func drive() async -> DemoOutcome {
        while true {
            if Task.isCancelled { return .stopped(movie: nil) }
            let step = scenario.step
            let action = scenario.next(for: observe())
            switch action {
            case .finish:
                return .merged(movie: nil)
            case .fail(let reason):
                return .failed(step: step.title, reason: reason, movie: nil)
            default:
                do {
                    try await perform(action)
                } catch is CancellationError {
                    return .stopped(movie: nil)
                } catch {
                    let reason = error.localizedDescription
                    _ = scenario.fail(reason)
                    return .failed(step: step.title, reason: reason, movie: nil)
                }
            }
        }
    }

    private func perform(_ action: DemoAction) async throws {
        switch action {
        case .createRepo:
            try await createRepo()
        case .addProject:
            await workspace.openFolder(repoURL)
        case .navigate(let destination):
            try navigate(to: destination)
        case .type(let text, let delay):
            try await type(text, perCharacter: delay)
        case .send(let text):
            try send(text)
        case .approve(let card):
            try await approve(card)
        case .answer(let requestID, let reply):
            guard let request = request(id: requestID) else { throw DemoDriverError.cardMissing }
            workspace.answerQuestion(item: request, text: reply)
        case .wait(let duration):
            try await Task.sleep(for: duration)
        case .finish, .fail:
            return
        }
    }

    private func createRepo() async throws {
        guard let git = model.requireGit() else { throw DemoDriverError.gitUnavailable }
        try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
        try "# Todo app\n".write(to: repoURL.appending(path: "README.md"), atomically: true, encoding: .utf8)
        _ = try await git.run(["init", "--initial-branch=main"], in: repoURL)
        _ = try await git.run(["add", "README.md"], in: repoURL)
        do {
            _ = try await git.run(["commit", "-m", "Initial commit"], in: repoURL)
        } catch {
            _ = try await git.run(["-c", "user.name=Saturn Demo", "-c", "user.email=demo@saturn.invalid", "commit", "-m", "Initial commit"], in: repoURL)
        }
    }

    private func navigate(to destination: DemoDestination) throws {
        let project = try requireProject()
        switch destination {
        case .commander:
            workspace.openMainChat(in: project)
        case .spec(let chatID, let draftID):
            guard let chat = try? workspace.database.task(id: chatID) else { throw DemoDriverError.cardMissing }
            workspace.openSpecTab(for: chat, draftId: draftID, in: project)
        case .task(let chatID):
            guard let chat = try? workspace.database.task(id: chatID) else { throw DemoDriverError.cardMissing }
            workspace.openChat(chat)
        }
    }

    private func type(_ text: String, perCharacter delay: Duration) async throws {
        guard let chatID = commanderChat()?.id else { throw DemoDriverError.projectMissing }
        var typed = ""
        for character in text {
            try Task.checkCancellation()
            typed.append(character)
            workspace.setDraftMessage(PendingMessage(text: typed), for: .chat(chatID))
            try await Task.sleep(for: delay)
        }
    }

    private func send(_ text: String) throws {
        let project = try requireProject()
        guard let chat = commanderChat(), let chatID = chat.id else { throw DemoDriverError.projectMissing }
        workspace.setDraftMessage(PendingMessage(text: ""), for: .chat(chatID))
        promptSentAt = .now
        workspace.deliverOwnerMessage(PendingMessage(text: text), owner: workspace.chatOwnerRole(in: project), to: chat, in: project)
    }

    private func approve(_ card: DemoCard) async throws {
        let project = try requireProject()
        switch card {
        case .spec(let chatID, let draftID):
            guard let chat = try? workspace.database.task(id: chatID) else { throw DemoDriverError.cardMissing }
            workspace.approveSpec(for: chat, draftId: draftID)
        case .question(let requestID, let reply):
            guard let request = request(id: requestID) else { throw DemoDriverError.cardMissing }
            workspace.answerQuestion(item: request, text: reply)
        case .permission(let messageID):
            workspace.answerPermission(try message(id: messageID), decision: .allow)
        case .setupProposal(let messageID):
            await workspace.applySetupProposal(try message(id: messageID), in: project)
        case .runProposal(let messageID):
            workspace.startProposal(try message(id: messageID))
        case .gate(let runID, _):
            workspace.resolveGates(try run(id: runID), proceed: true)
        case .finalApproval(let runID, _):
            workspace.resolveApproval(try run(id: runID), approved: true, note: nil)
        case .loopLimit(let runID, _):
            workspace.resolveLoopLimit(try run(id: runID), continueOnce: true)
        case .failedStep(let runID, _):
            workspace.resolveFailure(try run(id: runID), retry: true)
        }
    }

    private func observe() -> DemoObservation {
        let elapsed = clock.now - startInstant
        let project = demoProject()
        let commander = commanderChat()
        let database = workspace.database
        let allCommanderMessages = commander?.id.flatMap { try? database.chatMessages(taskId: $0) } ?? []
        let commanderMessages = promptSentAt.map { sent in allCommanderMessages.filter { $0.createdAt >= sent.addingTimeInterval(-1) } } ?? allCommanderMessages
        let task = demoTask(in: commander)
        let taskID = task?.id
        return DemoObservation(
            elapsed: elapsed,
            projectID: project?.id,
            commanderChat: commander,
            commanderBusy: workspace.isOwnerBusy(commander) || !workspace.deliveringSends.isEmpty,
            commanderMessages: commanderMessages,
            task: task,
            taskMessages: taskID.flatMap { try? database.chatMessages(taskId: $0) } ?? [],
            run: taskID.flatMap { try? database.runs(taskId: $0).last },
            requests: [commander?.id, taskID].compactMap { $0 }.flatMap { (try? database.chatRequests(taskId: $0)) ?? [] },
            holds: workspace.connection.holds,
            mergeQueue: workspace.live.mergeQueue ?? []
        )
    }

    private func demoProject() -> Project? {
        let path = repoURL.resolvingSymlinksInPath().path
        return workspace.openProjects.first { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == path }
    }

    private func requireProject() throws -> Project {
        guard let project = demoProject() else { throw DemoDriverError.projectMissing }
        return project
    }

    private func commanderChat() -> Chat? {
        demoProject().flatMap { workspace.mainChat(in: $0) }
    }

    private func demoTask(in commander: Chat?) -> Chat? {
        guard let sent = promptSentAt, let id = commander?.id else { return nil }
        return (try? workspace.database.tasks(parentChatId: id))?.last { $0.createdAt >= sent.addingTimeInterval(-1) }
    }

    private func request(id: Int64) -> ChatRequest? {
        let chats = [commanderChat()?.id, demoTask(in: commanderChat())?.id].compactMap { $0 }
        return chats.lazy.flatMap { (try? self.workspace.database.chatRequests(taskId: $0)) ?? [] }.first { $0.id == id }
    }

    private func message(id: Int64) throws -> ChatMessage {
        guard let message = try workspace.database.chatMessage(id: id) else { throw DemoDriverError.cardMissing }
        return message
    }

    private func run(id: Int64) throws -> Run {
        guard let run = workspace.connection.run(id: id) else { throw DemoDriverError.cardMissing }
        return run
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true && $0.isVisible }
            ?? NSApp.mainWindow
    }
}
#endif
