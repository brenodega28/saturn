#if DEBUG
import Foundation
import Observation
import SaturnCore

@MainActor
@Observable
final class EvalSuiteModel {
    enum Phase: Equatable {
        case idle
        case estimating
        case confirming(EvalEstimate)
        case starting
        case running(String)
    }

    @ObservationIgnored private let backend: any EvalBackend
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private var polling: Task<Void, Never>?

    private(set) var selection = EvalCaseSelection()
    private(set) var phase = Phase.idle
    private(set) var history: [EvalSuiteRun] = []
    private(set) var liveRun: EvalSuiteRun?
    private(set) var errorMessage: String?
    private(set) var exported: EvalExportResult?
    private(set) var isExporting = false

    var repeats = 1
    var viewedRunID: String?
    var exportVersion: String
    var exportRepoPath: String

    init(
        backend: any EvalBackend, pollInterval: Duration = .seconds(2), cases: [EvalCaseSummary] = [], selected: Set<String> = [],
        history: [EvalSuiteRun] = [], phase: Phase = .idle, liveRun: EvalSuiteRun? = nil
    ) {
        self.backend = backend
        self.pollInterval = pollInterval
        selection = EvalCaseSelection(cases: cases, selected: selected)
        self.history = history
        self.phase = phase
        self.liveRun = liveRun
        exportVersion = backend.defaultVersion
        exportRepoPath = backend.defaultRepoPath
    }

    var isBusy: Bool { phase != .idle }
    var canRun: Bool { phase == .idle && !selection.isEmpty }
    var activeRunID: String? {
        if case .running(let id) = phase { return id }
        return nil
    }

    var displayedRun: EvalSuiteRun? {
        if let liveRun, activeRunID == liveRun.runID { return liveRun }
        guard let viewedRunID else { return history.first }
        return history.first { $0.runID == viewedRunID }
    }

    var comparison: EvalRunComparison? {
        guard let run = displayedRun, run.state != .running,
              let previous = EvalRunComparison.previous(of: run, in: history) else { return nil }
        return EvalRunComparison(current: run, previous: previous)
    }

    var estimate: EvalEstimate? {
        if case .confirming(let estimate) = phase { return estimate }
        return nil
    }

    func edit(_ change: (inout EvalCaseSelection) -> Void) {
        change(&selection)
    }

    func loadCases() async {
        do {
            let cases = try await backend.suiteCases()
            let known = Set(cases.map(\.id))
            selection.cases = cases
            selection.selected.formIntersection(known)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadHistory() async {
        do {
            history = try await backend.runs().sorted { $0.startedAt > $1.startedAt }
            if phase == .idle, let running = history.first(where: { $0.state == .running }) {
                phase = .running(running.runID)
                startPolling(running.runID)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestEstimate() async {
        guard canRun else { return }
        errorMessage = nil
        phase = .estimating
        do {
            phase = .confirming(try await backend.estimate(caseIDs: selection.selectedIDs, repeats: repeats))
        } catch {
            errorMessage = error.localizedDescription
            phase = .idle
        }
    }

    func dismissEstimate() {
        if case .confirming = phase { phase = .idle }
    }

    func confirmRun() async {
        guard case .confirming = phase else { return }
        phase = .starting
        do {
            let runID = try await backend.startRun(caseIDs: selection.selectedIDs, repeats: repeats)
            exported = nil
            phase = .running(runID)
            startPolling(runID)
        } catch {
            errorMessage = error.localizedDescription
            phase = .idle
        }
    }

    func cancel() async {
        guard let runID = activeRunID else { return }
        do {
            try await backend.cancelRun(runID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopPolling() {
        polling?.cancel()
        polling = nil
        if case .running = phase { phase = .idle }
    }

    func export() async {
        guard let run = displayedRun, run.state != .running else { return }
        isExporting = true
        errorMessage = nil
        do {
            exported = try await backend.export(runID: run.runID, repoPath: exportRepoPath, version: exportVersion)
        } catch {
            errorMessage = error.localizedDescription
        }
        isExporting = false
    }

    func suiteHTML() -> String? {
        guard let run = displayedRun else { return nil }
        return EvalReportRenderer.suiteHTML(run, previous: comparison?.previous)
    }

    private func startPolling(_ runID: String) {
        polling?.cancel()
        polling = Task { [weak self] in
            await self?.poll(runID)
        }
    }

    func poll(_ runID: String) async {
        while !Task.isCancelled {
            if await refresh(runID) { return }
            try? await Task.sleep(for: pollInterval)
        }
    }

    func receive(_ progress: EvalProgress) {
        guard activeRunID == progress.runID else { return }
        Task { _ = await refresh(progress.runID) }
    }

    private func refresh(_ runID: String) async -> Bool {
        do {
            let run = try await backend.results(runID)
            guard activeRunID == runID else { return true }
            liveRun = run
            if run.state != .running {
                await finish(run)
                return true
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        return false
    }

    private func finish(_ run: EvalSuiteRun) async {
        phase = .idle
        liveRun = nil
        viewedRunID = run.runID
        await loadHistory()
        if !history.contains(where: { $0.runID == run.runID }) { history.insert(run, at: 0) }
    }
}
#endif
