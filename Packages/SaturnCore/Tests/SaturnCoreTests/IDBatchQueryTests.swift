import Foundation
import GRDB
import Synchronization
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct IDBatchQueryTests {
    final class StatementLog: Sendable {
        private let statements = Mutex<[String]?>(nil)

        func record(_ sql: String) {
            guard !sql.hasPrefix("PRAGMA") else { return }
            statements.withLock { $0?.append(Self.normalized(sql)) }
        }

        func capture<T>(_ body: () throws -> T) rethrows -> (T, [String]) {
            statements.withLock { $0 = [] }
            let value = try body()
            return (value, statements.withLock { log in
                defer { log = nil }
                return log ?? []
            })
        }

        static func normalized(_ sql: String) -> String {
            sql.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .replacing(/\(\?(?:, ?\?)*\)/) { "(\($0.output.filter { $0 == "?" }.count) ids)" }
        }
    }

    struct Fixture {
        let root: URL
        let log: StatementLog
        let database: AppDatabase
        let runtime: AgentRuntime
        let driver: AgentRunDriver

        @MainActor init() throws {
            let log = StatementLog()
            var configuration = Configuration()
            configuration.foreignKeysEnabled = true
            configuration.prepareDatabase { db in
                db.trace { event in
                    if case let .statement(statement) = event { log.record(statement.sql) }
                }
            }
            root = DaemonTestPaths.shortDirectory("idb")
            self.log = log
            database = try AppDatabase(DatabaseQueue(configuration: configuration))
            runtime = AgentRuntime(database: database, paths: AppPaths(root: root), secrets: InMemorySecretStore(), providerMode: .claudeSignIn)
            driver = AgentRunDriver(runtime: runtime)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }

        func insertProjects(_ count: Int) throws -> [Int64] {
            try database.writer.write { db in
                try (0..<count).map { index in
                    var project = Project(name: "P\(index)", path: "/p\(index)", isOpen: true, createdAt: IDBatchQueryTests.start, lastOpenedAt: IDBatchQueryTests.start)
                    try project.insert(db)
                    return project.id!
                }
            }
        }

        func insertTasks(_ count: Int, _ make: (Int) -> Chat) throws -> [Chat] {
            try database.writer.write { db in
                try (0..<count).map { index in
                    var task = make(index)
                    try task.insert(db)
                    return task
                }
            }
        }
    }

    nonisolated static let start = Date(timeIntervalSince1970: 1_790_000_000)
    nonisolated static let sizes = [0, 1, 399, 400, 401, 1000]

    static func batches(_ count: Int) -> [Int] {
        switch count {
        case 0: []
        case 401: [400, 1]
        case 1000: [400, 400, 200]
        default: [count]
        }
    }

    nonisolated static func task(_ title: String, in project: Int64, status: ChatStatus = .running, parent: Int64? = nil) -> Chat {
        Chat(projectId: project, title: title, body: "", source: .chat, status: status, kind: .task, parentChatId: parent, createdAt: start, updatedAt: start)
    }

    nonisolated static func permission(_ project: Int64, _ task: Int64, _ request: Int64) -> ChatMessage {
        ChatMessage(
            projectId: project, taskId: task, kind: .permission, text: "curl", title: "Builder", createdAt: start,
            permissionRequestId: request, permissionStatus: .pending, capability: .network
        )
    }

    static let runsSQL = #"SELECT * FROM "run" WHERE "taskId" IN (N ids)"#
    static let statesSQL = "SELECT id, engineState FROM run WHERE id IN (N ids) AND engineState IS NOT NULL AND engineState != '{}'"
    static let requestsSQL = "SELECT taskId, kind FROM chatRequest WHERE status = ? AND taskId IN (N ids) ORDER BY createdAt, id"
    static let proposalsSQL = "SELECT DISTINCT taskId FROM chatMessage WHERE projectId IN (N ids) AND kind = ? AND status = ?"
    static let permissionsSQL = "SELECT chatMessage.taskId AS taskId, COUNT(*) AS count FROM chatMessage JOIN task ON task.id = chatMessage.taskId WHERE chatMessage.kind = ? AND chatMessage.permissionStatus = ? AND task.closedAt IS NULL AND chatMessage.projectId IN (N ids) GROUP BY chatMessage.taskId"
    static let ownersSQL = "SELECT taskId, MIN(id) AS id FROM agent WHERE taskId IN (N ids) GROUP BY taskId"
    static let titlesSQL = "SELECT id, title FROM task WHERE id IN (N ids)"
    static let mergedSQL = "SELECT DISTINCT taskId FROM run WHERE mergedAt IS NOT NULL AND taskId IN (N ids)"
    static let reportsSQL = "SELECT taskId, title FROM chatMessage WHERE taskId IN (N ids) AND clearedAt IS NULL AND kind = ? AND title LIKE ? ORDER BY createdAt DESC, id DESC"
    static let finishedRunsSQL = #"SELECT * FROM "run" WHERE ("id" IN (N ids)) AND ("status" IN (3 ids)) AND ("endedAt" IS NOT NULL) ORDER BY "id""#
    static let tasksSQL = #"SELECT * FROM "task" WHERE "id" IN (N ids)"#

    static func expected(_ templates: String..., count: Int) -> [String] {
        batches(count).flatMap { size in
            templates.map { template in
                size == 1 && template.contains("\"")
                    ? template.replacingOccurrences(of: "IN (N ids)", with: "= ?")
                    : template.replacingOccurrences(of: "N ids", with: "\(size) ids")
            }
        }
    }

    static func oneRead(_ statements: [String]) -> [String] {
        statements.isEmpty ? [] : ["BEGIN DEFERRED TRANSACTION"] + statements + ["COMMIT TRANSACTION"]
    }

    static func reads(in statements: [String], containing text: String) -> Int {
        statements.split { $0.hasPrefix("BEGIN") }.filter { $0.contains { $0.contains(text) } }.count
    }

    @Test func taskFactsAreTheSameAtEveryBatchBoundary() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let projects = try fixture.insertProjects(1000)
        let tasks = try fixture.insertTasks(1000) { Self.task("T\($0)", in: projects[$0]) }
        var latestRuns: [Int64] = []
        var agents: [Agent] = []
        try fixture.database.writer.write { db in
            for (index, task) in tasks.enumerated() {
                let (project, id) = (task.projectId, task.id!)
                var latest = Run(projectId: project, taskId: id, workflow: "delivery", status: .waitingOnYou, startedAt: Self.start.addingTimeInterval(60))
                try latest.insert(db)
                var older = Run(projectId: project, taskId: id, workflow: "delivery", status: .failed, startedAt: Self.start, endedAt: Self.start)
                try older.insert(db)
                latestRuns.append(latest.id!)
                let state = try RunEngineState.encode(RunEngineState(hold: RunHold(reason: .approval, stepId: "approve", runStepId: Int64(index), message: "Ready?")))
                try db.execute(sql: "UPDATE run SET engineState = ? WHERE id = ?", arguments: [state, latest.id])
                var second = ChatRequest(projectId: project, taskId: id, kind: .approval, title: "Second", createdAt: Self.start.addingTimeInterval(10))
                try second.insert(db)
                var first = ChatRequest(projectId: project, taskId: id, kind: .question, title: "First", createdAt: Self.start)
                try first.insert(db)
                if index % 2 == 0 {
                    var proposal = ChatMessage(projectId: project, taskId: id, kind: .proposal, text: "Plan", title: "Run", status: .open, createdAt: Self.start)
                    try proposal.insert(db)
                }
                for request in 0..<(index % 3) {
                    var card = Self.permission(project, id, Int64(index * 10 + request))
                    try card.insert(db)
                }
                for name in ["Owner", "Helper"] {
                    var agent = Agent(
                        projectId: project, role: AgentKind.builder.rawValue, name: name, status: .idle, model: "sonnet", task: "Work",
                        readOnly: true, taskId: id, createdAt: Self.start, updatedAt: Self.start
                    )
                    try agent.insert(db)
                    if (name == "Owner") == (index % 2 == 0) { agents.append(agent) }
                }
            }
        }
        fixture.runtime.planLimitDecision = { _ in .hold }
        for agent in agents { try #require(fixture.runtime.session(for: agent)).start() }
        #expect(fixture.runtime.activeLoadedSessionsByID().count == 1000)
        let unknown = Chat(id: 9_999_999, projectId: 9_999_999, title: "Unknown", body: "", source: .chat, status: .running, kind: .task, createdAt: Self.start, updatedAt: Self.start)
        _ = fixture.driver.taskFactsBatch(for: tasks)

        for size in Self.sizes {
            let asked = Array(tasks.prefix(size).reversed())
            let (facts, statements) = fixture.log.capture { fixture.driver.taskFactsBatch(for: asked + asked.prefix(3)) }
            #expect(facts.count == size)
            for (index, task) in tasks.prefix(size).enumerated() {
                let fact = try #require(facts[task.id!])
                #expect(fact.latestRun?.id == latestRuns[index])
                #expect(fact.hold?.runStepId == Int64(index))
                #expect(fact.openRequests == [.question, .approval])
                #expect(fact.hasOpenProposal == (index % 2 == 0))
                #expect(fact.pendingPermissions == index % 3)
                #expect(fact.commanderIsWorking == (index % 2 == 0))
            }
            #expect(statements == Self.oneRead(
                Self.expected(Self.runsSQL, count: size) + Self.expected(Self.statesSQL, count: size) + Self.expected(Self.requestsSQL, count: size)
                    + Self.expected(Self.proposalsSQL, Self.permissionsSQL, count: size) + Self.expected(Self.ownersSQL, count: size)
            ))
        }

        let withUnknown = fixture.driver.taskFactsBatch(for: [unknown, tasks[0]])
        #expect(withUnknown.count == 2)
        #expect(withUnknown[9_999_999] == ChatStage.Facts())
    }

    @Test func dependenciesKeepTheirOrderAndDuplicatesAtEveryBatchBoundary() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let project = try fixture.insertProjects(1)[0]
        let dependencies = try fixture.insertTasks(1000) { Self.task("D\($0)", in: project) }
        try fixture.database.writer.write { db in
            for (index, task) in dependencies.enumerated() where index % 3 == 0 {
                for _ in 0..<2 {
                    var run = Run(projectId: project, taskId: task.id!, workflow: "delivery", status: .succeeded, startedAt: Self.start, endedAt: Self.start, mergedAt: Self.start)
                    try run.insert(db)
                }
            }
        }
        var waiting = try fixture.insertTasks(1) { _ in Self.task("Waiting", in: project) }[0]
        _ = fixture.driver.taskFactsBatch(for: [waiting])

        for size in Self.sizes {
            waiting.dependsOnTaskIds = dependencies.prefix(size).reversed().map { $0.id! }
            let (facts, statements) = fixture.log.capture { fixture.driver.taskFactsBatch(for: [waiting]) }
            #expect(facts[waiting.id!]?.waitingOn == (0..<size).reversed().filter { $0 % 3 != 0 }.map { "D\($0)" })
            #expect(statements == Self.oneRead(
                Self.expected(Self.runsSQL, count: 1) + Self.expected(Self.requestsSQL, count: 1)
                    + Self.expected(Self.proposalsSQL, Self.permissionsSQL, count: 1) + Self.expected(Self.titlesSQL, Self.mergedSQL, count: size)
            ))
        }

        waiting.dependsOnTaskIds = [dependencies[2].id!, 9_999_999, dependencies[1].id!, dependencies[2].id!]
        #expect(fixture.driver.taskFactsBatch(for: [waiting])[waiting.id!]?.waitingOn == ["D2", "D1", "D2"])
    }

    @Test func permissionsOfOneTaskAddUpWithinABatchButTheLastBatchWins() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let projects = try fixture.insertProjects(401)
        let tasks = try fixture.insertTasks(401) { Self.task("T\($0)", in: projects[$0]) }
        try fixture.database.writer.write { db in
            var request: Int64 = 0
            for (task, project, count) in [(0, 0, 3), (0, 1, 2), (1, 1, 3), (1, 400, 1)] {
                for _ in 0..<count {
                    request += 1
                    var card = Self.permission(projects[project], tasks[task].id!, request)
                    try card.insert(db)
                }
            }
        }
        let facts = fixture.driver.taskFactsBatch(for: tasks)
        #expect(facts[tasks[0].id!]?.pendingPermissions == 5)
        #expect(facts[tasks[1].id!]?.pendingPermissions == 1)
        let sameBatch = fixture.driver.taskFactsBatch(for: [tasks[1], tasks[400]])
        #expect(sameBatch[tasks[1].id!]?.pendingPermissions == 4)
    }

    @Test(arguments: sizes) func theNewestReportOfEachParentDecidesWhetherToReportAgain(_ size: Int) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let chat = ChatSession(runtime: fixture.runtime, engine: RunEngine(database: fixture.database, driver: fixture.driver), driver: fixture.driver)
        let project = try fixture.insertProjects(1)[0]
        let parents = try fixture.insertTasks(size) { Self.task("Parent\($0)", in: project) }
        let children = try fixture.insertTasks(size) { Self.task("Child\($0)", in: project, parent: parents[$0].id!) }
        try fixture.database.writer.write { db in
            for (index, child) in children.enumerated() {
                var question = ChatRequest(projectId: project, taskId: child.id!, kind: .question, title: "Q", createdAt: Self.start)
                try question.insert(db)
                let states: [TaskReportState] = index % 2 == 0 ? [.finished, .needsYou] : [.needsYou, .finished]
                for (age, state) in states.enumerated() {
                    var note = ChatMessage(
                        projectId: project, taskId: parents[index].id!, kind: .note, text: "Report", title: TaskReport.Title(taskId: child.id!, state: state).text,
                        createdAt: Self.start.addingTimeInterval(Double(age))
                    )
                    try note.insert(db)
                }
            }
        }
        let report = TaskReport(chat: chat, now: Self.start)
        let (_, statements) = fixture.log.capture { report.check(now: Self.start) }
        let posted = try fixture.database.writer.read { db in
            try Int64.fetchAll(db, sql: "SELECT taskId FROM chatMessage WHERE kind = 'note' AND text != 'Report' ORDER BY id")
        }
        #expect(posted == parents.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element.id! })
        #expect(statements.filter { $0.contains("title LIKE") } == Self.expected(Self.reportsSQL, count: size))
        #expect(Self.reads(in: statements, containing: "title LIKE") == min(size, 1))
    }

    @Test(arguments: sizes) func aSpecDraftIsRefreshedFromEveryTaskItNames(_ size: Int) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let chat = ChatSession(runtime: fixture.runtime, engine: RunEngine(database: fixture.database, driver: fixture.driver), driver: fixture.driver)
        let project = try fixture.insertProjects(1)[0]
        let main = try fixture.insertTasks(1) { _ in Self.task("Main", in: project) }[0]
        let tasks = try fixture.insertTasks(size) { index in
            var task = Self.task("T\(index)", in: project, status: .done)
            task.closedAt = Self.start
            task.closeReason = index % 2 == 0 ? .done : .dropped
            return task
        }
        let named = tasks.reversed().map { $0.id! } + tasks.prefix(2).map { $0.id! }
        func draft(_ ids: [Int64]) -> SpecDraftInfo {
            var info = SpecDraftInfo(
                version: 1, criteria: 1, review: SpecReviewStatus(reason: "test"), draftId: "d1",
                tasks: ids.enumerated().map { index, id in
                    var entry = SpecDraftTask(key: "k\(index)", title: "T", brief: "")
                    entry.taskId = id
                    entry.status = .incoming
                    entry.stage = "idle"
                    return entry
                }
            )
            info.majorTaskId = main.id!
            return info
        }
        let known = try fixture.database.insert(ChatMessage(projectId: project, taskId: main.id!, kind: .specDraft, text: draft(named).json, title: "Major", status: .started, createdAt: Self.start))
        let (_, statements) = fixture.log.capture { TaskReport(chat: chat, now: Self.start).check(now: Self.start) }
        let entries = try #require(try fixture.database.chatMessage(id: known.id!)?.specDraft).tasks ?? []
        #expect(entries.map(\.taskId) == named)
        #expect(entries.map(\.stage) == named.map { id in (tasks.firstIndex { $0.id == id }! % 2 == 0 ? ChatStage.done : .dropped).rawValue })
        #expect(entries.allSatisfy { $0.status == .done })
        #expect(statements.filter { $0.hasPrefix(#"SELECT * FROM "task" WHERE "id""#) } == Self.expected(Self.tasksSQL, count: size))
        #expect(Self.reads(in: statements, containing: #"SELECT * FROM "task" WHERE "id""#) == min(size, 1))

        let missing = try fixture.database.insert(ChatMessage(projectId: project, taskId: main.id!, kind: .specDraft, text: draft([9_999_999]).json, title: "Major", status: .started, createdAt: Self.start))
        TaskReport(chat: chat, now: Self.start).check(now: Self.start)
        #expect(try fixture.database.chatMessage(id: missing.id!)?.specDraft?.tasks?.map(\.stage) == ["idle"])
    }

    @Test func runsThatFinishedAreFoundInIdOrderAtEveryBatchBoundary() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let project = try fixture.insertProjects(1)[0]
        let task = try fixture.insertTasks(1) { _ in Self.task("T", in: project) }[0]
        let statuses: [(RunStatus, Date?)] = [(.succeeded, Self.start), (.running, nil), (.failed, Self.start), (.cancelled, nil)]
        let runs: [Int64] = try fixture.database.writer.write { db in
            try (0..<1000).map { index in
                let (status, endedAt) = statuses[index % statuses.count]
                var run = Run(projectId: project, taskId: task.id!, workflow: "delivery", status: status, startedAt: Self.start, endedAt: endedAt)
                try run.insert(db)
                return run.id!
            }
        }
        func delta(_ ids: some Sequence<Int64>) throws -> (ChatNotificationDelta, [String]) {
            var watermark = ChatNotificationWatermark()
            watermark.lastRunId = runs.last!
            watermark.unfinishedRunIds = Set(ids)
            return try fixture.log.capture {
                try fixture.database.writer.read { try AppDatabase.fetchChatNotificationDelta($0, after: watermark) }
            }
        }
        _ = try delta(runs)
        for size in Self.sizes {
            let (found, statements) = try delta(runs.prefix(size))
            let finished = runs.prefix(size).enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            #expect(found.sources.runs.map(\.id) == finished)
            #expect(found.finishedRunIds == Set(finished))
            #expect(found.newUnfinishedRunIds.isEmpty)
            #expect(statements == Self.oneRead(
                ["SELECT MAX(id) FROM chatMessage", "SELECT MAX(id) FROM run"] + Self.expected(Self.finishedRunsSQL, count: size)
            ))
        }
        #expect(try delta([9_999_999, runs[2], runs[0]]).0.sources.runs.map(\.id) == [runs[0], runs[2]])
    }

    @Test func fleetSummariesKeepTheAskedOrderAndDuplicatesAtEveryBatchBoundary() async throws {
        let root = DaemonTestPaths.shortDirectory("idb-fleet")
        defer { try? FileManager.default.removeItem(at: root) }
        let options = HostOptions(
            runsBackgroundLoops: false, providerMode: .claudeSignIn, skipsInitialEnvironmentCheck: true, remoteAccessShutdownGrace: .milliseconds(50)
        )
        let host = try await SaturnHost.start(paths: AppPaths(root: root), secrets: InMemorySecretStore(), options: options)
        let project = try #require(try host.database.openProject(at: root.appending(path: "repo")).id)
        let ids: [Int64] = try await host.database.writer.write { db in
            try (0..<1000).map { index in
                var task = Self.task("T\(index)", in: project)
                task.kind = index % 5 == 4 ? .chat : .task
                try task.insert(db)
                return task.id!
            }
        }
        for size in Self.sizes {
            let asked = ids.prefix(size).reversed() + [9_999_999] + ids.prefix(2)
            let summaries = try await host.perform(ChatCommands.TaskSummaries(taskIds: Array(asked)))
            #expect(summaries.map(\.taskId) == asked.filter { id in ids.firstIndex(of: id).map { $0 % 5 != 4 } ?? false })
        }
        #expect(try await host.perform(ChatCommands.TaskSummaries(taskIds: [])).isEmpty)
        await host.stop()
    }
}
