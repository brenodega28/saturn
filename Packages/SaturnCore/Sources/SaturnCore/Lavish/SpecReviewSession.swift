import Foundation

@MainActor
public final class SpecReviewSession {
    public let taskId: Int64
    public let file: URL
    public private(set) var url: URL?
    public var isListening: Bool { listener != nil }
    let lavish: LavishRuntime
    let deliver: @MainActor ([LavishPrompt]) async -> Void
    var retryDelay: Duration = .seconds(2)
    var maxFailures = 5
    private var listener: Task<Void, Never>?
    private var generation = 0

    public init(taskId: Int64, file: URL, lavish: LavishRuntime, deliver: @escaping @MainActor ([LavishPrompt]) async -> Void) {
        self.taskId = taskId
        self.file = file
        self.lavish = lavish
        self.deliver = deliver
    }

    @discardableResult
    public func open() async throws -> URL {
        let opened = try await lavish.open(file: file)
        url = opened
        return opened
    }

    public func listen(takeover: Bool = false) {
        guard listener == nil else { return }
        generation += 1
        let current = generation
        listener = Task { [weak self] in
            await self?.loop(takeover: takeover)
            self?.finished(current)
        }
    }

    public func stopListening() {
        listener?.cancel()
        listener = nil
    }

    public func end() async {
        stopListening()
        try? await lavish.end(file: file)
        url = nil
    }

    public func reply(_ text: String) async throws {
        try await lavish.reply(file: file, text: text)
    }

    private func finished(_ current: Int) {
        if generation == current { listener = nil }
    }

    private func loop(takeover initial: Bool) async {
        var takeover = initial
        var failures = 0
        while !Task.isCancelled {
            do {
                let result = try await lavish.poll(file: file, takeover: takeover)
                takeover = false
                failures = 0
                guard !Task.isCancelled else { return }
                switch result {
                case .feedback(let prompts, let sessionEnded):
                    await deliver(prompts)
                    if sessionEnded { return }
                case .ended, .browserDisconnected:
                    return
                case .waiting:
                    continue
                }
            } catch LavishError.listenerActive {
                takeover = true
            } catch LavishError.listenerReplaced, LavishError.noSession {
                return
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                if failures >= maxFailures { return }
                try? await Task.sleep(for: retryDelay)
            }
        }
    }
}

public struct SpecReviewStatus: Codable, Sendable, Hashable {
    public var url: String?
    public var reason: String?
    public var port: Int?

    public init(url: String? = nil, reason: String? = nil) {
        self.url = url
        self.reason = reason
        self.port = url.flatMap(URL.init(string:))?.port
    }

    public var lavishPort: Int? {
        port ?? url.flatMap(URL.init(string:))?.port
    }

    public func forwarded(to localPort: Int) -> SpecReviewStatus {
        guard let url, var components = URLComponents(string: url) else { return self }
        components.port = localPort
        var status = self
        status.url = components.url?.absoluteString ?? url
        return status
    }
}

@MainActor
public protocol SpecReviewHost: AnyObject {
    func specDrafted(projectId: Int64, key: SpecKey) async -> SpecReviewStatus
    func replySpec(key: SpecKey?, taskId: Int64, text: String) async throws
    func endSpecReview(key: SpecKey) async
    func endSpecReviews(taskId: Int64) async
}

extension SpecReviewHost {
    public func endSpecReview(taskId: Int64) async {
        await endSpecReviews(taskId: taskId)
    }
}

@MainActor
public final class SpecReviews: SpecReviewHost {
    public let paths: AppPaths
    public let database: AppDatabase
    public var makeRuntime: @MainActor () async throws -> LavishRuntime
    public var deliver: @MainActor (_ key: SpecKey, _ message: String) async -> Void = { _, _ in }
    public var approve: @MainActor (_ key: SpecKey) async throws -> Void = { _ in throw SpecReviewError.approvalUnavailable }
    public var drafted: @MainActor (_ projectId: Int64, _ taskId: Int64, _ path: String) -> Void = { _, _, _ in }
    public var ended: @MainActor (_ taskId: Int64) -> Void = { _ in }
    public var feedbackSent: @MainActor (_ taskId: Int64) -> Void = { _ in }
    public private(set) var sessions: [SpecKey: SpecReviewSession] = [:]
    private var opening: [SpecKey: Task<URL, Error>] = [:]
    private var approving: Set<SpecKey> = []
    private var endAfterApproval: Set<SpecKey> = []

    public init(paths: AppPaths, database: AppDatabase, makeRuntime: @escaping @MainActor () async throws -> LavishRuntime) {
        self.paths = paths
        self.database = database
        self.makeRuntime = makeRuntime
    }

    var store: SpecStore { SpecStore(paths: paths, database: database) }
    var ledger: URL { paths.root.appending(path: "spec-reviews.json") }

    public func session(taskId: Int64, draftId: String? = nil) -> SpecReviewSession? {
        sessions[SpecKey(taskId: taskId, draftId: draftId)]
    }

    public func status(taskId: Int64, draftId: String? = nil) async -> SpecReviewStatus {
        await status(key: SpecKey(taskId: taskId, draftId: draftId))
    }

    public func status(key: SpecKey) async -> SpecReviewStatus {
        do {
            return SpecReviewStatus(url: try await ensure(key: key).absoluteString)
        } catch {
            return SpecReviewStatus(reason: error.localizedDescription)
        }
    }

    @discardableResult
    public func ensure(taskId: Int64, takeover: Bool = false) async throws -> URL {
        try await ensure(key: SpecKey(taskId: taskId), takeover: takeover)
    }

    @discardableResult
    public func ensure(key: SpecKey, takeover: Bool = false) async throws -> URL {
        let page = try reviewablePage(key: key)
        if let session = sessions[key], let url = session.url, session.isListening { return url }
        if let pending = opening[key] { return try await pending.value }
        let task = Task { @MainActor in
            let session = try await self.session(key: key, file: page)
            let url = try await session.open()
            session.listen(takeover: takeover)
            self.save()
            return url
        }
        opening[key] = task
        defer { opening[key] = nil }
        return try await task.value
    }

    public func specDrafted(projectId: Int64, key: SpecKey) async -> SpecReviewStatus {
        let page = store.pageURL(projectId: projectId, taskId: key.taskId, draftId: key.draftId)
        let review = await status(key: key)
        drafted(projectId, key.taskId, page.path)
        return review
    }

    public func replySpec(key: SpecKey?, taskId: Int64, text: String) async throws {
        let open = sessions.filter { $0.key.taskId == taskId && $0.value.url != nil }
        guard let session = key.flatMap({ open[$0] }) ?? (open.count == 1 ? open.first?.value : nil) else {
            if key == nil, open.count > 1 {
                throw HandoffError.notAllowed("Several spec review pages are open in this chat: \(open.keys.compactMap(\.draftId).sorted().joined(separator: ", ")). Pass draft_id to say which one you answer.")
            }
            throw HandoffError.notAllowed("No Lavish review is open for this request’s spec, so there’s nothing to reply on. Answer in the chat instead.")
        }
        try await session.reply(text)
    }

    public func endSpecReview(key: SpecKey) async {
        if approving.contains(key) {
            endAfterApproval.insert(key)
            return
        }
        guard let session = sessions.removeValue(forKey: key) else { return }
        save()
        await session.end()
        ended(key.taskId)
    }

    public func endSpecReviews(taskId: Int64) async {
        for key in Set(sessions.keys).union(approving) where key.taskId == taskId {
            await endSpecReview(key: key)
        }
    }

    public func resume() async {
        for key in saved() {
            do {
                try await ensure(key: key, takeover: true)
            } catch {
                if let page = try? draftPage(key: key), let lavish = try? await makeRuntime() {
                    try? await lavish.end(file: page)
                }
                sessions[key] = nil
            }
        }
        save()
    }

    public func stopListening() {
        sessions.values.forEach { $0.stopListening() }
    }

    func session(key: SpecKey, file: URL) async throws -> SpecReviewSession {
        if let existing = sessions[key] { return existing }
        let lavish = try await makeRuntime()
        let session = SpecReviewSession(taskId: key.taskId, file: file, lavish: lavish) { [weak self] prompts in
            await self?.received(prompts, key: key)
        }
        sessions[key] = session
        return session
    }

    func received(_ prompts: [LavishPrompt], taskId: Int64) async {
        await received(prompts, key: SpecKey(taskId: taskId))
    }

    func received(_ prompts: [LavishPrompt], key: SpecKey) async {
        guard let chat = try? database.task(id: key.taskId) else { return }
        let (approvals, notes) = SpecFeedback.split(prompts)
        let document = try? store.draft(projectId: chat.projectId, taskId: key.taskId, draftId: key.draftId)
        let message = SpecFeedback.message(for: notes, document: document, draftId: key.draftId)
        if let message { await deliver(key, message) }
        let approved = approvals.isEmpty ? false : await approveFromPage(key: key)
        if message != nil || approved { feedbackSent(key.taskId) }
    }

    @discardableResult
    func approveFromPage(taskId: Int64) async -> Bool {
        await approveFromPage(key: SpecKey(taskId: taskId))
    }

    @discardableResult
    func approveFromPage(key: SpecKey) async -> Bool {
        approving.insert(key)
        let reply: String
        let approved: Bool
        do {
            try await approve(key)
            reply = "Approved, run started."
            approved = true
        } catch {
            reply = "Not started: \(error.localizedDescription)"
            approved = false
        }
        try? await sessions[key]?.reply(reply)
        approving.remove(key)
        if endAfterApproval.remove(key) != nil {
            Task { await self.endSpecReview(key: key) }
        }
        return approved
    }

    func draftPage(key: SpecKey) throws -> URL {
        guard let chat = try database.task(id: key.taskId) else { throw CommandFailure.notFound("The chat") }
        guard let page = store.ensurePage(projectId: chat.projectId, taskId: key.taskId, draftId: key.draftId) else {
            throw SpecReviewError.noDraft
        }
        return page
    }

    func reviewablePage(key: SpecKey) throws -> URL {
        guard let chat = try database.task(id: key.taskId) else { throw CommandFailure.notFound("The chat") }
        if chat.isClosed { throw SpecReviewError.closed }
        if try database.project(id: chat.projectId)?.host != nil { throw SpecReviewError.remote }
        let page = try draftPage(key: key)
        let status = (try? store.draft(projectId: chat.projectId, taskId: key.taskId, draftId: key.draftId))??.status ?? .draft
        guard status == .draft || status == .rejected else { throw SpecReviewError.committed }
        return page
    }

    func saved() -> [SpecKey] {
        guard let data = try? Data(contentsOf: ledger) else { return [] }
        return (try? JSONDecoder().decode([SpecKey].self, from: data)) ?? []
    }

    func save() {
        let keys = sessions.keys.sorted { ($0.taskId, $0.draftId ?? "") < ($1.taskId, $1.draftId ?? "") }
        try? FileManager.default.createDirectory(at: ledger.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(keys).write(to: ledger, options: .atomic)
    }
}

public enum SpecReviewError: Error, LocalizedError, Equatable {
    case noDraft
    case remote
    case committed
    case closed
    case approvalUnavailable

    public var errorDescription: String? {
        switch self {
        case .noDraft: "This request has no spec draft yet."
        case .remote: "Live review in Lavish isn’t available for remote projects, so the spec opens read-only. Send feedback in the chat."
        case .committed: "The run started and the spec is committed on the run branch, so the page is read-only."
        case .closed: "This request is closed, so the spec is read-only."
        case .approvalUnavailable: "Approving from the page isn’t set up in this Saturn. Approve the spec in the Saturn chat."
        }
    }
}
