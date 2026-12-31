import Foundation
import Testing
@testable import SaturnCore

struct ActivityClassifierTests {
    func tool(_ name: String, _ input: [String: JSONValue] = [:], error: Bool = false) -> ToolActivity {
        ToolActivity(id: UUID().uuidString, name: name, input: .object(input), result: "ok", isError: error, startedAt: .now)
    }

    func bash(_ command: String) -> [ActivityAction] {
        ActivityClassifier.actions(for: tool("Bash", ["command": .string(command)]))
    }

    @Test(arguments: ["Edit", "Write", "MultiEdit", "NotebookEdit"])
    func editToolsEditFiles(name: String) {
        #expect(ActivityClassifier.action(for: tool(name, ["file_path": .string("/r/a.swift")])) == .edited(files: ["/r/a.swift"]))
    }

    @Test(arguments: ["shot.png", "shot.JPG", "a.jpeg", "b.gif", "c.heic"])
    func readingAnImageChecksAScreenshot(file: String) {
        #expect(ActivityClassifier.action(for: tool("Read", ["file_path": .string("/tmp/\(file)")])) == .checkedScreenshots(count: 1))
    }

    @Test func readingOtherFilesReadsThem() {
        #expect(ActivityClassifier.action(for: tool("Read", ["file_path": .string("/r/a.swift")])) == .read(files: ["/r/a.swift"]))
    }

    @Test(arguments: [
        "swift test --package-path Packages/SaturnCore", "cd web && npm test", "npx vitest run", "xcodebuild -scheme Saturn test",
        "pytest -q", "go test ./...", "cargo test", "npm run test",
    ])
    func unitTestCommandsRunTests(command: String) {
        #expect(bash(command) == [.ranTests])
    }

    @Test(arguments: ["npx playwright test", "npx cypress run", "npm run test:e2e", "xcodebuild test -only-testing:SaturnUITests"])
    func e2eCommandsRunE2ETests(command: String) {
        #expect(bash(command) == [.ranE2ETests])
    }

    @Test func npmRunScreenshotsRunsE2ETestsAndTakesScreenshots() {
        #expect(bash("cd web && npm run screenshots") == [.ranE2ETests, .tookScreenshots(count: 0)])
    }

    @Test func screencaptureTakesAScreenshot() {
        #expect(bash("screencapture -x /tmp/a.png") == [.tookScreenshots(count: 1)])
    }

    @Test(arguments: ["xcodebuild -scheme Saturn build", "swift build", "npm run build", "xcodegen generate"])
    func buildCommandsBuildTheApp(command: String) {
        #expect(bash(command) == [.builtApp])
    }

    @Test func chainedCommandsCountEveryRecognisedPart() {
        #expect(bash("xcodegen generate && xcodebuild -scheme Saturn build") == [.builtApp])
        #expect(bash("cd web && npm test && npm run build") == [.ranTests, .builtApp])
    }

    @Test func otherShellCommandsAreCommands() {
        #expect(bash("git status") == [.ranCommands(count: 1)])
    }

    @Test(arguments: ["npx jest", "bundle exec rspec", "make test", "gradle test", "pnpm run test", "yarn test"])
    func additionalTestRunnersRunTests(command: String) {
        #expect(bash(command) == [.ranTests])
    }

    @Test(arguments: ["cargo build", "go build ./...", "yarn build", "pnpm run build"])
    func additionalBuildCommandsBuildTheApp(command: String) {
        #expect(bash(command) == [.builtApp])
    }

    @Test func multilineShellClassificationStaysFast() {
        let multiline = (0..<200).map { "echo line \($0)" }.joined(separator: "\n") + "\nswift test\n"
        let start = ContinuousClock.now
        for _ in 0..<20 {
            #expect(bash(multiline) == [.ranTests])
        }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func searchAndWebTools() {
        #expect(ActivityClassifier.action(for: tool("Grep")) == .searched(count: 1))
        #expect(ActivityClassifier.action(for: tool("Glob")) == .searched(count: 1))
        #expect(ActivityClassifier.action(for: tool("WebFetch")) == .fetchedWeb(count: 1))
        #expect(ActivityClassifier.action(for: tool("WebSearch")) == .fetchedWeb(count: 1))
    }

    @Test func unknownToolsFallBackToOther() {
        #expect(ActivityClassifier.action(for: tool("mcp__saturn__submit_result")) == .other(name: "submit result", count: 1))
        #expect(ActivityClassifier.action(for: tool("Agent")) == .other(name: "Agent", count: 1))
    }

    @Test func labelsArePlain() {
        #expect(ActivityAction.edited(files: ["a", "b", "c", "d"]).label == "Edited 4 files")
        #expect(ActivityAction.edited(files: ["a"]).label == "Edited 1 file")
        #expect(ActivityAction.ranTests.label == "Ran tests")
        #expect(ActivityAction.ranE2ETests.label == "Ran e2e tests")
        #expect(ActivityAction.builtApp.label == "Built the app")
        #expect(ActivityAction.tookScreenshots(count: 0).label == "Took screenshots")
        #expect(ActivityAction.tookScreenshots(count: 6).label == "Took 6 screenshots")
        #expect(ActivityAction.checkedScreenshots(count: 3).label == "Checked 3 screenshots")
        #expect(ActivityAction.read(files: ["a", "b"]).label == "Read 2 files")
        #expect(ActivityAction.searched(count: 1).label == "Searched once")
        #expect(ActivityAction.fetchedWeb(count: 2).label == "Browsed the web 2 times")
        #expect(ActivityAction.ranCommands(count: 5).label == "Ran 5 commands")
        #expect(ActivityAction.other(name: "Agent", count: 2).label == "Used Agent 2 times")
    }
}

struct TaskActivityTests {
    let base = Date(timeIntervalSince1970: 1_000_000)
    func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    func chat(_ kind: RequestKind = .task) -> Chat {
        Chat(id: 1, projectId: 1, title: "T", body: "", source: .chat, status: .running, kind: kind, createdAt: at(0), updatedAt: at(0))
    }

    func message(_ id: Int64, _ kind: ChatMessageKind, _ seconds: Double) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 1, kind: kind, text: "m", createdAt: at(seconds))
    }

    func tool(_ name: String, _ input: [String: JSONValue], at seconds: Double, error: Bool = false) -> ToolActivity {
        ToolActivity(
            id: "t\(seconds)", name: name, input: .object(input), result: "ok", isError: error,
            startedAt: at(seconds), finishedAt: at(seconds + 0.5)
        )
    }

    func edit(_ path: String, at seconds: Double) -> ToolActivity { tool("Edit", ["file_path": .string(path)], at: seconds) }
    func bash(_ command: String, at seconds: Double, error: Bool = false) -> ToolActivity {
        tool("Bash", ["command": .string(command)], at: seconds, error: error)
    }
    func read(_ path: String, at seconds: Double) -> ToolActivity { tool("Read", ["file_path": .string(path)], at: seconds) }

    func transcript(_ id: Int64, _ name: String, working: Bool = false, _ tools: [ToolActivity]) -> AgentTranscript {
        AgentTranscript(agentId: id, agentName: name, role: name.lowercased(), root: "/wt", isWorking: working, tools: tools)
    }

    @Test func aDeveloperStretchReadsInPlainWords() {
        let developer = transcript(2, "Developer", [
            edit("/wt/a.swift", at: 1), edit("/wt/b.swift", at: 2), edit("/wt/c.swift", at: 3), edit("/wt/a.swift", at: 4),
            edit("/wt/d.swift", at: 5), bash("swift test", at: 6), bash("xcodebuild -scheme Saturn build", at: 7),
        ])
        let lines = TaskActivity.lines(chat: chat(), messages: [message(1, .user, 0)], transcripts: [developer])
        #expect(lines.count == 1)
        #expect(lines[0].summary == "Edited 4 files · Ran tests · Built the app")
        #expect(lines[0].agentName == "Developer")
        #expect(lines[0].startedAt == at(1))
        #expect(lines[0].updatedAt == at(7.5))
    }

    @Test func aQAStretchShowsScreenshotsAndE2E() {
        let qa = transcript(3, "QA Tester", [
            bash("cd web && npm run screenshots", at: 1), read("/wt/s/1.png", at: 2), read("/wt/s/2.png", at: 3),
            read("/wt/s/3.png", at: 4), bash("ls web/screenshots", at: 5), bash("git status", at: 6),
        ])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [qa])[0]
        #expect(line.summary == "Ran e2e tests · Took screenshots · Checked 3 screenshots · Ran 2 commands")
    }

    @Test func toolsAreCutIntoStretchesAtChatMessages() {
        let developer = transcript(2, "Developer", [edit("/a", at: 1), edit("/b", at: 2), bash("swift test", at: 12), edit("/c", at: 22)])
        let owner = transcript(1, "Pilot", [read("/spec.md", at: 1.5), read("/plan.md", at: 13)])
        let messages = [message(1, .user, 0), message(2, .agent, 10), message(3, .permission, 11), message(4, .user, 20)]

        let lines = TaskActivity.lines(chat: chat(), messages: messages, transcripts: [developer, owner])

        #expect(lines.map(\.agentName) == ["Developer", "Pilot", "Developer", "Pilot", "Developer"])
        #expect(lines.map(\.summary) == ["Edited 2 files", "Read 1 file", "Ran tests", "Read 1 file", "Edited 1 file"])
        #expect(lines.map(\.id) == ["activity-2-1", "activity-1-1", "activity-2-2", "activity-1-2", "activity-2-3"])
    }

    @Test func onlyTheLatestStretchOfAWorkingAgentIsRunning() {
        let developer = transcript(2, "Developer", working: true, [edit("/a", at: 1), edit("/b", at: 12)])
        let reviewer = transcript(3, "Reviewer", working: false, [read("/a", at: 13)])
        let lines = TaskActivity.lines(chat: chat(), messages: [message(1, .user, 10)], transcripts: [developer, reviewer])
        #expect(lines.map(\.isRunning) == [false, true, false])
    }

    @Test func aNewMessageEndsThePreviousTurnsLiveStretch() {
        let commander = transcript(1, "Commander", working: true, [edit("/a", at: 1), bash("swift test", at: 2)])
        let before = TaskActivity.lines(chat: chat(.chat), messages: [message(1, .user, 0)], transcripts: [commander])
        let after = TaskActivity.lines(chat: chat(.chat), messages: [message(1, .user, 0), message(2, .user, 10)], transcripts: [commander])
        #expect(before.map(\.isRunning) == [true])
        #expect(after.map(\.isRunning) == [false])
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after.map(\.startedAt) == [at(1)])
    }

    @Test func onlyTheNewTurnsStretchIsRunningAfterItsFirstTool() {
        let commander = transcript(1, "Commander", working: true, [edit("/a", at: 1), bash("swift test", at: 2), read("/b", at: 12)])
        let lines = TaskActivity.lines(chat: chat(.chat), messages: [message(1, .user, 0), message(2, .user, 10)], transcripts: [commander])
        #expect(lines.map(\.summary) == ["Edited 1 file · Ran tests", "Read 1 file"])
        #expect(lines.map(\.isRunning) == [false, true])
        #expect(lines.map(\.startedAt) == [at(1), at(12)])
    }

    @Test func repeatedActionsMergeWithCountsAndUniqueFiles() {
        let developer = transcript(2, "Developer", [
            read("/a", at: 1), read("/a", at: 2), read("/b", at: 3), bash("git status", at: 4), bash("git diff", at: 5),
            tool("Grep", ["pattern": .string("x")], at: 6), tool("Glob", ["pattern": .string("*")], at: 7),
            tool("WebFetch", ["url": .string("https://x")], at: 8), bash("swift test", at: 9), bash("swift test", at: 10),
        ])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [developer])[0]
        #expect(line.actions == [.ranTests, .ranCommands(count: 2), .read(files: ["/a", "/b"]), .searched(count: 2), .fetchedWeb(count: 1)])
        #expect(line.tools(for: .ranTests).map(\.target) == ["swift test", "swift test"])
        #expect(line.tools(for: .read(files: [])).map(\.target) == ["/a", "/a", "/b"])
    }

    @Test func expandedToolsShowPathsRelativeToTheWorktree() {
        let developer = transcript(2, "Developer", [edit("/wt/Sources/a.swift", at: 1)])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [developer])[0]
        #expect(line.tools.map(\.target) == ["Sources/a.swift"])
    }

    @Test func failedToolCallsAreCounted() {
        let developer = transcript(2, "Developer", [
            bash("swift test", at: 1, error: true), bash("swift test", at: 2), bash("make lint", at: 3, error: true),
        ])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [developer])[0]
        #expect(line.failureCount == 2)
        #expect(line.tools.filter(\.isError).count == 2)
    }

    @Test func todoUpdatesAreNotActivity() {
        let developer = transcript(2, "Developer", [tool("TodoWrite", [:], at: 1)])
        #expect(TaskActivity.lines(chat: chat(), messages: [], transcripts: [developer]).isEmpty)
    }

    @Test func commanderChatsCutLinesAtTheirMessages() {
        let commander = transcript(1, "Commander", working: true, [read("/a", at: 1), bash("git status", at: 2), read("/b", at: 12)])
        let messages = [message(1, .user, 0), message(2, .agent, 10)]
        let lines = TaskActivity.lines(chat: chat(.chat), messages: messages, transcripts: [commander])
        #expect(lines.map(\.agentName) == ["Commander", "Commander"])
        #expect(lines.map(\.summary) == ["Ran 1 command · Read 1 file", "Read 1 file"])
        #expect(lines.map(\.isRunning) == [false, true])
    }

    func running(_ command: String, at seconds: Double) -> ToolActivity {
        ToolActivity(id: "r\(seconds)", name: "Bash", input: .object(["command": .string(command)]), isError: false, startedAt: at(seconds))
    }

    @Test func aRunningCommandComesAfterEveryFinishedAction() {
        let tools = [bash("swift test", at: 1), read("/a", at: 2), running("git log", at: 3)]
        let working = transcript(2, "Developer", working: true, tools)
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [working])[0]
        #expect(line.actions == [.ranTests, .read(files: ["/a"]), .ranCommands(count: 1)])

        let runningTests = transcript(2, "Developer", working: true, [bash("git status", at: 1), read("/a", at: 2), running("swift test", at: 3)])
        let testsLine = TaskActivity.lines(chat: chat(), messages: [], transcripts: [runningTests])[0]
        #expect(testsLine.actions == [.ranCommands(count: 1), .read(files: ["/a"]), .ranTests])
    }

    @Test func finishedLinesKeepKindOrderEvenWithUnfinishedTools() {
        let stopped = transcript(2, "Developer", working: false, [bash("git status", at: 1), running("swift test", at: 2)])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [stopped])[0]
        #expect(line.actions == [.ranTests, .ranCommands(count: 1)])
    }

    @Test func linesEncodeLabelsAndRoundTrip() throws {
        let developer = transcript(2, "Developer", [edit("/wt/a.swift", at: 1), bash("swift test", at: 2, error: true)])
        let line = TaskActivity.lines(chat: chat(), messages: [], transcripts: [developer])[0]
        let data = try ProtocolMessage.encoder.encode(line)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let actions = try #require(json["actions"] as? [[String: Any]])
        #expect(actions.first?["label"] as? String == "Edited 1 file")
        #expect(actions.first?["key"] as? String == "edited")
        #expect(actions.first?["files"] as? [String] == ["/wt/a.swift"])
        let decoded = try ProtocolMessage.decoder.decode(TaskActivityLine.self, from: data)
        #expect(decoded.actions == line.actions)
        #expect(decoded.tools == line.tools)
        #expect(decoded.failureCount == 1)
    }
}

struct RequestThreadActivityTests {
    let base = Date(timeIntervalSince1970: 1_000_000)
    func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    func line(_ agent: Int64, at seconds: Double) -> TaskActivityLine {
        TaskActivityLine(
            id: "activity-\(agent)-\(Int(seconds))", agentId: agent, agentName: "Developer", role: "developer", startedAt: at(seconds),
            updatedAt: at(seconds), isRunning: false, failureCount: 0, actions: [.ranTests], tools: []
        )
    }

    func thread(kind: RequestKind) -> RequestThread {
        let chat = Chat(id: 1, projectId: 1, title: "T", body: "", source: .chat, status: .running, kind: kind, createdAt: at(0), updatedAt: at(0))
        let messages = [
            ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .user, text: "go", createdAt: at(1)),
            ChatMessage(id: 2, projectId: 1, taskId: 1, kind: .agent, text: "done", createdAt: at(10)),
        ]
        return RequestThread(
            task: chat, messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [],
            activity: [line(3, at: 12), line(2, at: 2)]
        )
    }

    @Test func taskChatsPlaceActivityByStretchStart() {
        #expect(thread(kind: .task).items.map(\.id) == ["message-1", "activity-2-2", "message-2", "activity-3-12"])
    }

    @Test func mainChatsPlaceActivityByStretchStart() {
        #expect(thread(kind: .chat).items.map(\.id) == ["message-1", "activity-2-2", "message-2", "activity-3-12"])
    }

    @Test func runningActivityStaysBelowMessagesSentAfterItStarted() {
        let chat = Chat(id: 1, projectId: 1, title: "T", body: "", source: .chat, status: .running, kind: .chat, createdAt: at(0), updatedAt: at(0))
        var running = line(2, at: 2)
        running.isRunning = true
        let messages = [
            ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .user, text: "go", createdAt: at(1)),
            ChatMessage(id: 2, projectId: 1, taskId: 1, kind: .user, text: "also this", createdAt: at(5)),
        ]
        let question = ChatRequest(id: 7, projectId: 1, taskId: 1, kind: .question, title: "Which?", createdAt: at(3))
        let thread = RequestThread(
            task: chat, messages: messages, runs: [], timelines: [:], requests: [question], heldRunIDs: [],
            activity: [running, line(3, at: 0.5)]
        )
        #expect(thread.items.map(\.id) == ["activity-3-0", "message-1", "message-2", "activity-2-2", "question-7"])
    }

    @Test func thePreviousTurnsLineStaysInHistoryAfterANewMessage() {
        let chat = Chat(id: 1, projectId: 1, title: "T", body: "", source: .chat, status: .running, kind: .chat, createdAt: at(0), updatedAt: at(0))
        let commander = AgentTranscript(agentId: 1, agentName: "Commander", role: "commander", isWorking: true, tools: [
            ToolActivity(id: "a", name: "Edit", input: .object(["file_path": .string("/a")]), result: "ok", isError: false, startedAt: at(2), finishedAt: at(3)),
        ])
        let messages = [
            ChatMessage(id: 1, projectId: 1, taskId: 1, kind: .user, text: "go", createdAt: at(1)),
            ChatMessage(id: 2, projectId: 1, taskId: 1, kind: .agent, text: "done", createdAt: at(4)),
            ChatMessage(id: 3, projectId: 1, taskId: 1, kind: .user, text: "next", createdAt: at(5)),
        ]
        let activity = TaskActivity.lines(chat: chat, messages: messages, transcripts: [commander])
        let thread = RequestThread(task: chat, messages: messages, runs: [], timelines: [:], requests: [], heldRunIDs: [], activity: activity)
        #expect(thread.items.map(\.id) == ["message-1", "activity-1-1", "message-2", "message-3"])
    }

    @Test func clearedMainChatsHideOlderActivity() {
        var chat = Chat(id: 1, projectId: 1, title: "T", body: "", source: .chat, status: .running, kind: .chat, createdAt: at(0), updatedAt: at(0))
        chat.lastClearedAt = at(5)
        let thread = RequestThread(
            task: chat, messages: [], runs: [], timelines: [:], requests: [], heldRunIDs: [], activity: [line(3, at: 12), line(2, at: 2)]
        )
        #expect(thread.items.map(\.id) == ["activity-3-12"])
    }
}

struct ToolLogTests {
    @Test func toolCallsTakeTheirLineTimestamps() {
        let lines = [
            #"{"type":"assistant","timestamp":"2026-11-25T16:30:59.093Z","message":{"content":[{"type":"tool_use","id":"a","name":"Bash","input":{"command":"swift test"}}]}}"#,
            #"{"type":"user","timestamp":"2026-11-25T16:31:10Z","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"boom","is_error":true}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"b","name":"Read","input":{"file_path":"/a"}}]}}"#,
        ]
        let log = ToolLog(lines: lines)
        #expect(log.tools.count == 2)
        #expect(abs((log.tools[0].startedAt?.timeIntervalSince1970 ?? 0) - 1_795_624_259.093) < 0.001)
        #expect(log.tools[0].finishedAt == Date(timeIntervalSince1970: 1_795_624_270))
        #expect(log.tools[0].isError)
        #expect(log.tools[1].startedAt == log.tools[0].finishedAt)
        #expect(!log.tools[1].isFinished)
        #expect(log.revision == 3)

        var mutable = log
        mutable.append(#"{"type":"assistant","message":{"content":[{"type":"text","text":"thinking out loud"}]}}"#)
        #expect(mutable.revision == 3)
    }

    @Test func anOddlyTypedFieldDoesNotDropTheToolCall() throws {
        let log = ToolLog(lines: [
            #"{"type":"assistant","isApiErrorMessage":"no","at":"soon","message":{"content":[7,{"type":"tool_use","id":"a","name":"Bash","input":{"command":"swift test"}}]}}"#,
            #"{"type":"user","parent_tool_use_id":4,"message":{"content":[{"type":"tool_result","tool_use_id":"a","is_error":"maybe"}]}}"#,
        ])
        let tool = try #require(log.tools.first)
        #expect(log.tools.count == 1)
        #expect(tool.input == .object(["command": .string("swift test")]))
        #expect(tool.isFinished)
        #expect(!tool.isError)
    }

    @Test(arguments: [
        (#"{"bash_id":"shell-3"}"#, JSONValue.object(["bash_id": .string("shell-3")])),
        (#""shell-3""#, JSONValue.string("shell-3")),
    ])
    func toolsWithoutASummaryKeepTheirInput(input: String, expected: JSONValue) throws {
        let log = ToolLog(lines: [
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"BashOutput","input":\#(input)}]}}"#,
        ])
        #expect(try #require(log.tools.first).input == expected)
    }
}

@MainActor
@Suite(.serialized) struct TaskActivityDaemonTests {
    func toolLine(_ id: String, _ name: String, _ input: String, at time: String) -> String {
        #"{"type":"assistant","timestamp":"\#(time)","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
    }

    func resultLine(_ id: String, error: Bool = false, at time: String) -> String {
        #"{"type":"user","timestamp":"\#(time)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"done","is_error":\#(error)}]}}"#
    }

    func append(_ lines: [String], to url: URL) throws {
        let data = Data(lines.map { $0 + "\n" }.joined().utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    @Test func theDaemonServesAndPushesTaskActivity() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        var pushed: [(Int64, [TaskActivityLine])] = []
        client.onEvent = { event in
            if case .taskActivity(let taskId, let lines) = event { pushed.append((taskId, lines)) }
        }
        let start = ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z")!
        let project = try h.host.database.openProject(at: h.repo.root)
        let (task, chat, developer) = try await h.host.database.writer.write { db in
            var task = Chat(projectId: project.id!, title: "Task", body: "", source: .chat, status: .running, kind: .task, createdAt: start, updatedAt: start)
            try task.insert(db)
            var chat = Chat(projectId: project.id!, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: start, updatedAt: start)
            try chat.insert(db)
            var owner = Agent(projectId: project.id!, role: "pilot", name: "Pilot", status: .idle, taskId: task.id, createdAt: start, updatedAt: start)
            try owner.insert(db)
            var developer = Agent(projectId: project.id!, role: "developer", name: "Developer", status: .working, spawnedById: owner.id, createdAt: start, updatedAt: start)
            try developer.insert(db)
            var message = ChatMessage(projectId: project.id!, taskId: task.id!, kind: .user, text: "go", createdAt: start)
            try message.insert(db)
            var commander = Agent(projectId: project.id!, role: "commander", name: "Commander", status: .idle, taskId: chat.id, createdAt: start, updatedAt: start)
            try commander.insert(db)
            return (task, chat, developer)
        }
        let transcript = h.paths.transcript(developer.id!)
        try append([
            toolLine("a", "Edit", #"{"file_path":"/w/a.swift"}"#, at: "2026-12-10T10:00:05Z"), resultLine("a", at: "2026-12-10T10:00:06Z"),
            toolLine("b", "Bash", #"{"command":"swift test"}"#, at: "2026-12-10T10:00:07Z"), resultLine("b", error: true, at: "2026-12-10T10:00:09Z"),
        ], to: transcript)

        let served = try await client.send(ChatCommands.Activity(chatID: task.id!))
        #expect(served.map(\.summary) == ["Edited 1 file · Ran tests"])
        #expect(served.first?.failureCount == 1)
        #expect(served.first?.isRunning == false)
        #expect(try await client.send(ChatCommands.Activity(chatID: chat.id!)).isEmpty)

        h.host.publishActivity(working: [developer.id!])
        try await waitUntil { pushed.last?.1.first?.isRunning == true }
        #expect(pushed.last?.0 == task.id)

        try append([toolLine("c", "Bash", #"{"command":"xcodebuild -scheme Saturn build"}"#, at: "2026-12-10T10:00:10Z")], to: transcript)
        h.host.publishActivity(working: [developer.id!])
        try await waitUntil { pushed.last?.1.map(\.summary) == ["Edited 1 file · Ran tests · Built the app"] }

        h.host.publishActivity(working: [developer.id!])
        h.host.publishActivity(working: [])
        try await waitUntil { pushed.last?.1.first?.isRunning == false }
        let settled = pushed.count
        h.host.publishActivity(working: [])
        try await Task.sleep(for: .milliseconds(200))
        #expect(pushed.count == settled)

        client.stop()
        await h.cleanUp()
    }

    @Test func aPostedMessageEndsTheLiveStretchInServedAndPushedActivity() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        var pushed: [(Int64, [TaskActivityLine])] = []
        client.onEvent = { event in
            if case .taskActivity(let taskId, let lines) = event { pushed.append((taskId, lines)) }
        }
        let start = ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z")!
        let project = try h.host.database.openProject(at: h.repo.root)
        let (chat, commander) = try await h.host.database.writer.write { db in
            var chat = Chat(projectId: project.id!, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: start, updatedAt: start)
            try chat.insert(db)
            var commander = Agent(projectId: project.id!, role: "commander", name: "Commander", status: .working, taskId: chat.id, createdAt: start, updatedAt: start)
            try commander.insert(db)
            var message = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .user, text: "go", createdAt: start)
            try message.insert(db)
            return (chat, commander)
        }
        let transcript = h.paths.transcript(commander.id!)
        try append([
            toolLine("a", "Edit", #"{"file_path":"/w/a.swift"}"#, at: "2026-12-10T10:00:05Z"), resultLine("a", at: "2026-12-10T10:00:06Z"),
            toolLine("b", "Bash", #"{"command":"swift test"}"#, at: "2026-12-10T10:00:07Z"), resultLine("b", at: "2026-12-10T10:00:09Z"),
        ], to: transcript)
        h.host.publishActivity(working: [commander.id!])
        try await waitUntil { pushed.last?.1.map(\.isRunning) == [true] }
        let previous = try #require(pushed.last?.1.first)

        try await h.host.database.writer.write { db in
            var message = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .user, text: "next", createdAt: start.addingTimeInterval(20))
            try message.insert(db)
        }
        h.host.publishActivity(working: [commander.id!])
        try await waitUntil { pushed.last?.1.map(\.isRunning) == [false] }
        #expect(pushed.last?.1.map(\.id) == [previous.id])
        #expect(pushed.last?.1.map(\.startedAt) == [previous.startedAt])
        let served = try await client.send(ChatCommands.Activity(chatID: chat.id!))
        #expect(served.allSatisfy { !$0.isRunning })

        try append([toolLine("c", "Read", #"{"file_path":"/w/b.swift"}"#, at: "2026-12-10T10:00:25Z")], to: transcript)
        h.host.publishActivity(working: [commander.id!])
        try await waitUntil { pushed.last?.1.count == 2 }
        #expect(pushed.last?.1.map(\.isRunning) == [false, true])
        #expect(pushed.last?.1.last?.summary == "Read 1 file")

        client.stop()
        await h.cleanUp()
    }

    @Test func theFeedServesACommanderChatFromItsOwnTranscript() async throws {
        let h = try await DaemonHarness.make()
        let start = ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z")!
        let project = try h.host.database.openProject(at: h.repo.root)
        let (chat, commander, helper) = try await h.host.database.writer.write { db in
            var chat = Chat(projectId: project.id!, title: "Main", body: "", source: .chat, status: .running, kind: .chat, createdAt: start, updatedAt: start)
            try chat.insert(db)
            var commander = Agent(projectId: project.id!, role: "commander", name: "Commander", status: .working, taskId: chat.id, createdAt: start, updatedAt: start)
            try commander.insert(db)
            var helper = Agent(projectId: project.id!, role: "developer", name: "Helper", status: .working, spawnedById: commander.id, createdAt: start, updatedAt: start)
            try helper.insert(db)
            var message = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .user, text: "go", createdAt: start)
            try message.insert(db)
            message = ChatMessage(projectId: project.id!, taskId: chat.id!, kind: .agent, text: "on it", createdAt: start.addingTimeInterval(10))
            message.id = nil
            try message.insert(db)
            return (chat, commander, helper)
        }
        #expect(try h.host.database.task(id: chat.id!)?.isMainChat == true)
        try append([
            toolLine("a", "Read", #"{"file_path":"/w/spec.md"}"#, at: "2026-12-10T10:00:02Z"), resultLine("a", at: "2026-12-10T10:00:03Z"),
            toolLine("b", "Read", #"{"file_path":"/w/plan.md"}"#, at: "2026-12-10T10:00:12Z"), resultLine("b", at: "2026-12-10T10:00:14Z"),
            toolLine("c", "Bash", #"{"command":"git log"}"#, at: "2026-12-10T10:00:15Z"),
        ], to: h.paths.transcript(commander.id!))
        try append([toolLine("h", "Edit", #"{"file_path":"/w/a.swift"}"#, at: "2026-12-10T10:00:04Z")], to: h.paths.transcript(helper.id!))

        let feed = h.host.activityFeed
        let live = feed.changes(working: [commander.id!])
        #expect(live.map(\.taskId) == [chat.id!])
        let lines = try #require(live.first?.lines)
        #expect(lines.map(\.agentName) == ["Commander", "Commander"])
        #expect(lines.map(\.summary) == ["Read 1 file", "Read 1 file · Ran 1 command"])
        #expect(lines.last?.isRunning == true)
        #expect(lines.last?.actions.last == .ranCommands(count: 1))

        let stopped = feed.changes(working: [])
        #expect(stopped.first?.taskId == chat.id!)
        #expect(stopped.first?.lines.last?.isRunning == false)
        #expect(stopped.first?.lines.last?.summary == "Ran 1 command · Read 1 file")
        #expect(feed.changes(working: []).isEmpty)

        await h.cleanUp()
    }

    @Test func activityFeedSkipsRecomputationWhenNothingChanges() async throws {
        let h = try await DaemonHarness.make()
        let start = ISO8601DateFormatter().date(from: "2026-12-10T10:00:00Z")!
        let project = try h.host.database.openProject(at: h.repo.root)
        let (task, developer) = try await h.host.database.writer.write { db in
            var task = Chat(projectId: project.id!, title: "Task", body: "", source: .chat, status: .running, kind: .task, createdAt: start, updatedAt: start)
            try task.insert(db)
            var developer = Agent(projectId: project.id!, role: "developer", name: "Developer", status: .working, taskId: task.id, createdAt: start, updatedAt: start)
            try developer.insert(db)
            return (task, developer)
        }
        let transcript = h.paths.transcript(developer.id!)
        try append([toolLine("a", "Bash", #"{"command":"swift test"}"#, at: "2026-12-10T10:00:05Z")], to: transcript)

        let feed = h.host.activityFeed
        let first = feed.changes(working: [developer.id!])
        #expect(first.count == 1)
        #expect(feed.recomputationCount == 1)

        #expect(feed.changes(working: [developer.id!]).isEmpty)
        #expect(try feed.lines(taskId: task.id!, working: [developer.id!]).map(\.summary) == ["Ran tests"])
        #expect(feed.recomputationCount == 1)

        try append([#"{"type":"assistant","message":{"content":[{"type":"text","text":"streaming text"}]}}"#], to: transcript)
        #expect(feed.changes(working: [developer.id!]).isEmpty)
        #expect(feed.recomputationCount == 1)

        try append([toolLine("b", "Bash", #"{"command":"swift build"}"#, at: "2026-12-10T10:00:08Z")], to: transcript)
        let afterBuild = feed.changes(working: [developer.id!])
        #expect(afterBuild.first?.lines.map(\.summary) == ["Ran tests · Built the app"])
        #expect(feed.recomputationCount == 2)

        try await h.host.database.writer.write { db in
            var message = ChatMessage(projectId: project.id!, taskId: task.id!, kind: .user, text: "next", createdAt: start.addingTimeInterval(6))
            try message.insert(db)
        }
        let afterCut = feed.changes(working: [developer.id!])
        #expect(afterCut.first?.lines.map(\.summary) == ["Ran tests", "Built the app"])
        #expect(feed.recomputationCount == 3)

        try Data().write(to: transcript)
        let afterTruncate = feed.changes(working: [developer.id!])
        #expect(afterTruncate.first?.lines.isEmpty == true)
        #expect(feed.recomputationCount == 4)

        await h.cleanUp()
    }
}
