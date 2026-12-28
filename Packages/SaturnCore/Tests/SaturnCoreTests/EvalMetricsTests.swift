import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct EvalMetricsTests {
    static let machine = EvalMachine(daemonID: "D-1", name: "Studio")
    static let tagOne = EvalConfigTag(saturnVersion: "1.0 (aaa)", promptHash: String(repeating: "a", count: 64), models: ["builder": "opus"])
    static let tagTwo = EvalConfigTag(saturnVersion: "1.1 (bbb)", promptHash: String(repeating: "b", count: 64), models: ["builder": "sonnet"])

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func day(_ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    static func label(_ tag: EvalConfigTag?) -> String {
        EvalConfigMetrics(configTag: tag, runs: 0, firstTryRate: nil, reworkRate: nil, costPerApprovedUSD: nil, medianMinutesToMerge: nil).label
    }

    static let since = day(11, 1, 0)
    static let until = day(12, 1, 0)

    struct Fixture {
        let database: AppDatabase
        let alpha: Int64 = 1
        let beta: Int64 = 2
        let global: Int64 = 3
        let closedEmpty: Int64 = 4

        func metrics(projectID: Int64? = nil, since: Date = EvalMetricsTests.since, until: Date = EvalMetricsTests.until) throws -> EvalMetrics {
            try database.evalMetrics(projectID: projectID, since: since, until: until, machine: EvalMetricsTests.machine, calendar: EvalMetricsTests.calendar)
        }
    }

    struct RunRow {
        var id: Int64
        var project: Int64
        var status: String
        var outcome: EvalOutcome?
        var tag: EvalConfigTag?
        var cost: Double
        var started: Date
        var merged: Date? = nil
    }

    static func make() throws -> Fixture {
        let database = try AppDatabase.inMemory()
        let now = day(11, 1)
        let projects: [(Int64, String, Int, String)] = [
            (1, "Alpha <Lab> & \"Co\"", 1, "project"), (2, "Beta", 0, "project"), (3, "All projects", 1, "global"), (4, "Dusty", 0, "project"),
        ]
        let runs = [
            RunRow(id: 1, project: 1, status: "succeeded", outcome: .mergedFirstTry, tag: tagOne, cost: 2, started: day(11, 2), merged: day(11, 2, 11)),
            RunRow(id: 2, project: 1, status: "succeeded", outcome: .mergedAfterRework, tag: tagOne, cost: 4, started: day(11, 3), merged: day(11, 3, 13)),
            RunRow(id: 3, project: 1, status: "failed", outcome: .failed, tag: nil, cost: 1, started: day(11, 10)),
            RunRow(id: 4, project: 1, status: "cancelled", outcome: .closed, tag: tagTwo, cost: 0.5, started: day(11, 11)),
            RunRow(id: 5, project: 1, status: "running", outcome: nil, tag: nil, cost: 0.25, started: day(11, 20)),
            RunRow(id: 6, project: 1, status: "succeeded", outcome: .mergedFirstTry, tag: tagOne, cost: 100, started: day(10, 15), merged: day(10, 15, 11)),
            RunRow(id: 7, project: 2, status: "succeeded", outcome: .mergedFirstTry, tag: tagTwo, cost: 3, started: day(11, 12), merged: day(11, 12, 10)),
            RunRow(id: 8, project: 3, status: "succeeded", outcome: .mergedFirstTry, tag: tagOne, cost: 50, started: day(11, 4), merged: day(11, 4, 11)),
        ]
        let encoder = JSONEncoder()
        func output(rounds: [Int]) throws -> String {
            String(decoding: try encoder.encode(StepOutput(checks: rounds.map { CheckReport(round: $0, results: []) })), as: UTF8.self)
        }
        try database.writer.write { db in
            for (id, name, open, kind) in projects {
                try db.execute(sql: "INSERT INTO project (id, name, path, isOpen, createdAt, lastOpenedAt, kind) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [id, name, "/tmp/eval-\(id)", open, now, now, kind])
            }
            for run in runs {
                try db.execute(sql: "INSERT INTO task (id, projectId, title, source, status, kind, createdAt, updatedAt) VALUES (?, ?, 'T', 'chat', 'incoming', 'task', ?, ?)", arguments: [run.id, run.project, now, now])
                let ended: Date? = run.status == "running" ? nil : run.merged ?? run.started.addingTimeInterval(1800)
                try db.execute(
                    sql: "INSERT INTO run (id, projectId, taskId, workflow, status, costUSD, startedAt, endedAt, mergedAt, title, workflowSnapshot, evalOutcome, configTag) VALUES (?, ?, ?, 'delivery', ?, ?, ?, ?, ?, 'T', '', ?, ?)",
                    arguments: [run.id, run.project, run.id, run.status, run.cost, run.started, ended, run.merged, run.outcome?.rawValue, try run.tag.map(RunEvalTags.encode)]
                )
            }
            let steps: [(Int64, String, String, String?, String?)] = [
                (1, "checks", "succeeded", nil, try output(rounds: [1])),
                (1, "approve", "succeeded", StepOutcome.approved, nil),
                (2, "checks", "succeeded", nil, try output(rounds: [1, 2])),
                (2, "approve", "succeeded", StepOutcome.changesRequested, nil),
                (2, "approve", "succeeded", StepOutcome.approved, nil),
                (5, "approve", "running", nil, nil),
                (8, "approve", "succeeded", StepOutcome.changesRequested, nil),
            ]
            for (runId, stepId, status, outcome, output) in steps {
                try db.execute(sql: "INSERT INTO runStep (runId, stepId, status, outcome, output, startedAt, endedAt) VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [runId, stepId, status, outcome, output, day(11, 2), day(11, 2, 11)])
            }
            let requests: [(Int64, Int64, String, String)] = [
                (1, 1, "question", "answered"), (1, 1, "approval", "answered"), (1, 1, "question", "open"),
                (1, 1, "notice", "answered"), (2, 1, "gate", "answered"), (2, 1, "question", "dismissed"),
                (7, 2, "approval", "answered"), (8, 3, "question", "answered"),
            ]
            for (runId, projectId, kind, status) in requests {
                try db.execute(sql: "INSERT INTO chatRequest (projectId, taskId, runId, kind, title, status, createdAt) VALUES (?, ?, ?, ?, 'R', ?, ?)", arguments: [projectId, runId, runId, kind, status, now])
            }
            let permissions: [(Int64, Date?, Int64?)] = [(1, now, nil), (1, now, 99), (1, nil, nil), (2, now, nil)]
            for (runId, answeredAt, requestId) in permissions {
                try db.execute(
                    sql: "INSERT INTO permissionRequest (projectId, agentId, capability, request, status, createdAt, answeredAt, runId, requestId) VALUES (1, 1, 'network', '{}', 'allowed', ?, ?, ?, ?)",
                    arguments: [now, answeredAt, runId, requestId]
                )
            }
        }
        return Fixture(database: database)
    }

    @Test func eachProjectSumsItsRunsInTheWindow() throws {
        let metrics = try Self.make().metrics()
        #expect(metrics.machine == Self.machine)
        #expect(metrics.since == Self.since && metrics.until == Self.until)
        let alpha = try #require(metrics.projects.first { $0.projectID == 1 })
        #expect(alpha.name == "Alpha <Lab> & \"Co\"")
        #expect(alpha.runs == 5)
        #expect(alpha.outcomes == EvalOutcomeCounts(mergedFirstTry: 1, mergedAfterRework: 1, closed: 1, failed: 1))
        #expect(alpha.firstTryRate == 0.25)
        #expect(alpha.reworkRate == 0.5)
        #expect(alpha.checkFailFirstRate == 0.5)
        #expect(try #require(alpha.sentBackRate) == 1.0 / 3.0)
        #expect(alpha.costUSD == 7.75)
        #expect(alpha.costPerApprovedUSD == 3.875)
        #expect(alpha.medianMinutesToMerge == 120)

        let beta = try #require(metrics.projects.first { $0.projectID == 2 })
        #expect(beta.runs == 1)
        #expect(beta.firstTryRate == 1)
        #expect(beta.reworkRate == 0)
        #expect(beta.checkFailFirstRate == nil)
        #expect(beta.costPerApprovedUSD == 3)
        #expect(beta.medianMinutesToMerge == 0)
    }

    @Test func userInterventionsCountAnsweredQuestionsApprovalsGatesAndPermissionRepliesButNotNoticesOrUnansweredCards() throws {
        let metrics = try Self.make().metrics()
        #expect(metrics.projects.first { $0.projectID == 1 }?.userInterventions == 5)
        #expect(metrics.projects.first { $0.projectID == 2 }?.userInterventions == 1)
    }

    @Test func onlyRealProjectsAreAggregatedAndAClosedProjectWithoutRunsIsLeftOut() throws {
        let metrics = try Self.make().metrics()
        #expect(metrics.projects.map(\.projectID) == [1, 2])
        #expect(!metrics.projects.contains { $0.name == "All projects" })
        #expect(metrics.byConfig.reduce(0) { $0 + $1.runs } == 6)
        #expect(metrics.weeks.reduce(0) { $0 + $1.runs } == 5)
        #expect(metrics.weeks.reduce(0) { $0 + $1.costUSD } == 9)
    }

    @Test func runsAreGroupedByConfigWithUntaggedLast() throws {
        let metrics = try Self.make().metrics()
        #expect(metrics.byConfig.map(\.label) == [Self.label(Self.tagOne), Self.label(Self.tagTwo), "untagged"])
        #expect(metrics.byConfig.map(\.configTag) == [Self.tagOne, Self.tagTwo, nil])
        #expect(metrics.byConfig.map(\.runs) == [2, 2, 2])
        #expect(metrics.byConfig.map(\.firstTryRate) == [0.5, 0.5, 0])
        #expect(metrics.byConfig[0].reworkRate == 0.5)
        #expect(metrics.byConfig[0].costPerApprovedUSD == 3)
        #expect(metrics.byConfig[0].medianMinutesToMerge == 120)
        #expect(metrics.byConfig[2].costPerApprovedUSD == nil)
        #expect(metrics.byConfig[2].medianMinutesToMerge == nil)
    }

    @Test func theProjectFilterNarrowsEverySection() throws {
        let metrics = try Self.make().metrics(projectID: 2)
        #expect(metrics.projects.map(\.projectID) == [2])
        #expect(metrics.byConfig.map(\.configTag) == [Self.tagTwo])
        #expect(metrics.byConfig.map(\.runs) == [1])
        #expect(metrics.weeks.reduce(0) { $0 + $1.runs } == 1)
        #expect(try Self.make().metrics(projectID: 3).projects.isEmpty)
        #expect(try Self.make().metrics(projectID: 3).weeks.isEmpty)
    }

    @Test func theWindowKeepsOnlyRunsStartedInsideIt() throws {
        let fixture = try Self.make()
        let narrow = try fixture.metrics(since: Self.day(11, 3, 0), until: Self.day(11, 11, 0))
        let alpha = try #require(narrow.projects.first { $0.projectID == 1 })
        #expect(alpha.runs == 2)
        #expect(alpha.outcomes == EvalOutcomeCounts(mergedAfterRework: 1, failed: 1))
        #expect(alpha.costUSD == 5)
        #expect(!narrow.projects.contains { $0.projectID == 2 })
        #expect(narrow.weeks.allSatisfy { $0.start >= Self.calendar.dateInterval(of: .weekOfYear, for: Self.day(11, 3, 0))!.start })
        #expect(narrow.weeks.allSatisfy { $0.start <= Self.day(11, 11, 0) })

        let october = try fixture.metrics(since: Self.day(10, 1, 0), until: Self.day(10, 31, 0))
        #expect(october.projects.first { $0.projectID == 1 }?.runs == 1)
        #expect(october.projects.first { $0.projectID == 1 }?.costUSD == 100)
    }

    @Test func weeksCoverTheWindowAndCarryTheFirstTryRate() throws {
        let metrics = try Self.make().metrics()
        let starts = metrics.weeks.map(\.start)
        #expect(starts == starts.sorted())
        #expect(starts.first == Self.calendar.dateInterval(of: .weekOfYear, for: Self.day(11, 2))!.start)
        #expect(starts.last == Self.calendar.dateInterval(of: .weekOfYear, for: Self.until)!.start)
        let firstWeek = try #require(metrics.weeks.first)
        #expect(firstWeek.firstTryRate == 0.5)
        #expect(firstWeek.approvedChanges == 2)
    }

    @Test func anEmptyDatabaseGivesEmptyMetrics() throws {
        let metrics = try AppDatabase.inMemory().evalMetrics(projectID: nil, since: Self.since, until: Self.until, machine: Self.machine)
        #expect(metrics.projects.isEmpty)
        #expect(metrics.byConfig.isEmpty)
        #expect(metrics.weeks.isEmpty)
    }

    @Test func theMetricsRoundTripAsJSON() throws {
        let metrics = try Self.make().metrics()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(EvalMetrics.self, from: encoder.encode(metrics)) == metrics)
    }
}

@MainActor
@Suite(.serialized) struct EvalMetricsDaemonTests {
    @Test func aRunMergedThroughTheDaemonShowsUpInEvalMetricsWithItsTagAndOutcome() async throws {
        let h = try await DaemonHarness.make()
        try await h.installLegacyWorkflows()
        let client = try await h.connectedClient()
        defer { client.stop() }

        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)
        try await waitUntil { (try? client.database?.openProjects())?.map(\.id) == [projectID] }
        let since = Date().addingTimeInterval(-3600)
        let chat = try await client.send(ChatCommands.CreateEmpty(projectID: projectID, title: "Add alpha and beta", body: "Two files, please."))
        let run = try await client.send(RunCommands.Start(chatID: chat.id!))
        let runID = try #require(run.id)

        let tag = try #require(try h.host.database.evalTags(runId: runID).configTag)
        #expect(tag.saturnVersion == EvalConfigTag.runningVersion)
        #expect(!tag.models.isEmpty)

        func hold() -> RunHold? { (try? client.database?.engineState(runId: runID))?.hold }
        try await waitUntil(timeout: .seconds(90)) { hold()?.reason == .approval }
        let open = try await client.send(EvalCommands.Metrics(projectID: projectID, since: since, until: Date().addingTimeInterval(3600)))
        #expect(open.projects.map(\.runs) == [1])
        #expect(open.projects.first?.outcomes == EvalOutcomeCounts())

        _ = try await client.send(RunCommands.ResolveApproval(runID: runID, approved: true, requestID: hold()?.requestId))
        try await waitUntil(timeout: .seconds(60)) { (try? client.database?.run(id: runID))??.status == .succeeded }

        let metrics = try await client.send(EvalCommands.Metrics(projectID: nil, since: since, until: Date().addingTimeInterval(3600)))
        #expect(metrics.machine.daemonID == h.host.identity.id.uuidString)
        #expect(metrics.machine.name == h.host.identity.name)
        #expect(metrics.projects.map(\.projectID) == [projectID])
        let row = try #require(metrics.projects.first)
        #expect(row.runs == 1)
        #expect(row.outcomes.mergedFirstTry + row.outcomes.mergedAfterRework == 1)
        #expect(row.userInterventions >= 1)
        #expect(metrics.byConfig.map(\.configTag) == [tag])
        #expect(metrics.weeks.reduce(0) { $0 + $1.runs } == 1)

        let html = EvalReportRenderer.metricsHTML([metrics], filter: EvalFilter(since: since, until: Date()))
        #expect(html.contains(EvalMetricsTests.label(tag)))

        await #expect(throws: (any Error).self) {
            try await client.send(EvalCommands.Metrics(projectID: nil, since: Date(), until: since))
        }
        await h.cleanUp()
    }

    private func waitUntil(timeout: Duration = .seconds(10), _ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while try !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
