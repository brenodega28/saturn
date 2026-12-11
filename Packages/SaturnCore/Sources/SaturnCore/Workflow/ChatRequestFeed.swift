import Foundation
import GRDB
import Observation

extension AppDatabase {
    static func fetchOpenChatRequestsInOpenProjects(_ db: Database) throws -> [ChatRequest] {
        try ChatRequest.fetchAll(db, sql: """
            SELECT chatRequest.* FROM chatRequest
            JOIN project ON project.id = chatRequest.projectId
            WHERE project.isOpen = 1 AND chatRequest.status = ?
            ORDER BY chatRequest.createdAt DESC, chatRequest.id DESC
            """, arguments: [ChatRequestState.open.rawValue])
    }

    public func openChatRequestsInOpenProjects() throws -> [ChatRequest] {
        try writer.read(Self.fetchOpenChatRequestsInOpenProjects)
    }

    public func openChatRequestCount() throws -> Int {
        try writer.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM chatRequest
                JOIN project ON project.id = chatRequest.projectId
                WHERE project.isOpen = 1 AND chatRequest.status = ?
                """, arguments: [ChatRequestState.open.rawValue]) ?? 0
        }
    }
}

@MainActor
@Observable
public final class ChatRequestFeed {
    public private(set) var items: [ChatRequest] = []
    public private(set) var lastError: String?

    @ObservationIgnored public var onNewItems: (@MainActor ([ChatRequest]) -> Void)?
    @ObservationIgnored public private(set) var isPaused = false
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private var seen: Set<Int64> = []
    @ObservationIgnored private var takesBaseline = false
    @ObservationIgnored private var cancellable: AnyDatabaseCancellable?

    public init(database: AppDatabase) {
        self.database = database
    }

    public var count: Int { items.count }

    public func start() {
        guard cancellable == nil else { return }
        takesBaseline = true
        isPaused = false
        let observation = ValueObservation.tracking(AppDatabase.fetchOpenChatRequestsInOpenProjects)
        cancellable = observation.start(
            in: database.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.lastError = error.localizedDescription },
            onChange: { [weak self] items in self?.receive(items) }
        )
    }

    public func stop() {
        cancellable?.cancel()
        cancellable = nil
    }

    public func pause() {
        isPaused = true
    }

    public func rebaseline(announcing: Bool = true) {
        guard cancellable != nil else { return }
        do {
            items = try database.writer.read(AppDatabase.fetchOpenChatRequestsInOpenProjects)
        } catch {
            lastError = error.localizedDescription
        }
        let missed = items.filter { $0.id.map { !seen.contains($0) } ?? false }
        seen.formUnion(items.compactMap(\.id))
        isPaused = false
        let latest = Self.latestPerTask(missed)
        if announcing, !latest.isEmpty {
            onNewItems?(latest)
        }
    }

    public func follow(_ step: NotificationGate.Step) {
        switch step {
        case .pause: pause()
        case .resume(let announcing): rebaseline(announcing: announcing)
        }
    }

    public func receive(_ newItems: [ChatRequest]) {
        items = newItems
        let ids = newItems.compactMap(\.id)
        if takesBaseline {
            takesBaseline = false
            seen.formUnion(ids)
            return
        }
        guard !isPaused else { return }
        let fresh = newItems.filter { $0.id.map { !seen.contains($0) } ?? false }
        seen.formUnion(ids)
        if !fresh.isEmpty {
            onNewItems?(fresh)
        }
    }

    static func latestPerTask(_ items: [ChatRequest]) -> [ChatRequest] {
        let latest = Dictionary(items.map { (TaskKey($0), $0) }) { current, next in
            (next.createdAt, next.id ?? 0) >= (current.createdAt, current.id ?? 0) ? next : current
        }
        return latest.values.sorted { ($0.createdAt, $0.id ?? 0) < ($1.createdAt, $1.id ?? 0) }
    }

    private enum TaskKey: Hashable {
        case task(Int64)
        case item(Int64?)

        init(_ item: ChatRequest) {
            self = item.taskId.map(TaskKey.task) ?? .item(item.id)
        }
    }

    public func items(inProject projectID: Int64) -> [ChatRequest] {
        items.filter { $0.projectId == projectID }
    }
}
