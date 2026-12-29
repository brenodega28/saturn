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

struct BackgroundJobEnding: Sendable, Hashable {
    var status: String?
    var summary: String?
    var outputFile: String?

    static func parse(line: String) -> (id: String, ending: BackgroundJobEnding)? {
        guard line.contains("task_notification"), let json = JSONValue.parse(line),
              json["subtype"]?.string == "task_notification",
              let id = json["task_id"]?.string, !id.isEmpty else { return nil }
        return (id, BackgroundJobEnding(
            status: json["status"]?.string,
            summary: json["summary"]?.string,
            outputFile: json["output_file"]?.string
        ))
    }

    func outputTail(maxBytes: Int = 1_500, maxLines: Int = 15) -> String? {
        guard let outputFile, let handle = FileHandle(forReadingAtPath: outputFile) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        let lines = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
        let tail = lines.suffix(maxLines).joined(separator: "\n")
        return tail.isEmpty ? nil : tail
    }
}

struct BackgroundWait {
    let source: AgentProcessHandle
    let jobs: [LiveBackgroundJob]
    var endings: [String: BackgroundJobEnding] = [:]
    var resumeMessage: String?
    var cap: Task<Void, Never>?

    func finishedMessage() -> String {
        """
        Saturn (not the user): your turn ended while background work was still running, so Saturn kept your session open until it finished.

        \(jobs.map(line(for:)).joined(separator: "\n"))

        Carry on with your task. Next time, wait for long commands in the foreground with Bash (timeout up to 10 minutes), or an until-loop for longer waits, instead of ending your turn.
        """
    }

    func unfinishedMessage(stillRunning: Set<String>, lead: String) -> String {
        let running = jobs.filter { stillRunning.contains($0.id) }
        let finished = jobs.filter { !stillRunning.contains($0.id) }
        var parts = [
            "Saturn (not the user): your turn ended while background work was still running. \(lead)",
            running.map { "- \(Self.name(of: $0)): still running" }.joined(separator: "\n"),
        ]
        if !finished.isEmpty {
            parts.append("Finished before that:\n" + finished.map(line(for:)).joined(separator: "\n"))
        }
        parts.append("Run what you still need in the foreground with Bash (timeout up to 10 minutes), or an until-loop for longer waits, then finish your task.")
        return parts.joined(separator: "\n\n")
    }

    private func line(for job: LiveBackgroundJob) -> String {
        guard let ending = endings[job.id] else { return "- \(Self.name(of: job)): ended" }
        var text = "- \(Self.name(of: job)): \(ending.status ?? "ended")"
        if let summary = ending.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            text += " — \(summary)"
        }
        if let tail = ending.outputTail() {
            text += "\n  Last output:\n```\n\(tail)\n```"
        }
        return text
    }

    static func name(of job: LiveBackgroundJob) -> String {
        guard let command = job.command, command != job.title else { return "“\(job.title)”" }
        return "“\(job.title)” (`\(command)`)"
    }

    static func describe(_ duration: Duration) -> String {
        let seconds = Int(duration.components.seconds)
        return seconds >= 60 ? "\(seconds / 60) min" : "\(seconds) s"
    }
}
