import SaturnCore
import Foundation
import Observation

enum DiffLayout: String, CaseIterable, Identifiable {
    case unified
    case split

    var id: Self { self }

    var title: String {
        switch self {
        case .unified: "Unified"
        case .split: "Split"
        }
    }
}

@MainActor
@Observable
final class EntrySelectionBox {
    var selection: LineSelection?
}

@MainActor
final class CachedDiffRows {
    let unified: [UnifiedRow]
    let unplacedPins: [Pin]
    let totalLines: Int
    private var cachedSplit: [SplitRow]?

    var split: [SplitRow] {
        if let cachedSplit { return cachedSplit }
        let built = Self.pairUp(unified)
        cachedSplit = built
        return built
    }

    init(diff: FileDiff, pins: [Pin], lineLimit: Int?) {
        var placed = Set<Int64>()
        var unified: [UnifiedRow] = []
        var shownLines = 0
        var total = 0
        var nextID = 0
        func append(_ content: UnifiedRow.Content) {
            unified.append(UnifiedRow(id: nextID, content: content))
            nextID += 1
        }
        for hunk in diff.hunks {
            total += hunk.lines.count
            guard lineLimit.map({ shownLines < $0 }) ?? true else { continue }
            append(.hunk(hunk.header))
            let anchors = Self.anchors(for: pins, in: hunk)
            for line in hunk.lines {
                guard lineLimit.map({ shownLines < $0 }) ?? true else { break }
                shownLines += 1
                append(.line(line, pinned: !pins.isEmpty && pins.contains { $0.covers(line) }))
                for pin in anchors[Self.key(line)] ?? [] {
                    guard let id = pin.id, placed.insert(id).inserted else { continue }
                    append(.pin(pin))
                }
            }
        }
        self.unified = unified
        self.unplacedPins = pins.filter { pin in pin.id.map { !placed.contains($0) } ?? true }
        self.totalLines = total
    }

    init(rows: DiffRows) {
        self.unified = rows.unified
        self.cachedSplit = rows.split
        self.unplacedPins = rows.unplacedPins
        self.totalLines = rows.totalLines
    }

    private static func key(_ line: PatchLine) -> String {
        "\(line.oldLine ?? -1):\(line.newLine ?? -1)"
    }

    private static func anchors(for pins: [Pin], in hunk: PatchHunk) -> [String: [Pin]] {
        guard !pins.isEmpty else { return [:] }
        var result: [String: [Pin]] = [:]
        for pin in pins {
            guard let anchor = hunk.lines.last(where: pin.covers) else { continue }
            result[key(anchor), default: []].append(pin)
        }
        return result
    }

    private static func pairUp(_ rows: [UnifiedRow]) -> [SplitRow] {
        var result: [SplitRow] = []
        result.reserveCapacity(rows.count)
        var index = 0
        func append(_ content: SplitRow.Content) {
            result.append(SplitRow(id: result.count, content: content))
        }
        while index < rows.count {
            switch rows[index].content {
            case .hunk(let header):
                append(.hunk(header))
                index += 1
            case .pin(let pin):
                append(.pin(pin))
                index += 1
            case .line(let line, let pinned) where line.kind == .context:
                append(.pair(left: SplitSide(line: line, pinned: pinned), right: SplitSide(line: line, pinned: pinned)))
                index += 1
            case .line:
                var removed: [SplitSide] = []
                var added: [SplitSide] = []
                while index < rows.count, case .line(let line, let pinned) = rows[index].content, line.kind == .removed {
                    removed.append(SplitSide(line: line, pinned: pinned))
                    index += 1
                }
                while index < rows.count, case .line(let line, let pinned) = rows[index].content, line.kind == .added {
                    added.append(SplitSide(line: line, pinned: pinned))
                    index += 1
                }
                for offset in 0..<max(removed.count, added.count) {
                    append(.pair(left: removed[safe: offset], right: added[safe: offset]))
                }
            }
        }
        return result
    }
}

@MainActor
@Observable
final class ChangesStore {
    var selectedRunID: Int64?
    var agentFilter: Int64? {
        didSet { if !isBatchUpdating && agentFilter != oldValue { recomputeVisiblePaths() } }
    }
    var layout: DiffLayout = .unified {
        didSet { if layout != oldValue { clearLineSelection() } }
    }
    private(set) var lineSelection: LineSelection?
    private(set) var changeSet: RunChangeSet?
    private(set) var loadedRunID: Int64?
    private(set) var isLoading = false
    var pins: [Pin] = [] {
        didSet { if !isBatchUpdating { recomputePinDerivedState() } }
    }
    var policy = ReviewPolicy() {
        didSet {
            if !isBatchUpdating && policy != oldValue {
                recomputePathsAndTiers()
                recomputePinDerivedState()
            }
        }
    }
    var labels: [String] = [] {
        didSet { if !isBatchUpdating && labels != oldValue { recomputePathsAndTiers() } }
    }
    var evidence: [Evidence] = []
    var gates: GateReport?
    var viewed: Set<String> = []
    var collapsed: Set<String> = []
    var expandedGenerated: Set<String> = []
    var fullyShown: Set<String> = []

    private(set) var allPaths: [ChangedPath] = []
    private(set) var visiblePaths: [ChangedPath] = []
    private(set) var reviewPins: [Pin] = []
    private(set) var openPins: [Pin] = []
    private(set) var changeRequests: [Pin] = []
    private(set) var pinsOutsideChanges: [Pin] = []
    private(set) var runAgents: [Agent] = []
    private(set) var runAgentsByID: [Int64: Agent] = [:]
    private(set) var runReviews: RunReviews = .empty

    private(set) var tiersByPath: [String: RiskTier] = [:]
    private(set) var pinsByPath: [String: [Pin]] = [:]
    @ObservationIgnored private var selectionBoxes: [String: EntrySelectionBox] = [:]
    @ObservationIgnored private var diffRowsCache: [DiffRowsKey: CachedDiffRows] = [:]
    @ObservationIgnored private var isBatchUpdating = false

    private struct DiffRowsKey: Hashable {
        let entryID: String
        let pins: [Pin]
        let lineLimit: Int?
    }

    func select(_ run: Run, replacing current: Run) {
        guard run.id != current.id else { return }
        select(runID: run.id)
    }

    func select(runID: Int64?) {
        isBatchUpdating = true
        selectedRunID = runID
        agentFilter = nil
        changeSet = nil
        loadedRunID = nil
        pins = []
        viewed = []
        collapsed = []
        expandedGenerated = []
        fullyShown = []
        runAgents = []
        runAgentsByID = [:]
        runReviews = .empty
        diffRowsCache.removeAll(keepingCapacity: true)
        isBatchUpdating = false
        clearLineSelection()
        selectionBoxes.removeAll(keepingCapacity: true)
        recomputePathsAndTiers()
        recomputePinDerivedState()
    }

    func selectionBox(for entryID: String) -> EntrySelectionBox {
        if let box = selectionBoxes[entryID] { return box }
        let box = EntrySelectionBox()
        if lineSelection?.entryID == entryID { box.selection = lineSelection }
        selectionBoxes[entryID] = box
        return box
    }

    func selectLine(_ target: LineTarget, in entryID: String, extending: Bool) {
        let previousEntryID = lineSelection?.entryID
        let next = LineSelection.next(after: lineSelection, clicking: target, in: entryID, extending: extending)
        lineSelection = next
        if let previousEntryID, previousEntryID != entryID {
            selectionBoxes[previousEntryID]?.selection = nil
        }
        selectionBox(for: entryID).selection = next
    }

    func clearLineSelection() {
        if let previousEntryID = lineSelection?.entryID {
            selectionBoxes[previousEntryID]?.selection = nil
        }
        lineSelection = nil
    }

    func lineSelection(for entryID: String) -> LineSelection? {
        lineSelection?.entryID == entryID ? lineSelection : nil
    }

    func selectedRun(from runs: [Run]) -> Run? {
        runs.first { $0.id == selectedRunID } ?? runs.first
    }

    func load(_ run: Run, in project: Project, workspace: DaemonWorkspace) async {
        isLoading = true
        defer { isLoading = false }
        let initialAgents = workspace.agents(inRun: run)
        let initialReviews = workspace.reviews(for: run)
        runAgents = initialAgents
        runAgentsByID = Dictionary(initialAgents.compactMap { agent in agent.id.map { ($0, agent) } }, uniquingKeysWith: { first, _ in first })
        runReviews = initialReviews

        let loaded = await workspace.loadChanges(for: run, in: project)
        guard selectedRunID == run.id || selectedRunID == nil else { return }

        let freshAgents = workspace.agents(inRun: run)
        let freshReviews = workspace.reviews(for: run)
        let loadedPaths = loaded?.paths ?? []
        let loadedViewed = workspace.viewedPaths(in: run, current: loadedPaths)
        let loadedPolicy = workspace.config(for: project).review
        let loadedLabels = (try? workspace.database.task(id: run.taskId))??.labels ?? []
        let loadedEvidence: [Evidence]
        let loadedGates: GateReport?
        if let id = run.id {
            loadedEvidence = (try? workspace.database.evidence(runId: id)) ?? []
            loadedGates = workspace.latestGateReport(in: run)
        } else {
            loadedEvidence = evidence
            loadedGates = gates
        }

        isBatchUpdating = true
        changeSet = loaded
        loadedRunID = run.id
        viewed = loadedViewed
        policy = loadedPolicy
        labels = loadedLabels
        evidence = loadedEvidence
        gates = loadedGates
        runAgents = freshAgents
        runAgentsByID = Dictionary(freshAgents.compactMap { agent in agent.id.map { ($0, agent) } }, uniquingKeysWith: { first, _ in first })
        runReviews = freshReviews
        diffRowsCache.removeAll(keepingCapacity: true)
        isBatchUpdating = false

        recomputePathsAndTiers()
        recomputePinDerivedState()
        pruneStaleLineSelection()
        for path in allPaths where tier(of: path.path) == .low && !viewed.contains(path.path) {
            collapsed.insert(path.path)
        }
    }

    func apply(changeSet: RunChangeSet?, policy: ReviewPolicy? = nil, labels: [String]? = nil, pins: [Pin]? = nil) {
        isBatchUpdating = true
        self.changeSet = changeSet
        if let policy { self.policy = policy }
        if let labels { self.labels = labels }
        if let pins { self.pins = pins }
        diffRowsCache.removeAll(keepingCapacity: true)
        isBatchUpdating = false
        recomputePathsAndTiers()
        recomputePinDerivedState()
        pruneStaleLineSelection()
    }

    private func pruneStaleLineSelection() {
        guard let activeEntryID = lineSelection?.entryID else { return }
        let stillExists = allPaths.contains { path in
            path.diffs.contains { $0.id == activeEntryID }
        }
        if !stillExists { clearLineSelection() }
    }

    func diffRows(for entry: BranchFileDiff, pins: [Pin], lineLimit: Int?) -> CachedDiffRows {
        let key = DiffRowsKey(entryID: entry.id, pins: pins, lineLimit: lineLimit)
        if let cached = diffRowsCache[key] { return cached }
        let built = CachedDiffRows(diff: entry.diff, pins: pins, lineLimit: lineLimit)
        diffRowsCache[key] = built
        return built
    }

    private func recomputePathsAndTiers() {
        let rawPaths = changeSet?.paths ?? []
        var computedTiers: [String: RiskTier] = [:]
        computedTiers.reserveCapacity(rawPaths.count)
        for path in rawPaths {
            computedTiers[path.path] = policy.riskTiers.tier(of: path.path, labels: labels)
        }
        tiersByPath = computedTiers
        allPaths = rawPaths.sorted { lhs, rhs in
            let left = computedTiers[lhs.path] ?? .standard
            let right = computedTiers[rhs.path] ?? .standard
            return left == right ? lhs.path < rhs.path : left < right
        }
        recomputeVisiblePaths()
    }

    private func recomputeVisiblePaths() {
        guard let agentFilter else {
            visiblePaths = allPaths
            return
        }
        visiblePaths = allPaths.compactMap { path in
            let diffs = path.diffs.filter { $0.agentId == agentFilter }
            guard !diffs.isEmpty else { return nil }
            var filtered = path
            filtered.diffs = diffs
            return filtered
        }
    }

    private func recomputePinDerivedState() {
        let visible = pins.filter { $0.byUser || !policy.reviewer.hides(confidence: $0.confidence, category: $0.category) }
        reviewPins = visible
        openPins = visible.filter { $0.status == .open }
        changeRequests = visible.filter { $0.status == .changeRequested }

        var byPath: [String: [Pin]] = [:]
        var outside: [Pin] = []
        let pathStrings = allPaths.map(\.path)
        let exactSet = Set(pathStrings)
        for pin in visible {
            let file = pin.file.hasPrefix("./") ? String(pin.file.dropFirst(2)) : pin.file
            var matched = false
            if exactSet.contains(file) {
                byPath[file, default: []].append(pin)
                matched = true
            }
            let suffix = "/" + file
            for path in pathStrings where path != file && path.hasSuffix(suffix) {
                byPath[path, default: []].append(pin)
                matched = true
            }
            if !matched {
                outside.append(pin)
            }
        }
        if pinsByPath != byPath {
            diffRowsCache.removeAll(keepingCapacity: true)
        }
        pinsByPath = byPath
        pinsOutsideChanges = outside
    }

    func tier(of path: String) -> RiskTier {
        tiersByPath[path] ?? policy.riskTiers.tier(of: path, labels: labels)
    }

    var unviewedCoreFiles: [ChangedPath] {
        allPaths.filter { tier(of: $0.path) == .core && !viewed.contains($0.path) }
    }

    var codingAgents: [Agent] { changeSet?.branches.map(\.agent) ?? [] }

    func pins(for path: ChangedPath) -> [Pin] {
        pinsByPath[path.path] ?? []
    }

    static func pin(_ pin: Pin, belongsTo path: String) -> Bool {
        let file = pin.file.hasPrefix("./") ? String(pin.file.dropFirst(2)) : pin.file
        return file == path || path.hasSuffix("/" + file)
    }

    func isExpanded(_ path: ChangedPath) -> Bool {
        if path.isGenerated && !expandedGenerated.contains(path.path) { return false }
        return !viewed.contains(path.path) && !collapsed.contains(path.path)
    }

    func toggleExpanded(_ path: ChangedPath) {
        if isExpanded(path) {
            collapsed.insert(path.path)
            expandedGenerated.remove(path.path)
        } else {
            collapsed.remove(path.path)
            viewed.remove(path.path)
            if path.isGenerated { expandedGenerated.insert(path.path) }
        }
    }

    func reveal(_ path: String) {
        collapsed.remove(path)
        if allPaths.first(where: { $0.path == path })?.isGenerated == true { expandedGenerated.insert(path) }
    }
}
