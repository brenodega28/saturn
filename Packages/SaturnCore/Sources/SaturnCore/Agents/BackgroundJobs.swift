import Foundation

extension LiveBackgroundJob.Kind {
    init(taskType: String?) {
        switch taskType {
        case "local_bash": self = .shell
        case "local_agent": self = .agent
        case "monitor": self = .monitor
        default: self = .other
        }
    }
}

extension ClaudeEvent {
    private static let unfinishedTaskStatuses: Set<String> = ["running", "pending", "in_progress", "started"]

    static func backgroundJobEvent(_ json: JSONValue, now: Date = .now) -> ClaudeEvent? {
        guard let taskID = json["task_id"]?.string, !taskID.isEmpty else { return nil }
        switch json["subtype"]?.string {
        case "task_started":
            let command = json["command"]?.string
            return .backgroundJobStarted(LiveBackgroundJob(
                id: taskID,
                kind: LiveBackgroundJob.Kind(taskType: json["task_type"]?.string),
                title: json["description"]?.string ?? command ?? taskID,
                command: command,
                startedAt: json["written_at"]?.string.flatMap(Self.writtenAt) ?? now
            ))
        case "task_notification":
            return endsTask(status: json["status"]?.string) ? .backgroundJobEnded(id: taskID) : nil
        case "task_updated":
            guard let status = json["patch"]?["status"]?.string else { return nil }
            return endsTask(status: status) ? .backgroundJobEnded(id: taskID) : nil
        default:
            return nil
        }
    }

    private static func endsTask(status: String?) -> Bool {
        guard let status else { return true }
        return !unfinishedTaskStatuses.contains(status)
    }

    private static func writtenAt(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}

enum BackgroundJobCall {
    private static let stopTools: Set<String> = ["TaskStop", "KillShell", "KillBash"]
    private static let stopIDKeys = ["task_id", "shell_id", "shellId", "bash_id", "bashId", "taskId"]

    static func stoppedJobID(by call: ToolCall) -> String? {
        guard stopTools.contains(call.name) else { return nil }
        return stopIDKeys.lazy.compactMap { call.input[$0]?.string }.first { !$0.isEmpty }
    }

    static func runsInBackground(_ call: ToolCall) -> Bool {
        switch call.name {
        case "Bash": call.input["run_in_background"]?.bool == true
        case "Monitor": true
        default: false
        }
    }

    static func job(startedBy call: ToolCall, result: ToolResult, at date: Date) -> LiveBackgroundJob? {
        guard runsInBackground(call), !result.isError, let id = backgroundID(in: result.content) else { return nil }
        let command = call.input["command"]?.string
        let description = call.input["description"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        return LiveBackgroundJob(
            id: id,
            kind: call.name == "Monitor" ? .monitor : .shell,
            title: description ?? command ?? call.name,
            command: command,
            startedAt: date
        )
    }

    private static func backgroundID(in content: String) -> String? {
        if let match = content.firstMatch(of: /with ID: ([A-Za-z0-9_\-]+)/) { return String(match.1) }
        if let match = content.firstMatch(of: /\(task ([A-Za-z0-9_\-]+)/) { return String(match.1) }
        return nil
    }
}

struct BackgroundJobs: Sendable, Hashable {
    private(set) var jobs: [LiveBackgroundJob] = []
    private var backgroundCalls: [String: ToolCall] = [:]
    private var endedIDs: Set<String> = []

    mutating func observe(_ event: ClaudeEvent, at date: Date = .now) {
        switch event {
        case .backgroundJobStarted(let job):
            start(job)
        case .backgroundJobEnded(let id):
            end(id)
        case .toolCall(let call) where BackgroundJobCall.runsInBackground(call):
            backgroundCalls[call.id] = call
        case .toolResult(let result):
            guard let call = backgroundCalls.removeValue(forKey: result.toolUseID),
                  let job = BackgroundJobCall.job(startedBy: call, result: result, at: date) else { return }
            start(job)
        default:
            break
        }
    }

    mutating func removeAll() {
        self = BackgroundJobs()
    }

    private mutating func start(_ job: LiveBackgroundJob) {
        guard !endedIDs.contains(job.id) else { return }
        guard let index = jobs.firstIndex(where: { $0.id == job.id }) else {
            jobs.append(job)
            return
        }
        jobs[index].command = jobs[index].command ?? job.command
        if job.kind == .monitor { jobs[index].kind = .monitor }
    }

    private mutating func end(_ id: String) {
        endedIDs.insert(id)
        jobs.removeAll { $0.id == id }
    }
}
