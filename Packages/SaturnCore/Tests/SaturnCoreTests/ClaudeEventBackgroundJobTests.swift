import Foundation
import Testing
@testable import SaturnCore

@Suite struct ClaudeEventBackgroundJobTests {
    enum Real {
        static let bashToolUse = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_019uNm7NZUoHs96hpDHcGkmm","name":"Bash","input":{"command":"sleep 30","description":"Sleep thirty","run_in_background":true},"caller":{"type":"direct"}}]},"parent_tool_use_id":null}"#
        static let bashTaskStarted = #"{"type":"system","subtype":"task_started","task_id":"bc69qma8c","run_id":"0my81l8c6-c2b84bad","tool_use_id":"toolu_019uNm7NZUoHs96hpDHcGkmm","description":"Sleep thirty","is_backgrounded":true,"task_type":"local_bash","uuid":"10a7c0b9-5d6c-4c56-8221-b59158903124","session_id":"15dbe492-5e51-4d74-819e-5dcd3b632495","written_at":"2026-12-29T01:43:29.142Z"}"#
        static let bashToolResult = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_019uNm7NZUoHs96hpDHcGkmm","type":"tool_result","content":"Command running in background with ID: bc69qma8c. Output is being written to: /tmp/tasks/bc69qma8c.output. You will be notified when it completes. To check interim output, use Read on that file path.","is_error":false}]},"parent_tool_use_id":null,"tool_use_result":{"stdout":"","stderr":"","interrupted":false,"isImage":false,"noOutputExpected":false,"backgroundTaskId":"bc69qma8c","backgroundOutputPath":"/tmp/tasks/bc69qma8c.output"}}"#
        static let taskStop = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_01EJr1JSKQCauEXYqGTV8CZt","name":"TaskStop","input":{"task_id":"bc69qma8c"},"caller":{"type":"direct"}}]},"parent_tool_use_id":null}"#
        static let taskUpdatedKilled = #"{"type":"system","subtype":"task_updated","task_id":"bc69qma8c","run_id":"0my81l8c6-c2b84bad","patch":{"status":"killed","end_time":1798508611037},"uuid":"1dd76147-572b-4ed8-8e79-6c5542fe2d88","session_id":"15dbe492-5e51-4d74-819e-5dcd3b632495","written_at":"2026-12-29T01:43:31.037Z"}"#
        static let taskNotificationStopped = #"{"type":"system","subtype":"task_notification","task_id":"bc69qma8c","run_id":"0my81l8c6-c2b84bad","tool_use_id":"toolu_019uNm7NZUoHs96hpDHcGkmm","status":"stopped","output_file":"/tmp/tasks/bc69qma8c.output","summary":"Sleep thirty","duration_ms":1895,"uuid":"ae6fde80-0705-44e8-8b27-f145fdf65960","session_id":"15dbe492-5e51-4d74-819e-5dcd3b632495","written_at":"2026-12-29T01:43:31.037Z"}"#
        static let backgroundTasksChanged = #"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"bc69qma8c","run_id":"0my81l8c6-c2b84bad","task_type":"local_bash","description":"Sleep thirty","start_time":1798508609142}],"uuid":"5470804f-0d8d-416e-a116-01bfc3639206","session_id":"15dbe492-5e51-4d74-819e-5dcd3b632495","written_at":"2026-12-29T01:43:29.142Z"}"#
        static let monitorToolUse = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_011B2auJi5N9b9Mer1Ww6gXx","name":"Monitor","input":{"command":"for i in 1 2 3; do echo tick $i; sleep 1; done","description":"Tick three times","timeout_ms":20000},"caller":{"type":"direct"}}]},"parent_tool_use_id":null}"#
        static let monitorTaskStarted = #"{"type":"system","subtype":"task_started","task_id":"bwcb2815r","run_id":"0my81mijs-c66597f2","tool_use_id":"toolu_011B2auJi5N9b9Mer1Ww6gXx","description":"Tick three times","is_backgrounded":true,"task_type":"local_bash","uuid":"49cac2b4-9fd2-410f-98bc-555d16158948","session_id":"6747e669-d731-4f3c-89a3-0c4d55517045","written_at":"2026-12-29T01:44:29.032Z"}"#
        static let monitorToolResult = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_011B2auJi5N9b9Mer1Ww6gXx","type":"tool_result","content":"Monitor started (task bwcb2815r, expires in 20s unless the source ends first; you get one notice at expiry — re-arm if you still need the watch). You will be notified on each event. Keep working — do not poll or sleep. Events may arrive while you are waiting for the user — an event is not their reply."}]},"parent_tool_use_id":null}"#
    }

    static let startedAt = try! Date("2026-12-29T01:43:29.142Z", strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
    static let observedAt = Date(timeIntervalSince1970: 1_900_000_000)

    static func taskStarted(type: String?, command: String? = nil) -> String {
        var object: [String: JSONValue] = [
            "type": .string("system"), "subtype": .string("task_started"), "task_id": .string("t1"),
            "description": .string("Run it"), "written_at": .string("2026-12-29T01:43:29.142Z"),
        ]
        if let type { object["task_type"] = .string(type) }
        if let command { object["command"] = .string(command) }
        return JSONValue.object(object).compactJSON
    }

    static func tracked(_ lines: [String]) -> [LiveBackgroundJob] {
        var tracker = BackgroundJobs()
        for line in lines {
            for event in ClaudeEvent.parse(line: line) { tracker.observe(event, at: observedAt) }
        }
        return tracker.jobs
    }

    @Test func realTaskStartedBecomesAShellJob() throws {
        let events = ClaudeEvent.parse(line: Real.bashTaskStarted)
        let started = try #require(events.first)
        guard case .backgroundJobStarted(let job) = started else {
            Issue.record("Expected a started job, got \(events)")
            return
        }
        #expect(events.count == 1)
        #expect(job.id == "bc69qma8c")
        #expect(job.kind == .shell)
        #expect(job.title == "Sleep thirty")
        #expect(job.command == nil)
        #expect(abs(job.startedAt.timeIntervalSince1970 - 1_798_508_609.142) < 0.001)
    }

    @Test(arguments: [
        ("local_bash", LiveBackgroundJob.Kind.shell),
        ("local_agent", .agent),
        ("monitor", .monitor),
        ("remote_agent", .other),
        ("", .other),
    ])
    func taskTypeMapsToKind(taskType: String, kind: LiveBackgroundJob.Kind) {
        #expect(ClaudeEvent.parse(line: Self.taskStarted(type: taskType)) == [.backgroundJobStarted(LiveBackgroundJob(
            id: "t1", kind: kind, title: "Run it", command: nil, startedAt: Self.startedAt
        ))])
    }

    @Test func aTaskWithNoTypeIsOtherAndKeepsItsCommand() throws {
        let events = ClaudeEvent.parse(line: Self.taskStarted(type: nil, command: "npm run dev"))
        guard case .backgroundJobStarted(let job)? = events.first else {
            Issue.record("Expected a started job, got \(events)")
            return
        }
        #expect(job.kind == .other)
        #expect(job.command == "npm run dev")
    }

    @Test func realTaskNotificationEndsTheJob() {
        #expect(ClaudeEvent.parse(line: Real.taskNotificationStopped) == [.backgroundJobEnded(id: "bc69qma8c")])
    }

    @Test(arguments: ["completed", "failed", "killed", "stopped", "cancelled"])
    func everyFinalNotificationStatusEndsTheJob(status: String) {
        let line = #"{"type":"system","subtype":"task_notification","task_id":"t1","status":"\#(status)"}"#
        #expect(ClaudeEvent.parse(line: line) == [.backgroundJobEnded(id: "t1")])
    }

    @Test func aRunningNotificationKeepsTheJob() {
        let line = #"{"type":"system","subtype":"task_notification","task_id":"t1","status":"running"}"#
        #expect(ClaudeEvent.parse(line: line).isEmpty)
    }

    @Test func realTaskUpdatedToKilledEndsTheJob() {
        #expect(ClaudeEvent.parse(line: Real.taskUpdatedKilled) == [.backgroundJobEnded(id: "bc69qma8c")])
    }

    @Test func otherSystemTaskLinesAreIgnored() {
        #expect(ClaudeEvent.parse(line: Real.backgroundTasksChanged).isEmpty)
    }

    @Test func realTaskStopEndsTheJobItNames() {
        let events = ClaudeEvent.parse(line: Real.taskStop)
        #expect(events.count == 2)
        #expect(events.last == .backgroundJobEnded(id: "bc69qma8c"))
        guard case .toolCall(let call)? = events.first else {
            Issue.record("Expected the TaskStop call first, got \(events)")
            return
        }
        #expect(call.name == "TaskStop")
    }

    @Test(arguments: ["shell_id", "shellId", "bash_id"])
    func killShellEndsTheJobItNames(key: String) {
        let line = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"k1","name":"KillShell","input":{"\#(key)":"sh7"}}]}}"#
        #expect(ClaudeEvent.parse(line: line).last == .backgroundJobEnded(id: "sh7"))
    }

    @Test func jobLinesAreNotLoggedToTheTranscript() {
        for line in [Real.bashTaskStarted, Real.taskNotificationStopped, Real.taskUpdatedKilled] {
            let allPartial = ClaudeEvent.parse(line: line).allSatisfy(\.isPartial)
            #expect(allPartial)
        }
        let stopAllPartial = ClaudeEvent.parse(line: Real.taskStop).allSatisfy(\.isPartial)
        #expect(!stopAllPartial)
    }

    @Test func aBackgroundBashResultStartsAJobWithoutTaskStarted() {
        #expect(Self.tracked([Real.bashToolUse, Real.bashToolResult]) == [LiveBackgroundJob(
            id: "bc69qma8c", kind: .shell, title: "Sleep thirty", command: "sleep 30", startedAt: Self.observedAt
        )])
    }

    @Test func aMonitorResultStartsAMonitorJobWithoutTaskStarted() {
        #expect(Self.tracked([Real.monitorToolUse, Real.monitorToolResult]) == [LiveBackgroundJob(
            id: "bwcb2815r", kind: .monitor, title: "Tick three times",
            command: "for i in 1 2 3; do echo tick $i; sleep 1; done", startedAt: Self.observedAt
        )])
    }

    @Test func aBackgroundMonitorFlagIsAlsoAccepted() {
        let use = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"m1","name":"Monitor","input":{"command":"tail -f log","run_in_background":true}}]}}"#
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"m1","content":"Command running in background with ID: mon1."}]}}"#
        #expect(Self.tracked([use, result]).map(\.kind) == [.monitor])
        #expect(Self.tracked([use, result]).map(\.title) == ["tail -f log"])
    }

    @Test func aForegroundBashResultStartsNoJob() {
        let use = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"f1","name":"Bash","input":{"command":"ls"}}]}}"#
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"f1","content":"Command running in background with ID: nope."}]}}"#
        #expect(Self.tracked([use, result]).isEmpty)
    }

    @Test func aFailedBackgroundBashStartsNoJob() {
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_019uNm7NZUoHs96hpDHcGkmm","content":"Command running in background with ID: x1.","is_error":true}]}}"#
        #expect(Self.tracked([Real.bashToolUse, result]).isEmpty)
    }

    @Test func taskStartedAndItsFallbackMakeOneJob() {
        #expect(Self.tracked([Real.bashToolUse, Real.bashTaskStarted, Real.bashToolResult]) == [LiveBackgroundJob(
            id: "bc69qma8c", kind: .shell, title: "Sleep thirty", command: "sleep 30", startedAt: Self.startedAt
        )])
    }

    @Test func aRealMonitorIsTrackedAsAMonitorDespiteItsBashTaskType() {
        let jobs = Self.tracked([Real.monitorToolUse, Real.monitorTaskStarted, Real.monitorToolResult])
        #expect(jobs.map(\.id) == ["bwcb2815r"])
        #expect(jobs.map(\.kind) == [.monitor])
    }

    @Test func repeatedStartsDoNotDuplicate() {
        #expect(Self.tracked([Real.bashTaskStarted, Real.bashTaskStarted, Real.backgroundTasksChanged]).count == 1)
    }

    @Test func theRealStopSequenceLeavesNoJobs() {
        let lines = [
            Real.bashToolUse, Real.backgroundTasksChanged, Real.bashTaskStarted, Real.bashToolResult,
            Real.taskStop, Real.taskUpdatedKilled, Real.taskNotificationStopped,
        ]
        #expect(Self.tracked(Array(lines.prefix(4))).count == 1)
        #expect(Self.tracked(lines).isEmpty)
    }

    @Test func killShellRemovesTheJob() {
        let kill = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"k1","name":"KillShell","input":{"shell_id":"bc69qma8c"}}]}}"#
        #expect(Self.tracked([Real.bashTaskStarted, kill]).isEmpty)
    }

    @Test func aJobThatEndedBeforeItsResultStaysEnded() {
        #expect(Self.tracked([Real.bashToolUse, Real.bashTaskStarted, Real.taskNotificationStopped, Real.bashToolResult]).isEmpty)
    }

    @Test func jobsKeepTheOrderTheyStarted() {
        let jobs = Self.tracked([Real.monitorTaskStarted, Real.bashTaskStarted])
        #expect(jobs.map(\.id) == ["bwcb2815r", "bc69qma8c"])
    }

    @Test func removeAllForgetsEveryJob() {
        var tracker = BackgroundJobs()
        for event in ClaudeEvent.parse(line: Real.bashTaskStarted) { tracker.observe(event) }
        tracker.removeAll()
        #expect(tracker.jobs.isEmpty)
    }
}
