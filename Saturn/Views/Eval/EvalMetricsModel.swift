#if DEBUG
import Foundation
import Observation
import SaturnCore

@MainActor
@Observable
final class EvalMetricsModel {
    @ObservationIgnored private let backend: any EvalBackend
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var generation = 0

    private(set) var reports: [EvalMetrics] = []
    private(set) var knownProjects: [EvalProjectOption] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    var project: EvalProjectKey?
    var range = EvalDateRange.month {
        didSet { if range != .custom { applyRange() } }
    }
    var since: Date
    var until: Date

    init(backend: any EvalBackend, now: @escaping () -> Date = { .now }, reports: [EvalMetrics] = []) {
        self.backend = backend
        self.now = now
        self.reports = reports
        knownProjects = EvalMetricsBoard(reports: reports).options
        let end = now()
        until = end
        since = Calendar.current.date(byAdding: .day, value: -30, to: end) ?? end
    }

    var query: EvalMetricsQuery { EvalMetricsQuery(project: project, since: since, until: until) }

    var board: EvalMetricsBoard { EvalMetricsBoard(reports: reports, selection: project) }

    var filter: EvalFilter {
        let option = knownProjects.first { $0.key == project }
        let row = board.projects.first { $0.key == project }
        return EvalFilter(
            daemonID: project?.daemonID, projectID: project?.projectID,
            projectName: row?.metrics.name ?? option?.title, since: since, until: until
        )
    }

    var exportHTML: String { EvalReportRenderer.metricsHTML(reports, filter: filter) }

    func chooseCustomRange(since: Date, until: Date) {
        range = .custom
        self.since = min(since, until)
        self.until = max(since, until)
    }

    func load() async {
        generation += 1
        let mine = generation
        let asked = query
        isLoading = true
        errorMessage = nil
        do {
            let fetched = try await backend.metrics(asked)
            guard mine == generation else { return }
            reports = fetched
            if asked.project == nil {
                knownProjects = EvalMetricsBoard(reports: fetched).options
            }
        } catch {
            guard mine == generation else { return }
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func applyRange() {
        let bounds = range.bounds(now: now(), custom: since...until)
        since = bounds.lowerBound
        until = bounds.upperBound
    }
}
#endif
