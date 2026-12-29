import SaturnCore

enum MajorTaskRollup {
    static func combinedStatus(of statuses: [ChatStatus]) -> ChatStatus? {
        let order: [ChatStatus] = [.waitingOnYou, .failed, .running, .incoming, .done]
        return order.first(where: statuses.contains)
    }

    static func isMerged(status: ChatStatus, stage: ChatStage) -> Bool {
        status == .done || stage == .done
    }

    static func mergedCount(of tasks: [ChatSummary]) -> Int {
        tasks.count { isMerged(status: $0.chat.status, stage: $0.stage) }
    }

    static func combinedStatus(of tasks: [ChatSummary]) -> ChatStatus? {
        combinedStatus(of: tasks.map(\.chat.status))
    }

    static func totalCost(major: Double, tasks: [Double]) -> Double {
        tasks.reduce(major, +)
    }

    static func title(of status: ChatStatus) -> String {
        switch status {
        case .waitingOnYou: "Needs you"
        case .failed: "Failed"
        case .running: "Running"
        case .incoming: "Not started"
        case .done: "Done"
        case .dismissed: "Dismissed"
        }
    }

    static func stage(of status: ChatStatus) -> ChatStage {
        switch status {
        case .waitingOnYou: .needsYou
        case .failed: .stuck
        case .running: .building
        case .incoming: .idle
        case .done: .done
        case .dismissed: .dropped
        }
    }
}

struct MajorTaskGroup: Identifiable {
    let major: ChatSummary
    let tasks: [ChatSummary]

    var id: String { major.id }
    var status: ChatStatus? { MajorTaskRollup.combinedStatus(of: tasks) }
    var mergedCount: Int { MajorTaskRollup.mergedCount(of: tasks) }
    var costUSD: Double { MajorTaskRollup.totalCost(major: major.costUSD, tasks: tasks.map(\.costUSD)) }
    var progressLabel: String { "\(mergedCount) of \(tasks.count) merged" }
}

struct MajorTaskGroups {
    private let tasksByMajor: [String: [ChatSummary]]

    init(open: [ChatSummary], closed: [ChatSummary]) {
        let majors = Set(open.filter(\.chat.isMajorTask).map(\.id))
        var byMajor: [String: [ChatSummary]] = [:]
        for summary in open + closed {
            guard let key = Self.majorKey(of: summary), majors.contains(key) else { continue }
            byMajor[key, default: []].append(summary)
        }
        tasksByMajor = byMajor.mapValues { $0.sorted { ($0.chat.id ?? 0) < ($1.chat.id ?? 0) } }
    }

    func group(for summary: ChatSummary) -> MajorTaskGroup? {
        guard summary.chat.isMajorTask, let tasks = tasksByMajor[summary.id], !tasks.isEmpty else { return nil }
        return MajorTaskGroup(major: summary, tasks: tasks)
    }

    func topLevel(_ summaries: [ChatSummary]) -> [ChatSummary] {
        summaries.filter { summary in
            guard let key = Self.majorKey(of: summary) else { return true }
            return tasksByMajor[key] == nil
        }
    }

    private static func majorKey(of summary: ChatSummary) -> String? {
        summary.chat.majorTaskId.map { "\(summary.daemon.uuidString)-\($0)" }
    }
}
