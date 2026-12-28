import Foundation
import GRDB

struct EvalRunFacts: Sendable, Hashable {
    var run: Run
    var tags: RunEvalTags
    var checkRuns = 0
    var checkRunsFailingFirst = 0
    var approvals = 0
    var sentBack = 0
    var interventions = 0

    var minutesToMerge: Double? {
        guard tags.outcome?.isMerged == true, let mergedAt = run.mergedAt else { return nil }
        return mergedAt.timeIntervalSince(run.startedAt) / 60
    }

    var decidedAt: Date? { tags.outcome == nil ? nil : run.mergedAt ?? run.endedAt ?? run.startedAt }
}

struct EvalRunSummary: Sendable, Hashable {
    var runs = 0
    var outcomes = EvalOutcomeCounts()
    var checkRuns = 0
    var checkRunsFailingFirst = 0
    var approvals = 0
    var sentBack = 0
    var costUSD: Double = 0
    var minutesToMerge: [Double] = []
    var interventions = 0

    init(_ facts: [EvalRunFacts]) {
        for fact in facts {
            runs += 1
            costUSD += fact.run.costUSD
            checkRuns += fact.checkRuns
            checkRunsFailingFirst += fact.checkRunsFailingFirst
            approvals += fact.approvals
            sentBack += fact.sentBack
            interventions += fact.interventions
            if let minutes = fact.minutesToMerge { minutesToMerge.append(minutes) }
            switch fact.tags.outcome {
            case .mergedFirstTry: outcomes.mergedFirstTry += 1
            case .mergedAfterRework: outcomes.mergedAfterRework += 1
            case .closed: outcomes.closed += 1
            case .failed: outcomes.failed += 1
            case nil: break
            }
        }
    }

    var merged: Int { outcomes.mergedFirstTry + outcomes.mergedAfterRework }
    var decided: Int { merged + outcomes.closed + outcomes.failed }

    var firstTryRate: Double? { Self.rate(outcomes.mergedFirstTry, decided) }
    var reworkRate: Double? { Self.rate(outcomes.mergedAfterRework, merged) }
    var checkFailFirstRate: Double? { Self.rate(checkRunsFailingFirst, checkRuns) }
    var sentBackRate: Double? { Self.rate(sentBack, approvals) }
    var costPerApprovedUSD: Double? { merged == 0 ? nil : costUSD / Double(merged) }
    var medianMinutesToMerge: Double? { QualityWeek.median(minutesToMerge) }

    static func rate(_ part: Int, _ whole: Int) -> Double? {
        whole == 0 ? nil : Double(part) / Double(whole)
    }
}

extension AppDatabase {
    static let interventionKinds: [ChatRequestKind] = [.question, .approval, .gate, .permission, .pinReview, .failure, .loopLimit, .budget, .planLimit]

    public func evalMetrics(
        projectID: Int64?, since: Date, until: Date, machine: EvalMachine, calendar: Calendar = .current
    ) throws -> EvalMetrics {
        let projects = try evalProjects(projectID: projectID, since: since, until: until)
        let facts = try evalRunFacts(projectIds: projects.map(\.id), since: since, until: until)
        let byProject = Dictionary(grouping: facts, by: \.run.projectId)
        let projectRows = projects.map { project in
            Self.projectMetrics(id: project.id, name: project.name, facts: byProject[project.id] ?? [])
        }
        let configRows = Dictionary(grouping: facts, by: \.tags.configTag)
            .map { Self.configMetrics(tag: $0.key, facts: $0.value) }
            .sorted(by: Self.configOrder)
        let weeks = try evalWeeks(projectIds: projects.map(\.id), facts: facts, since: since, until: until, calendar: calendar)
        return EvalMetrics(machine: machine, since: since, until: until, projects: projectRows, byConfig: configRows, weeks: weeks)
    }

    struct EvalProjectRef: Sendable, Hashable {
        var id: Int64
        var name: String
    }

    func evalProjects(projectID: Int64?, since: Date, until: Date) throws -> [EvalProjectRef] {
        try writer.read { db in
            var sql = """
                SELECT id, name FROM project
                WHERE kind = ?
                AND (isOpen = 1 OR EXISTS (SELECT 1 FROM run WHERE run.projectId = project.id AND run.startedAt >= ? AND run.startedAt <= ?))
                """
            var arguments: StatementArguments = [ProjectKind.project.rawValue, since, until]
            if let projectID {
                sql += " AND id = ?"
                arguments += [projectID]
            }
            return try Row.fetchAll(db, sql: sql + " ORDER BY name COLLATE NOCASE, id", arguments: arguments)
                .map { EvalProjectRef(id: $0["id"], name: $0["name"]) }
        }
    }

    func evalRunFacts(projectIds: [Int64], since: Date, until: Date) throws -> [EvalRunFacts] {
        guard !projectIds.isEmpty else { return [] }
        let (runs, steps, requests, permissions) = try writer.read { db in
            let runs = try Run
                .filter(projectIds.contains(Column("projectId")))
                .filter(Column("startedAt") >= since && Column("startedAt") <= until)
                .order(Column("startedAt"), Column("id"))
                .fetchAll(db)
            let runIds = runs.compactMap(\.id)
            let steps = try RunStep.filter(runIds.contains(Column("runId"))).fetchAll(db)
            let requests = try ChatRequest
                .filter(runIds.contains(Column("runId")))
                .filter(Column("status") == ChatRequestState.answered.rawValue)
                .filter(Self.interventionKinds.map(\.rawValue).contains(Column("kind")))
                .fetchAll(db)
            let permissions = try Self.unlinkedPermissionReplies(runIds: runIds, db)
            return (runs, steps, requests, permissions)
        }
        let tags = try evalTags(runIds: runs.compactMap(\.id))
        let stepsByRun = Dictionary(grouping: steps, by: \.runId)
        let requestsByRun = Dictionary(grouping: requests) { $0.runId ?? 0 }
        return runs.compactMap { run in
            guard let id = run.id else { return nil }
            var fact = EvalRunFacts(run: run, tags: tags[id] ?? RunEvalTags())
            Self.countSteps(stepsByRun[id] ?? [], pipeline: RunEngine.pipeline(for: run, crew: nil), into: &fact)
            fact.interventions = (requestsByRun[id]?.count ?? 0) + (permissions[id] ?? 0)
            return fact
        }
    }

    static func unlinkedPermissionReplies(runIds: [Int64], _ db: Database) throws -> [Int64: Int] {
        guard !runIds.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: runIds.count).joined(separator: ",")
        let rows = try Row.fetchAll(db, sql: """
            SELECT runId, COUNT(*) AS replies FROM permissionRequest
            WHERE runId IN (\(placeholders)) AND answeredAt IS NOT NULL AND requestId IS NULL
            GROUP BY runId
            """, arguments: StatementArguments(runIds))
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["runId"] as Int64, $0["replies"] as Int) })
    }

    static func countSteps(_ steps: [RunStep], pipeline: DeliveryPipeline, into fact: inout EvalRunFacts) {
        let decoder = JSONDecoder()
        for step in steps {
            let output = step.output.flatMap { try? decoder.decode(StepOutput.self, from: Data($0.utf8)) }
            if let reports = output?.checks, !reports.isEmpty, [.succeeded, .failed].contains(step.status) {
                fact.checkRuns += 1
                if (reports.map(\.round).max() ?? 1) > 1 || step.status == .failed { fact.checkRunsFailingFirst += 1 }
            }
            if pipeline.step(step.stepId)?.kind == .approve, step.status == .succeeded {
                fact.approvals += 1
                if step.outcome == StepOutcome.changesRequested { fact.sentBack += 1 }
            }
        }
    }

    static func projectMetrics(id: Int64, name: String, facts: [EvalRunFacts]) -> EvalProjectMetrics {
        let summary = EvalRunSummary(facts)
        return EvalProjectMetrics(
            projectID: id, name: name, runs: summary.runs, outcomes: summary.outcomes,
            firstTryRate: summary.firstTryRate, reworkRate: summary.reworkRate,
            checkFailFirstRate: summary.checkFailFirstRate, sentBackRate: summary.sentBackRate,
            costUSD: summary.costUSD, costPerApprovedUSD: summary.costPerApprovedUSD,
            medianMinutesToMerge: summary.medianMinutesToMerge, userInterventions: summary.interventions
        )
    }

    static func configMetrics(tag: EvalConfigTag?, facts: [EvalRunFacts]) -> EvalConfigMetrics {
        let summary = EvalRunSummary(facts)
        return EvalConfigMetrics(
            configTag: tag, runs: summary.runs, firstTryRate: summary.firstTryRate, reworkRate: summary.reworkRate,
            costPerApprovedUSD: summary.costPerApprovedUSD, medianMinutesToMerge: summary.medianMinutesToMerge
        )
    }

    static func configOrder(_ lhs: EvalConfigMetrics, _ rhs: EvalConfigMetrics) -> Bool {
        if (lhs.configTag == nil) != (rhs.configTag == nil) { return rhs.configTag == nil }
        if lhs.runs != rhs.runs { return lhs.runs > rhs.runs }
        return lhs.label < rhs.label
    }

    func evalWeeks(projectIds: [Int64], facts: [EvalRunFacts], since: Date, until: Date, calendar: Calendar) throws -> [EvalWeekMetrics] {
        guard !projectIds.isEmpty else { return [] }
        let earliest = max(since, facts.map(\.run.startedAt).min() ?? until)
        guard let firstWeek = calendar.dateInterval(of: .weekOfYear, for: earliest)?.start,
              let lastWeek = calendar.dateInterval(of: .weekOfYear, for: until)?.start else { return [] }
        let span = calendar.dateComponents([.weekOfYear], from: firstWeek, to: lastWeek).weekOfYear ?? 0
        let report = try qualityReport(projectIds: projectIds, weeks: min(max(span + 1, 1), 520), now: until, calendar: calendar)
        let decidedByWeek = Dictionary(grouping: facts.filter { $0.decidedAt != nil }) { fact in
            fact.decidedAt.flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start } ?? firstWeek
        }
        return report.weeks.map { week in
            EvalWeekMetrics(
                start: week.start, runs: week.finishedRuns, approvedChanges: week.approvedChanges,
                firstTryRate: EvalRunSummary(decidedByWeek[week.start] ?? []).firstTryRate,
                reworkRate: week.reworkRate, checkFailFirstRate: week.checkFailureRate,
                costUSD: week.costUSD, costPerApprovedUSD: week.costPerApprovedChange
            )
        }
    }
}
