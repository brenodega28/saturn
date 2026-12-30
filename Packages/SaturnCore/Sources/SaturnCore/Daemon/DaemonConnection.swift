import Foundation
import GRDB
import Observation

public struct ScopedRevision: Hashable, Sendable {
    public let specific: Int
    public let broad: Int

    public init(specific: Int, broad: Int) {
        self.specific = specific
        self.broad = broad
    }
}

@MainActor
@Observable
private final class RevisionCounter {
    private(set) var value = 0
    func bump() { value += 1 }
}

struct ReplicaChangeSet: Sendable {
    var tables: Set<String> = []
    var broadTables: Set<String> = []
    var projectIDs: Set<Int64> = []
    var taskIDs: Set<Int64> = []
    var agentIDs: Set<Int64> = []
    var isFullResync = false

    static let empty = ReplicaChangeSet()
    static let fullResync = ReplicaChangeSet(isFullResync: true)

    var isEmpty: Bool { !isFullResync && tables.isEmpty }

    mutating func merge(_ other: ReplicaChangeSet) {
        if other.isFullResync {
            isFullResync = true
            return
        }
        guard !isFullResync else { return }
        tables.formUnion(other.tables)
        broadTables.formUnion(other.broadTables)
        projectIDs.formUnion(other.projectIDs)
        taskIDs.formUnion(other.taskIDs)
        agentIDs.formUnion(other.agentIDs)
    }
}

private final class ReplicaChangeObserver: TransactionObserver, @unchecked Sendable {
    private struct Event {
        let table: String
        let rowID: Int64
        let isDelete: Bool
    }

    private static let maxDetailedRowsPerTable = 64

    var onCommit: (@Sendable (ReplicaChangeSet) -> Void)?
    private var pending: [Event] = []
    private var overflowTables: Set<String> = []
    private var rowCountsByTable: [String: Int] = [:]
    private var isFullResync = false

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        !ChangeLog.unreplicatedTables.contains(eventKind.tableName)
    }

    func databaseDidChange() {
        isFullResync = true
    }

    func databaseDidChange(with event: DatabaseEvent) {
        guard !isFullResync else { return }
        let table = event.tableName
        if overflowTables.contains(table) { return }
        let nextCount = (rowCountsByTable[table] ?? 0) + 1
        rowCountsByTable[table] = nextCount
        if nextCount > Self.maxDetailedRowsPerTable {
            overflowTables.insert(table)
            return
        }
        pending.append(Event(table: table, rowID: event.rowID, isDelete: event.kind == .delete))
    }

    func databaseDidCommit(_ db: Database) {
        let full = isFullResync
        let events = pending
        let overflow = overflowTables
        reset()

        if full {
            onCommit?(.fullResync)
            return
        }
        guard !events.isEmpty || !overflow.isEmpty else { return }

        var changes = ReplicaChangeSet()
        changes.tables.formUnion(overflow)
        changes.broadTables.formUnion(overflow)

        var rowIDsByTable: [String: Set<Int64>] = [:]
        for event in events {
            changes.tables.insert(event.table)
            if event.isDelete {
                changes.broadTables.insert(event.table)
            } else if !overflow.contains(event.table) {
                rowIDsByTable[event.table, default: []].insert(event.rowID)
            }
        }

        var mergedTaskIDs: Set<Int64> = []
        for (table, rowIDSet) in rowIDsByTable where !changes.broadTables.contains(table) {
            let rowIDs = Array(rowIDSet)
            guard !rowIDs.isEmpty else { continue }
            let placeholders = Array(repeating: "?", count: rowIDs.count).joined(separator: ",")
            let args = StatementArguments(rowIDs)
            switch table {
            case "project":
                if let ids = try? Int64.fetchAll(db, sql: "SELECT id FROM project WHERE rowid IN (\(placeholders))", arguments: args) {
                    changes.projectIDs.formUnion(ids)
                }
            case "projectMachine", "projectHome":
                if let ids = try? Int64.fetchAll(db, sql: "SELECT projectId FROM \(table.quotedDatabaseIdentifier) WHERE rowid IN (\(placeholders))", arguments: args) {
                    changes.projectIDs.formUnion(ids)
                }
            case "task":
                if let rows = try? Row.fetchAll(db, sql: "SELECT id, projectId, parentChatId, majorTaskId FROM task WHERE rowid IN (\(placeholders))", arguments: args) {
                    for row in rows {
                        let pid: Int64 = row["projectId"]
                        let tid: Int64 = row["id"]
                        changes.projectIDs.insert(pid)
                        changes.taskIDs.insert(tid)
                        if let parent: Int64 = row["parentChatId"] { changes.taskIDs.insert(parent) }
                        if let major: Int64 = row["majorTaskId"] { changes.taskIDs.insert(major) }
                    }
                }
            case "run":
                if let rows = try? Row.fetchAll(db, sql: "SELECT projectId, taskId, mergedAt FROM run WHERE rowid IN (\(placeholders))", arguments: args) {
                    for row in rows {
                        let pid: Int64 = row["projectId"]
                        let tid: Int64 = row["taskId"]
                        changes.projectIDs.insert(pid)
                        changes.taskIDs.insert(tid)
                        if (row["mergedAt"] as Date?) != nil { mergedTaskIDs.insert(tid) }
                    }
                }
            case "runStep", "pin", "evidence":
                if let rows = try? Row.fetchAll(db, sql: """
                    SELECT r.projectId, r.taskId FROM \(table.quotedDatabaseIdentifier) x
                    JOIN run r ON r.id = x.runId
                    WHERE x.rowid IN (\(placeholders))
                    """, arguments: args) {
                    for row in rows {
                        changes.projectIDs.insert(row["projectId"])
                        changes.taskIDs.insert(row["taskId"])
                    }
                }
            case "agent":
                if let rows = try? Row.fetchAll(db, sql: """
                    SELECT a.id, a.projectId, COALESCE(a.taskId, r.taskId) AS resolvedTaskId
                    FROM agent a
                    LEFT JOIN run r ON r.id = a.runId
                    WHERE a.rowid IN (\(placeholders))
                    """, arguments: args) {
                    for row in rows {
                        changes.agentIDs.insert(row["id"])
                        changes.projectIDs.insert(row["projectId"])
                        if let tid: Int64 = row["resolvedTaskId"] { changes.taskIDs.insert(tid) }
                    }
                }
            case "chatMessage", "chatRequest", "permissionRequest":
                if let rows = try? Row.fetchAll(db, sql: "SELECT projectId, taskId FROM \(table.quotedDatabaseIdentifier) WHERE rowid IN (\(placeholders))", arguments: args) {
                    for row in rows {
                        changes.projectIDs.insert(row["projectId"])
                        if let tid: Int64 = row["taskId"] { changes.taskIDs.insert(tid) }
                    }
                }
            default:
                break
            }
        }

        // Propagate child task changes to their parent Commander/General chat (and major task's parent).
        if !changes.taskIDs.isEmpty && changes.taskIDs.count <= Self.maxDetailedRowsPerTable {
            let tids = Array(changes.taskIDs)
            let placeholders = Array(repeating: "?", count: tids.count).joined(separator: ",")
            if let rows = try? Row.fetchAll(db, sql: """
                SELECT t.parentChatId, m.parentChatId AS majorParentChatId
                FROM task t
                LEFT JOIN task m ON m.id = t.majorTaskId
                WHERE t.id IN (\(placeholders))
                """, arguments: StatementArguments(tids)) {
                for row in rows {
                    if let parent: Int64 = row["parentChatId"] { changes.taskIDs.insert(parent) }
                    if let majorParent: Int64 = row["majorParentChatId"] { changes.taskIDs.insert(majorParent) }
                }
            }
        }

        // If a run merged, mark any open dependent tasks/projects so waitingOn updates immediately.
        if !mergedTaskIDs.isEmpty {
            if let rows = try? Row.fetchAll(db, sql: """
                SELECT id, projectId FROM task
                WHERE dependsOnTaskIds IS NOT NULL AND dependsOnTaskIds != '[]' AND closedAt IS NULL
                """) {
                for row in rows {
                    changes.taskIDs.insert(row["id"])
                    changes.projectIDs.insert(row["projectId"])
                }
            }
        }

        onCommit?(changes)
    }

    func databaseDidRollback(_ db: Database) {
        reset()
    }

    private func reset() {
        pending.removeAll(keepingCapacity: true)
        overflowTables.removeAll(keepingCapacity: true)
        rowCountsByTable.removeAll(keepingCapacity: true)
        isFullResync = false
    }
}

@MainActor
@Observable
public final class DaemonConnection: Identifiable {
    public let client: DaemonClient
    public let replica: ReplicaDatabase
    public var destination: String?

    public var isRemote: Bool { destination != nil }
    public private(set) var revision = 0
    public private(set) var projectsRevision = 0
    public private(set) var machinesRevision = 0
    public private(set) var chatsRevision = 0
    public private(set) var runsRevision = 0
    public private(set) var agentsRevision = 0
    public private(set) var messagesRevision = 0
    public private(set) var requestsRevision = 0
    public private(set) var sidebarRevision = 0
    public private(set) var usageTableRevision = 0
    private var broadProjectsRevision = 0
    private var broadTasksRevision = 0
    public private(set) var taskActivity: [Int64: [TaskActivityLine]] = [:]
    public private(set) var pendingActions: Set<String> = []
    @ObservationIgnored public var settleTimeout: Duration = .seconds(1.5)
    @ObservationIgnored var settleWait: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    @ObservationIgnored public var revisionWindow: Duration = .milliseconds(100)
    @ObservationIgnored private var lastRevisionBump: ContinuousClock.Instant?
    @ObservationIgnored private var trailingBump: Task<Void, Never>?
    @ObservationIgnored private var expeditesNextChange = false
    @ObservationIgnored private var pendingChanges = ReplicaChangeSet.empty
    @ObservationIgnored private var projectCounters: [Int64: RevisionCounter] = [:]
    @ObservationIgnored private var taskCounters: [Int64: RevisionCounter] = [:]
    @ObservationIgnored private var cachedHoldsRevision = -1
    @ObservationIgnored private var cachedAllHolds: [Int64: RunHold] = [:]
    @ObservationIgnored private var cachedUserHolds: [Int64: RunHold] = [:]
    @ObservationIgnored private var cachedPilotHolds: [Int64: RunHold] = [:]
    @ObservationIgnored var commandSender: (@MainActor (any DaemonCommand) async throws -> Void)?
    @ObservationIgnored private var settlingActions: [String: UUID] = [:]
    @ObservationIgnored private var loadingActivity: Set<Int64> = []
    @ObservationIgnored public var onError: (@MainActor (String, Error) -> Void)?
    @ObservationIgnored public var onEvent: (@MainActor (DaemonEvent) -> Void)?
    @ObservationIgnored private var sessions: [Int64: LiveAgentSession] = [:]
    @ObservationIgnored private var changeObserver: ReplicaChangeObserver?
    @ObservationIgnored private var wasConnected = false
    @ObservationIgnored public private(set) lazy var machine = MachinePageModel(connection: self)

    private static let sidebarTables: Set<String> = [
        "project", "task", "run", "agent", "chatMessage", "chatRequest", "permissionRequest",
    ]
    private static let projectScopedTables: Set<String> = [
        "project", "task", "run", "runStep", "pin", "evidence", "agent", "chatMessage", "chatRequest", "permissionRequest", "projectMachine", "projectHome",
    ]
    private static let taskScopedTables: Set<String> = [
        "task", "run", "runStep", "pin", "evidence", "agent", "chatMessage", "chatRequest", "permissionRequest",
    ]

    public init(client: DaemonClient, replica: ReplicaDatabase) {
        self.client = client
        self.replica = replica
        client.onEvent = { [weak self] event in
            if case .taskActivity(let taskId, let lines) = event { self?.taskActivity[taskId] = lines }
            if case .machineDiagnostics(let report) = event { self?.machine.receive(report) }
            self?.onEvent?(event)
        }
        let observer = ReplicaChangeObserver()
        observer.onCommit = { [weak self] changes in
            Task { @MainActor in self?.replicaChanged(changes) }
        }
        self.changeObserver = observer
        replica.database.writer.add(transactionObserver: observer, extent: .observerLifetime)
        observeConnection()
    }

    public nonisolated var id: DaemonID { replica.daemonID }

    public var database: AppDatabase { replica.database }

    public var needsDaemonUpgrade: Bool {
        _ = revision
        return replica.isBehindApp
    }

    public var identity: DaemonIdentity? { client.identity }

    public var name: String { client.identity?.name ?? "Orbit" }

    public var live: LiveState { client.live }

    public var state: DaemonConnectionState { client.state }

    public var isConnected: Bool { client.state.isConnected }

    public var disconnectedAt: Date? { client.disconnectedAt }

    public func hostHealth(now: Date = .now) -> HostHealth? {
        HostHealth.shown(reported: live.hostHealth, isConnected: isConnected, disconnectedAt: disconnectedAt, now: now)
    }

    public var environment: DaemonEnvironment { live.environment }

    public func projectRevision(for projectID: Int64) -> ScopedRevision {
        let counter = projectCounters[projectID] ?? {
            let created = RevisionCounter()
            projectCounters[projectID] = created
            return created
        }()
        return ScopedRevision(specific: counter.value, broad: broadProjectsRevision)
    }

    public func taskRevision(for taskID: Int64) -> ScopedRevision {
        let counter = taskCounters[taskID] ?? {
            let created = RevisionCounter()
            taskCounters[taskID] = created
            return created
        }()
        return ScopedRevision(specific: counter.value, broad: broadTasksRevision)
    }

    public func start() { client.start() }

    public func stop() {
        sessions.values.forEach { $0.stopStreaming() }
        client.stop()
    }

    private func observeConnection() {
        withObservationTracking {
            _ = client.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let connected = self.client.state.isConnected
                if connected, !self.wasConnected {
                    self.sessions.values.forEach { $0.connectionResumed() }
                    self.taskActivity = [:]
                    self.pendingChanges.merge(.fullResync)
                    self.bumpRevision()
                }
                self.wasConnected = connected
                self.observeConnection()
            }
        }
    }

    func replicaChanged(_ changes: ReplicaChangeSet = .fullResync) {
        pendingChanges.merge(changes)
        if settlingActions.isEmpty, !expeditesNextChange { coalesceRevisionBump() } else { bumpRevision() }
        expeditesNextChange = false
        settleAll()
        refreshSessionsIfNeeded(for: changes)
    }

    private func refreshSessionsIfNeeded(for changes: ReplicaChangeSet) {
        guard !sessions.isEmpty else { return }
        guard changes.isFullResync || changes.tables.contains("agent") else { return }
        let ids: [Int64]
        if changes.isFullResync || changes.broadTables.contains("agent") || changes.agentIDs.isEmpty {
            ids = Array(sessions.keys)
        } else {
            ids = changes.agentIDs.filter { sessions[$0] != nil }
        }
        guard !ids.isEmpty else { return }
        let agents = (try? database.writer.read { db in try Agent.filter(ids: ids).fetchAll(db) }) ?? []
        let byID = Dictionary(agents.compactMap { agent in agent.id.map { ($0, agent) } }, uniquingKeysWith: { first, _ in first })
        for id in ids {
            guard let session = sessions[id] else { continue }
            if let agent = byID[id] {
                if session.agent != agent { session.agent = agent }
            } else {
                session.stopStreaming()
                sessions[id] = nil
            }
        }
    }

    /// Bumps at most once per `revisionWindow`: the first change bumps at once, later ones share one trailing bump so the last change is never dropped.
    private func coalesceRevisionBump() {
        guard trailingBump == nil else { return }
        let now = ContinuousClock.now
        guard let last = lastRevisionBump, now - last < revisionWindow else {
            bumpRevision()
            return
        }
        trailingBump = Task { @MainActor [weak self, revisionWindow] in
            try? await Task.sleep(until: last + revisionWindow, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.bumpRevision()
        }
    }

    private func bumpRevision() {
        trailingBump?.cancel()
        trailingBump = nil
        lastRevisionBump = .now
        let changes = pendingChanges
        pendingChanges = .empty
        revision += 1
        applyScopedBumps(changes)
    }

    private func applyScopedBumps(_ changes: ReplicaChangeSet) {
        if changes.isFullResync || changes.isEmpty {
            projectsRevision += 1
            machinesRevision += 1
            chatsRevision += 1
            runsRevision += 1
            agentsRevision += 1
            messagesRevision += 1
            requestsRevision += 1
            sidebarRevision += 1
            usageTableRevision += 1
            broadProjectsRevision += 1
            broadTasksRevision += 1
            return
        }
        let tables = changes.tables
        if tables.contains("project") { projectsRevision += 1 }
        if tables.contains("projectMachine") || tables.contains("projectHome") || tables.contains("fleetHost") {
            machinesRevision += 1
        }
        if tables.contains("task") { chatsRevision += 1 }
        if tables.contains("run") || tables.contains("runStep") || tables.contains("pin") || tables.contains("evidence") {
            runsRevision += 1
        }
        if tables.contains("agent") { agentsRevision += 1 }
        if tables.contains("chatMessage") { messagesRevision += 1 }
        if tables.contains("chatRequest") || tables.contains("permissionRequest") { requestsRevision += 1 }
        if !tables.isDisjoint(with: Self.sidebarTables) { sidebarRevision += 1 }
        if tables.contains("usage") { usageTableRevision += 1 }

        if !changes.broadTables.isDisjoint(with: Self.projectScopedTables) {
            broadProjectsRevision += 1
        } else {
            for pid in changes.projectIDs {
                projectCounters[pid]?.bump()
            }
        }

        if !changes.broadTables.isDisjoint(with: Self.taskScopedTables) {
            broadTasksRevision += 1
        } else {
            for tid in changes.taskIDs {
                taskCounters[tid]?.bump()
            }
        }
    }

    public func send<C: DaemonCommand>(_ command: C) async throws -> C.Response {
        try await client.send(command)
    }

    /// The daemon sends a command's row changes before its reply, so once it replies the replica holds them: refresh now instead of waiting out the coalescing window.
    public func sendRefreshing<C: DaemonCommand>(_ command: C) async throws {
        try await deliver(command)
        expeditesNextChange = true
        if trailingBump != nil { bumpRevision() }
    }

    public func activity(taskId: Int64) -> [TaskActivityLine] {
        if taskActivity[taskId] == nil { loadActivity(taskId: taskId) }
        return taskActivity[taskId] ?? []
    }

    public func loadActivity(taskId: Int64) {
        guard isConnected, loadingActivity.insert(taskId).inserted else { return }
        Task { @MainActor [weak self] in
            let lines = try? await self?.client.send(ChatCommands.Activity(chatID: taskId))
            guard let self else { return }
            self.loadingActivity.remove(taskId)
            self.taskActivity[taskId] = lines ?? []
        }
    }

    public func perform<C: DaemonCommand>(_ failureTitle: String, key: String? = nil, _ command: C) {
        guard beginAction(key) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.deliver(command)
                self.endAction(key, succeeded: true)
            } catch {
                self.endAction(key, succeeded: false)
                self.onError?(failureTitle, error)
            }
        }
    }

    public func isPending(_ key: String) -> Bool {
        pendingActions.contains(key)
    }

    public func beginAction(_ key: String?) -> Bool {
        guard let key else { return true }
        settlingActions[key] = nil
        return pendingActions.insert(key).inserted
    }

    /// A success keeps the key pending until the replica applies the daemon's changes, so a card the reply removes never flashes back to enabled.
    public func endAction(_ key: String?, succeeded: Bool) {
        guard let key else { return }
        guard succeeded else {
            settlingActions[key] = nil
            pendingActions.remove(key)
            return
        }
        let token = UUID()
        settlingActions[key] = token
        Task { @MainActor [weak self, settleTimeout, settleWait] in
            await settleWait(settleTimeout)
            guard let self, self.settlingActions[key] == token else { return }
            self.settle(key)
        }
    }

    private func settle(_ key: String) {
        settlingActions[key] = nil
        pendingActions.remove(key)
    }

    private func settleAll() {
        guard !settlingActions.isEmpty else { return }
        settlingActions.keys.forEach(settle)
    }

    private func deliver<C: DaemonCommand>(_ command: C) async throws {
        if let commandSender {
            try await commandSender(command)
        } else {
            _ = try await client.send(command)
        }
    }

    public func session(for agent: Agent) -> LiveAgentSession? {
        guard let id = agent.id else { return nil }
        if let session = sessions[id] { return session }
        let session = LiveAgentSession(agent: agent, connection: self)
        sessions[id] = session
        return session
    }

    public func session(agentID: Int64) -> LiveAgentSession? {
        if let session = sessions[agentID] { return session }
        guard let agent = try? database.agent(id: agentID) else { return nil }
        return session(for: agent)
    }

    public func sessions(inProject projectId: Int64) throws -> [LiveAgentSession] {
        _ = projectRevision(for: projectId)
        return try database.agents(inProject: projectId).filter { !$0.isHidden }.compactMap { session(for: $0) }
    }

    public func runSessions(runId: Int64, projectId: Int64) throws -> [LiveAgentSession] {
        try sessions(inProject: projectId).filter { $0.agent.runId == runId }
    }

    public func runningCount(inProject projectId: Int64) -> Int {
        ((try? sessions(inProject: projectId)) ?? []).filter(\.isRunning).count
    }

    public func queuedSessions(inProject projectId: Int64) -> [LiveAgentSession] {
        ((try? sessions(inProject: projectId)) ?? []).filter(\.isQueued)
    }

    public func ownerSession(for chat: Chat) -> LiveAgentSession? {
        guard let taskId = chat.id, let agent = try? database.chatOwner(taskId: taskId) else { return nil }
        return session(for: agent)
    }

    public func workingSessions(for chat: Chat) -> [LiveAgentSession] {
        if let taskId = chat.id { _ = taskRevision(for: taskId) } else { _ = agentsRevision }
        guard let taskId = chat.id, let agents = try? database.workerAgents(taskId: taskId) else { return [] }
        return agents
            .compactMap { session(for: $0) }
            .filter { $0.isRunning || $0.isQueued }
    }

    public func run(id: Int64) -> Run? {
        _ = runsRevision
        return (try? database.run(id: id)) ?? nil
    }

    public func activeRuns(projectID: Int64) -> [Run] {
        _ = projectRevision(for: projectID)
        return ((try? database.runs(projectId: projectID)) ?? [])
            .filter(\.isActive)
            .sorted { ($0.startedAt, $0.id ?? 0) < ($1.startedAt, $1.id ?? 0) }
    }

    public func hold(runID: Int64) -> RunHold? {
        ensureHoldsCache()
        return cachedAllHolds[runID]
    }

    public var holds: [Int64: RunHold] {
        ensureHoldsCache()
        return cachedUserHolds
    }

    public var pilotHolds: [Int64: RunHold] {
        ensureHoldsCache()
        return cachedPilotHolds
    }

    private func ensureHoldsCache() {
        let rev = runsRevision
        guard cachedHoldsRevision != rev else { return }
        let states = (try? database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, engineState FROM run WHERE status IN ('waitingOnYou', 'running', 'paused', 'pending', 'interrupted')")
        }) ?? []
        let decoder = JSONDecoder()
        var all: [Int64: RunHold] = [:]
        var user: [Int64: RunHold] = [:]
        var pilot: [Int64: RunHold] = [:]
        for row in states {
            let id: Int64 = row["id"]
            let json: String = row["engineState"] ?? "{}"
            if let hold = try? decoder.decode(RunEngineState.self, from: Data(json.utf8)).hold {
                all[id] = hold
                if hold.isPilotFixing {
                    pilot[id] = hold
                } else {
                    user[id] = hold
                }
            }
        }
        cachedAllHolds = all
        cachedUserHolds = user
        cachedPilotHolds = pilot
        cachedHoldsRevision = rev
    }

    public func waitingReason(runID: Int64) -> RunHold? {
        hold(runID: runID)
    }

    public var waitingForCapacity: Set<Int64> { live.waitingForCapacity }

    public func isDriving(runID: Int64) -> Bool { live.drivingRunIDs.contains(runID) }

    public func pipeline(for run: Run) -> DeliveryPipeline {
        database.pipeline(for: run)
    }

    public var usageRevision: Int {
        live.usageRevision &+ usageTableRevision
    }

    public func fileData(_ kind: FileKind, id: String) async throws -> Data {
        try await client.readFile(kind, id: id)
    }

    public func git(for project: Project) -> GitClient? {
        guard let projectID = project.id else { return nil }
        let connection = self
        return GitClient(
            executor: { arguments, directory in
                try await connection.send(CodeCommands.Exec(projectID: projectID, arguments: arguments, directory: directory)).commandResult
            },
            fileSystem: DaemonFileSystem(connection: self)
        )
    }

    public var fileSystem: DaemonFileSystem { DaemonFileSystem(connection: self) }
}

public struct ExecResult: Codable, Sendable, Hashable {
    public var exitCode: Int32
    public var standardOutput: String
    public var standardError: String

    init(_ result: CommandResult) {
        exitCode = result.exitCode
        standardOutput = result.standardOutput
        standardError = result.standardError
    }

    public var commandResult: CommandResult {
        CommandResult(exitCode: exitCode, standardOutput: standardOutput, standardError: standardError)
    }
}

public struct DaemonFileSystem: ProjectFileSystem {
    let connection: DaemonConnection

    public var isLocal: Bool { false }

    public func fileExists(_ url: URL) async throws -> Bool {
        try await connection.send(CodeCommands.FileExists(path: url.path))
    }

    public func createDirectory(_ url: URL) async throws {
        _ = try await connection.send(CodeCommands.CreateDirectory(path: url.path))
    }

    public func readText(_ url: URL) async throws -> String? {
        try await readData(url).map { String(decoding: $0, as: UTF8.self) }
    }

    public func readData(_ url: URL) async throws -> Data? {
        try await connection.send(CodeCommands.ReadFile(path: url.path))
    }

    public func writeData(_ data: Data, to url: URL) async throws {
        _ = try await connection.send(CodeCommands.WriteFile(path: url.path, data: data))
    }

    public func writeText(_ text: String, to url: URL) async throws {
        try await writeData(Data(text.utf8), to: url)
    }

    public func subdirectories(of url: URL) async throws -> [URL] {
        try await connection.send(CodeCommands.Subdirectories(path: url.path)).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    public func removeItem(_ url: URL) async throws {
        _ = try await connection.send(CodeCommands.RemoveItem(path: url.path))
    }

    public func canonicalPath(_ url: URL) -> String {
        LocalFileSystem.trimmingTrailingSlashes(url.standardizedFileURL.path)
    }
}
