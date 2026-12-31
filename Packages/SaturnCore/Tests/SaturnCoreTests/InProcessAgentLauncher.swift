import Darwin
import Foundation
@testable import SaturnCore

struct InProcessAgentLauncher: AgentProcessLauncher {
    let fallback: ClaudeProcessLauncher

    init(drainGrace: Duration = .milliseconds(80)) {
        self.fallback = ClaudeProcessLauncher(drainGrace: drainGrace)
    }

    func launch(_ launch: ClaudeLaunch) throws -> (AgentProcessHandle, AsyncStream<ProcessOutput>) {
        let invocation = launch.invocation
        guard let fakeDirPath = invocation.environment["FAKE_DIR"],
              invocation.executable.lastPathComponent == "claude",
              invocation.executable.deletingLastPathComponent().path == fakeDirPath,
              Self.usesStockFakeClaude(at: invocation.executable) else {
            return try fallback.launch(launch)
        }
        let fakeDir = URL(fileURLWithPath: fakeDirPath, isDirectory: true)
        let mode = Self.readMode(fakeDir: fakeDir, environment: invocation.environment)
        if mode == "lingering" || mode == "linger-after-result" || mode == "persistent" || mode == "background-wait" ||
           FileManager.default.fileExists(atPath: fakeDir.appending(path: "linger").path) {
            return try fallback.launch(launch)
        }

        let (outputStream, outputContinuation) = AsyncStream.makeStream(of: ProcessOutput.self)
        let handle = InProcessAgentHandle(
            arguments: invocation.arguments,
            environment: invocation.environment,
            directory: invocation.directory ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
            fakeDir: fakeDir,
            mode: mode,
            output: outputContinuation
        )
        handle.start()
        return (handle, outputStream)
    }

    private static let stockScript = "#!/bin/sh\n\(FakeClaude.script)\n"

    private static func usesStockFakeClaude(at url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return text == stockScript
    }

    private static func readMode(fakeDir: URL, environment: [String: String]) -> String {
        if let text = try? String(contentsOf: fakeDir.appending(path: "mode"), encoding: .utf8) {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return environment["FAKE_MODE"] ?? "normal"
    }
}

private final class InProcessAgentHandle: AgentProcessHandle, @unchecked Sendable {
    private static let nextPID = OSAllocatedUnfairLockCounter()
    private static let fileLock = NSLock()
    private static let gitEnvironment: [String: String] = {
        var env = ToolLocator().environment()
        env["GIT_AUTHOR_NAME"] = "Fake"
        env["GIT_AUTHOR_EMAIL"] = "fake@x"
        env["GIT_COMMITTER_NAME"] = "Fake"
        env["GIT_COMMITTER_EMAIL"] = "fake@x"
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        return env
    }()
    private static let gitExecutable: URL = ToolLocator().locate("git") ?? URL(fileURLWithPath: "/usr/bin/git")

    let processIdentifier: Int32
    private let arguments: [String]
    private let environment: [String: String]
    private let directory: URL
    private let fakeDir: URL
    private let initialMode: String
    private let output: AsyncStream<ProcessOutput>.Continuation
    private let inputStream: AsyncStream<String>
    private let inputContinuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var running = true
    private var finished = false
    private var worker: Task<Void, Never>?

    init(
        arguments: [String],
        environment: [String: String],
        directory: URL,
        fakeDir: URL,
        mode: String,
        output: AsyncStream<ProcessOutput>.Continuation
    ) {
        self.processIdentifier = Self.nextPID.next()
        self.arguments = arguments
        self.environment = environment
        self.directory = directory
        self.fakeDir = fakeDir
        self.initialMode = mode
        self.output = output
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        self.inputStream = stream
        self.inputContinuation = continuation
    }

    var isRunning: Bool {
        lock.withLock { running }
    }

    func start() {
        let task = Task<Void, Never>.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            await self.runLoop()
        }
        lock.withLock { worker = task }
    }

    func send(line: String) throws {
        let alive = lock.withLock { running && !finished }
        guard alive else { return }
        inputContinuation.yield(line)
    }

    func closeInput() {
        inputContinuation.finish()
    }

    func terminate() {
        stop(code: 15)
    }

    func kill() {
        stop(code: 9)
    }

    private func stop(code: Int32) {
        inputContinuation.finish()
        let taskToCancel: Task<Void, Never>? = lock.withLock {
            guard !finished else { return nil }
            running = false
            finished = true
            let task = worker
            worker = nil
            return task
        }
        if let taskToCancel {
            taskToCancel.cancel()
            output.yield(.exited(code: code, standardError: ""))
            output.finish()
        }
    }

    private func finish(code: Int32, standardError: String = "") {
        let shouldEmit: Bool = lock.withLock {
            guard !finished else { return false }
            running = false
            finished = true
            worker = nil
            return true
        }
        guard shouldEmit else { return }
        output.yield(.exited(code: code, standardError: standardError))
        output.finish()
    }

    private func emit(_ line: String) {
        let active = lock.withLock { !finished }
        if active { output.yield(.line(line)) }
    }

    // MARK: Main loop

    private func runLoop() async {
        let args = arguments
        let env = environment
        let cwd = directory.path

        var session = ""
        var resumed = false
        var model = "default"
        var permission: String?
        var mcpFile: String?
        var prev = ""
        for arg in args {
            if prev == "--session-id" || prev == "--resume" { session = arg }
            if prev == "--resume" { resumed = true }
            if prev == "--model" { model = arg }
            if prev == "--permission-mode" { permission = arg }
            if prev == "--mcp-config" { mcpFile = arg }
            prev = arg
        }

        var reportedPermission = permission ?? "default"
        if let refused = readFile("refuse-modes")?
            .split(separator: "\n")
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
           refused.contains(reportedPermission) {
            reportedPermission = "default"
        }
        if let overrideModel = readFile("report-model")?.trimmingCharacters(in: .whitespacesAndNewlines), !overrideModel.isEmpty {
            model = overrideModel
        }

        let flattenedArgs = args.joined(separator: " ").replacingOccurrences(of: "\n", with: " ")
        appendFile("args.log", flattenedArgs + "\n")
        appendFile("env.log", "key=\(env["ANTHROPIC_API_KEY"] ?? "") token=\(env["ANTHROPIC_AUTH_TOKEN"] ?? "")\n")

        let mode = initialMode
        var source = "none"
        if let key = env["ANTHROPIC_API_KEY"], !key.isEmpty { source = "ANTHROPIC_API_KEY" }
        if mode == "wrongsource" { source = "apiKeyHelper" }

        var cost = 0
        var ledger = LedgerState(fakeDir: fakeDir, session: session, resumed: resumed)

        for await line in inputStream {
            if Task.isCancelled { return }
            if line.contains("control_request") {
                emit(#"{"type":"control_response","response":{"subtype":"success"}}"#)
                emit(#"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#)
                emit(makeResult(subtype: "error_during_execution", isError: true, cost: &cost, model: model, ledger: &ledger))
                continue
            }
            guard line.contains(#""type":"user""#) else { continue }

            let initModel = readFile("init-model")?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "claude-fake-1"
            emit(#"{"type":"system","subtype":"init","session_id":"\#(session)","model":"\#(initModel)","cwd":"\#(Self.jsonEscape(cwd))","claude_code_version":"9.9.9","apiKeySource":"\#(source)","permissionMode":"\#(reportedPermission)"}"#)
            if mode == "wrongsource" {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { return }
            }
            if mode == "crash" {
                finish(code: 3, standardError: "boom: invalid api key\n")
                return
            }
            appendFile("turns.log", line + "\n")
            if line.contains("SLOW-CHAT") {
                emit(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Late output from the slow turn"}]}}"#)
                continue
            }
            if mode == "crashonce" && consumeFailure() {
                finish(code: 139, standardError: "claude: killed\n")
                return
            }
            if mode == "ratelimit" && consumeFailure() {
                emitAPIFailure(status: 429, kind: "rate_limit", ledger: &ledger)
                continue
            }
            if mode == "overloaded" && consumeFailure() {
                emitAPIFailure(status: 529, kind: "server_error", ledger: &ledger)
                continue
            }
            if mode == "autherror" && consumeFailure() {
                emitAPIFailure(status: 401, kind: "authentication_failed", ledger: &ledger)
                continue
            }
            if mode == "workflow" {
                await handleWorkflowTurn(line: line, args: args, cwd: cwd, mcpFile: mcpFile)
                if Task.isCancelled { return }
                emit(makeResult(subtype: "success", isError: false, cost: &cost, model: model, ledger: &ledger))
                continue
            }
            if mode == "streaming" {
                emitStreamingTurn(session: session)
                emit(makeResult(subtype: "success", isError: false, cost: &cost, model: model, ledger: &ledger))
                continue
            }

            emit(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Working on it"},{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"\#(Self.jsonEscape(cwd))/README.md","old_string":"hello","new_string":"hello\nworld"}}]}}"#)
            emit(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"updated","is_error":false}]}}"#)
            if mode == "slow" {
                emit(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"pytest -q"}}]}}"#)
                continue
            }
            emit(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Done"}]}}"#)
            emit(makeResult(subtype: "success", isError: false, cost: &cost, model: model, ledger: &ledger))
        }

        finish(code: 0)
    }

    // MARK: Workflow turns

    private func say(_ text: String) {
        emit(#"{"type":"assistant","message":{"content":[{"type":"text","text":"\#(Self.jsonEscape(text))"}]}}"#)
    }

    private func toolUse(id: String, name: String) {
        emit(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"mcp__saturn__\#(name)","input":{}}]}}"#)
    }

    private func toolResult(id: String, isError: Bool) {
        emit(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"done","is_error":\#(isError ? "true" : "false")}]}}"#)
    }

    private func emitStreamingTurn(session: String) {
        func stream(_ event: String) {
            emit(#"{"type":"stream_event","event":\#(event),"session_id":"\#(session)","parent_tool_use_id":null,"uuid":"u-\#(processIdentifier)"}"#)
        }
        stream(#"{"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[]}}"#)
        stream(#"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#)
        stream(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Plan the "}}"#)
        stream(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"edit"}}"#)
        emit(#"{"type":"system","subtype":"thinking_tokens","estimated_tokens":4}"#)
        emit(#"{"type":"assistant","message":{"id":"msg_1","content":[{"type":"thinking","thinking":"Plan the edit","signature":"sig"}]}}"#)
        stream(#"{"type":"content_block_stop","index":0}"#)
        stream(#"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#)
        stream(#"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"All "}}"#)
        stream(#"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"don"}}"#)
        emit(#"{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"All done"}]}}"#)
        stream(#"{"type":"content_block_stop","index":1}"#)
        stream(#"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":9}}"#)
        stream(#"{"type":"message_stop"}"#)
    }

    private func handleWorkflowTurn(line: String, args: [String], cwd: String, mcpFile: String?) async {
        if await handleMergeTurn(line: line, cwd: cwd, mcpFile: mcpFile) { return }
        if await handleSpecTurn(line: line, mcpFile: mcpFile) { return }

        if line.contains("saturn:rate-repo") {
            let defaultRating = ##"{"categories":[{"id":"instructions","points":15},{"id":"tests","points":12},{"id":"build","points":15},{"id":"types","points":9},{"id":"structure","points":11},{"id":"tooling","points":10}],"fixes":[{"id":"env","title":"Document the environment variables","detail":"Seven variables are undocumented.","category":"instructions","points":3,"effort":"~10 min","where":"AGENTS.md","prompt":"FIX-ENV Document every environment variable in AGENTS.md."},{"id":"tests","title":"Add one command that runs every test","detail":"Suites run separately.","category":"tests","points":6,"effort":"~10 min","where":"Makefile","prompt":"FIX-TESTS Add a make test target that runs every suite."},{"id":"strict","title":"Turn on strict mode in TypeScript","detail":"312 implicit anys.","category":"types","points":5,"effort":"~2 h","where":"frontend/tsconfig.json","prompt":"FIX-STRICT Turn on strict mode and fix the errors."}],"report":"# Agent readiness: 72/100 · Good\n\nMostly ready.","summary":"Agents can do most work here."}"##
            let rating = readFile("rating.json")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? defaultRating
            await callTool("post_repo_rating", arguments: rating, mcpFile: mcpFile)
            say("Rated the repo.")
            return
        }

        if line.contains("CHAT-PROPOSE") {
            await callTool("propose_run", arguments: #"{"title":"Add alpha and beta","brief":"Create alpha.txt and beta.txt, as agreed."}"#, mcpFile: mcpFile)
            say("I proposed a run for that.")
            return
        }

        if line.contains("CHAT-STATUS"), let status = firstMatch(in: line, pattern: #"CHAT-STATUS ([a-z]+)"#) {
            await callTool("set_chat_status", arguments: #"{"status":"\#(status)","reason":"Tests pass"}"#, mcpFile: mcpFile)
            say("Status set.")
            return
        }

        if line.contains("CHAT-RELAY"), let target = firstMatch(in: line, pattern: #"CHAT-RELAY ([A-Za-z]+ [A-Za-z]+ [0-9]+)"#) {
            await callTool("message_agent", arguments: #"{"agent":"\#(target)","message":"Also add a gamma line"}"#, mcpFile: mcpFile)
            say("Passed it on.")
            return
        }

        if line.contains("LIST-AGENTS-NOW") {
            let reply = await callToolReturning("list_agents", arguments: "{}", mcpFile: mcpFile) ?? ""
            writeFile("listed-agents.txt", reply)
            say("Checked agents.")
            return
        }

        if line.contains("RETRY-NOW") {
            while fileExists("pilot-waits") { try? await Task.sleep(for: .milliseconds(20)) }
            say("Trying another way.")
            return
        }

        if line.contains("Get it going again before you tell the user"), fileExists("commander-recovers"),
           let task = firstMatch(in: line, pattern: #"task ([0-9]+) “"#) {
            await callTool("message_task", arguments: #"{"task_id":\#(task),"message":"RETRY-NOW with a different fix."}"#, mcpFile: mcpFile)
            say("Told the Pilot to try again.")
            return
        }

        if line.contains("you are the Pilot of the task") && fileExists("plan-on-seed") {
            await callTool("submit_plan", arguments: #"{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add beta","agent":"builder","files":["beta.txt"]}]}"#, mcpFile: mcpFile)
            return
        }

        if line.contains("CHAT") {
            say("Thinking about it.")
            say("The repo only has a README.")
            return
        }

        if line.contains("update your memory") {
            handleMemoryTurn(line: line, args: args)
            return
        }

        if line.contains("Each task gets its own builder") && fileExists("plan-stall") {
            try? await Task.sleep(for: .seconds(30))
            return
        }

        if line.contains("Each task gets its own builder") && line.contains("## Crew models") {
            var cheap = secondMatch(in: line, pattern: #"a `model` \(([^ ]+) or ([^)]+)\)"#) ?? ""
            if let override = readFile("plan-model")?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
                cheap = override
            }
            let stepsRaw = firstMatch(in: line, pattern: #"with its model and reason: ([^.]+)\."#) ?? ""
            let steps = stepsRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let checkers = steps.map { #"{"step":"\#($0)","model":"\#(cheap)","model_reason":"Small check"}"# }.joined(separator: ",")
            await callTool("submit_plan", arguments: #"{"summary":"Two parallel tasks","tasks":[{"id":"alpha","title":"Add alpha","agent":"builder","files":["alpha.txt"],"model":"\#(cheap)","model_reason":"One small file"},{"id":"beta","title":"Add beta","agent":"builder","files":["beta.txt"],"model":"\#(cheap)","model_reason":"One small file"}],"checkers":[\#(checkers)]}"#, mcpFile: mcpFile)
            await pausePlanIfRequested()
            return
        }

        if line.contains("Each task gets its own builder") {
            if fileExists("plan-same-title") {
                await callTool("submit_plan", arguments: #"{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add alpha","agent":"builder","files":["beta.txt"]}]}"#, mcpFile: mcpFile)
            } else {
                await callTool("submit_plan", arguments: #"{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add beta","agent":"builder","files":["beta.txt"]}]}"#, mcpFile: mcpFile)
            }
            await pausePlanIfRequested()
            return
        }

        if line.contains("submit_verdict") {
            appendFile("verdict-sessions", Self.sessionID(in: args) + "\n")
            if consumeCounter("qa-no-verdict") {
                say("I looked around but forgot the verdict.")
                return
            }
            if line.contains("`passed` or `failed`") {
                await callTool("submit_verdict", arguments: #"{"outcome":"passed","summary":"All tests pass"}"#, mcpFile: mcpFile)
            } else if removeIfExists("reject") {
                await callTool("submit_verdict", arguments: #"{"outcome":"changes_requested","summary":"Alpha needs a second line","issues":[{"description":"Add a second line to alpha.txt","file":"alpha.txt"}]}"#, mcpFile: mcpFile)
            } else {
                await callTool("submit_verdict", arguments: #"{"outcome":"approved","summary":"Looks good"}"#, mcpFile: mcpFile)
            }
            return
        }

        if line.contains("Resolve a merge conflict") {
            await resolveGitConflicts(in: cwd)
            await callTool("submit_result", arguments: #"{"summary":"Resolved the conflict keeping both sides"}"#, mcpFile: mcpFile)
            return
        }

        if line.contains("Checks failed") {
            writeFile("last-correction.txt", line + "\n")
            try? "fixed\n".write(to: URL(fileURLWithPath: cwd).appending(path: "status.txt"), atomically: true, encoding: .utf8)
            if fileExists("touch-readme") {
                appendPath(URL(fileURLWithPath: cwd).appending(path: "README.md"), "weakened\n")
            }
            await runGit(["add", "-A"], in: cwd)
            await runGit(["commit", "-qm", "Fix checks"], in: cwd)
            await callTool("submit_result", arguments: #"{"summary":"Fixed the checks"}"#, mcpFile: mcpFile)
            return
        }

        if line.contains("## Test first") {
            let dir = URL(fileURLWithPath: cwd)
            try? "reproduces the bug\n".write(to: dir.appending(path: "repro.txt"), atomically: true, encoding: .utf8)
            if fileExists("bad-repro") {
                try? "fixed\n".write(to: dir.appending(path: "fixed.txt"), atomically: true, encoding: .utf8)
            }
            await runGit(["add", "-A"], in: cwd)
            await runGit(["commit", "-qm", "Reproduce: refunds over the captured total"], in: cwd)
            try? "fixed\n".write(to: dir.appending(path: "fixed.txt"), atomically: true, encoding: .utf8)
            await runGit(["add", "-A"], in: cwd)
            await runGit(["commit", "-qm", "Fix refunds"], in: cwd)
            await callTool("submit_result", arguments: #"{"summary":"Reproduced, then fixed"}"#, mcpFile: mcpFile)
            return
        }

        if line.contains("submit_result") {
            let dir = URL(fileURLWithPath: cwd)
            let name = dir.lastPathComponent
            var file = "\(name).txt"
            if line.contains("Your task: Add alpha") || line.contains("for “Add alpha”") { file = "alpha.txt" }
            if line.contains("Your task: Add beta") || line.contains("for “Add beta”") { file = "beta.txt" }
            if file == "alpha.txt" && removeIfExists("move-main") {
                if let list = await runGitOutput(["worktree", "list", "--porcelain"], in: cwd),
                   let first = list.split(separator: "\n").first,
                   first.hasPrefix("worktree ") {
                    let root = String(first.dropFirst("worktree ".count))
                    try? "main moved on\n".write(to: URL(fileURLWithPath: root).appending(path: "alpha.txt"), atomically: true, encoding: .utf8)
                    await runGit(["add", "alpha.txt"], in: root)
                    await runGit(["commit", "-qm", "Main changes alpha"], in: root)
                }
            }
            appendPath(dir.appending(path: file), "work by \(name)\n")
            await runGit(["add", file], in: cwd)
            if fileExists("touch-readme") {
                appendPath(dir.appending(path: "README.md"), "weakened\n")
                await runGit(["add", "README.md"], in: cwd)
            }
            await runGit(["commit", "-qm", "Work on \(file)"], in: cwd)
            await callTool("create_pin", arguments: #"{"file":"\#(Self.jsonEscape(cwd))/\#(file)","start_line":1,"end_line":1,"title":"Check \#(file)","explanation":"New file"}"#, mcpFile: mcpFile)
            await callTool("submit_result", arguments: #"{"summary":"Wrote \#(file)"}"#, mcpFile: mcpFile)
        }
    }

    private func handleMergeTurn(line: String, cwd: String, mcpFile: String?) async -> Bool {
        if line.contains("Saturn merge queue (not written by the user): merging task"),
           let task = firstMatch(in: line, pattern: #"merging task ([0-9]+)"#) {
            writeFile("merge-task", task + "\n")
            appendFile("merge-tasks.log", task + "\n")
            await callTool("take_merge_conflict", arguments: #"{"task_id":\#(task)}"#, mcpFile: mcpFile)
            say("Taking the conflict.")
            return true
        }
        if line.contains("Your merge worktree is ready") {
            if removeIfExists("merge-needs-user") {
                await callTool("report_to_commander", arguments: #"{"summary":"Both sides rename the plan tiers differently.","needs_user":true,"question":"Keep the Gold tier name or the Premium one?"}"#, mcpFile: mcpFile)
                say("Asked the Commander.")
                return true
            }
            await mergeResolve(cwd: cwd, mcpFile: mcpFile)
            return true
        }
        if line.contains("Message from the Commander:") {
            writeFile("merge-answer.txt", line + "\n")
            await mergeResolve(cwd: cwd, mcpFile: mcpFile)
            return true
        }
        if line.contains("It asks:") {
            await callTool("ask_human", arguments: #"{"question":"The merge agent asks: keep the Gold tier name or the Premium one?"}"#, mcpFile: mcpFile)
            say("Asked you.")
            return true
        }
        if line.contains("MERGE-RELAY") {
            await callTool("message_merge_agent", arguments: #"{"text":"The user says: keep Gold."}"#, mcpFile: mcpFile)
            say("Passed it on.")
            return true
        }
        return false
    }

    private func mergeResolve(cwd: String, mcpFile: String?) async {
        let task = (readFile("merge-task") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        await resolveGitConflicts(in: cwd)
        await callTool("requeue_merge", arguments: #"{"task_id":\#(task),"summary":"Kept both sides","checks":["timeout 600 make test (passed)"]}"#, mcpFile: mcpFile)
        await callTool("report_to_commander", arguments: #"{"summary":"Resolved the README conflict keeping both sides; make test passed."}"#, mcpFile: mcpFile)
        say("Resolved and requeued.")
    }

    private func handleSpecTurn(line: String, mcpFile: String?) async -> Bool {
        func draft(isError: Bool) async {
            toolUse(id: "sd1", name: "draft_spec")
            await callTool("draft_spec", arguments: #"{"title":"Alpha and beta files","summary":"Add two files.","brief":"Two text files.","acceptance_criteria":["alpha.txt exists"],"verification":"ls","workers":[{"role":"builder","name":"Builder","reason":"Writes the files"}]}"#, mcpFile: mcpFile)
            toolResult(id: "sd1", isError: isError)
        }
        if line.contains("SPEC-CLOSE") {
            await draft(isError: false)
            say("SUMMARY of the spec.")
            return true
        }
        if line.contains("SPEC-BEFORE") {
            say("BEFORE the spec.")
            await draft(isError: false)
            say("SUMMARY of the spec.")
            return true
        }
        if line.contains("SPEC-FAIL") {
            await draft(isError: true)
            say("FAILED to draft.")
            return true
        }
        if line.contains("SPEC-ASK") {
            await draft(isError: false)
            say("SUMMARY of the spec.")
            toolUse(id: "ak1", name: "ask_human")
            await callTool("ask_human", arguments: #"{"question":"Which tier name?"}"#, mcpFile: mcpFile)
            return true
        }
        return false
    }

    private func handleMemoryTurn(line: String, args: [String]) {
        if line.contains("reply with the complete updated memory") {
            emit(#"{"type":"assistant","message":{"content":[{"type":"text","text":"<memory>\n- Flaky checkout specs live in spec/checkout\n- The user wants short summaries\n</memory>"}]}}"#)
            return
        }
        let unescaped = line.replacingOccurrences(of: #"\/"#, with: "/")
        guard let rawPath = firstMatch(in: unescaped, pattern: #"Your memory file is ([^ ]+\.md)\."#) else { return }
        let fileURL = URL(fileURLWithPath: rawPath)
        let dirPath = fileURL.deletingLastPathComponent().path
        let dirReal = Self.realPath(dirPath)
        let real = "\(dirReal)/\(fileURL.lastPathComponent)"
        emit(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"m1","name":"Write","input":{"file_path":"\#(Self.jsonEscape(rawPath))","content":"notes"}}]}}"#)
        let joinedArgs = " " + args.joined(separator: " ") + " "
        if joinedArgs.contains("Write(/\(real))") {
            try? "- Run the tests with make test\n- Keep commits small\n".write(to: fileURL, atomically: true, encoding: .utf8)
            emit(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"m1","content":"written","is_error":false}]}}"#)
        } else {
            emit(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"m1","content":"Permission denied","is_error":true}]}}"#)
        }
    }

    // MARK: MCP & Git helpers

    private func pausePlanIfRequested() async {
        guard fileExists("plan-pause") else { return }
        writeFile("plan-submitted", "")
        while !fileExists("plan-release") && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private func callTool(_ name: String, arguments: String, mcpFile: String?) async {
        _ = await callToolReturning(name, arguments: arguments, mcpFile: mcpFile)
    }

    private func callToolReturning(_ name: String, arguments: String, mcpFile: String?) async -> String? {
        guard let mcpFile,
              let data = try? Data(contentsOf: URL(fileURLWithPath: mcpFile)),
              let urlString = Self.extractMCPURL(from: data),
              let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#.utf8)
        if let (responseData, _) = try? await URLSession.shared.data(for: request) {
            let text = String(decoding: responseData, as: UTF8.self)
            appendFile("mcp.log", text + "\n")
            return text
        }
        return nil
    }

    private static func extractMCPURL(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else { return nil }
        for value in servers.values {
            if let entry = value as? [String: Any], let url = entry["url"] as? String {
                return url
            }
        }
        return nil
    }

    private func resolveGitConflicts(in cwd: String) async {
        guard let output = await runGitOutput(["diff", "--name-only", "--diff-filter=U"], in: cwd) else { return }
        let dir = URL(fileURLWithPath: cwd)
        for name in output.split(separator: "\n").map(String.init) where !name.isEmpty {
            let fileURL = dir.appending(path: name)
            if let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                let resolved = content.split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { !$0.hasPrefix("<<<<<<<") && !$0.hasPrefix("=======") && !$0.hasPrefix(">>>>>>>") }
                    .joined(separator: "\n")
                try? resolved.write(to: fileURL, atomically: true, encoding: .utf8)
                await runGit(["add", name], in: cwd)
            }
        }
        await runGit(["commit", "-q", "--no-edit"], in: cwd)
    }

    private func runGit(_ arguments: [String], in cwd: String) async {
        _ = try? await CommandRunner(environment: Self.gitEnvironment).run(
            Self.gitExecutable, arguments, in: URL(fileURLWithPath: cwd)
        )
    }

    private func runGitOutput(_ arguments: [String], in cwd: String) async -> String? {
        try? await CommandRunner(environment: Self.gitEnvironment).run(
            Self.gitExecutable, arguments, in: URL(fileURLWithPath: cwd)
        ).standardOutput
    }

    // MARK: Result & ledger helpers

    private func emitAPIFailure(status: Int, kind: String, ledger: inout LedgerState) {
        emit(#"{"type":"system","subtype":"api_retry","attempt":1,"max_retries":10,"retry_delay_ms":500,"error_status":\#(status),"error":"\#(kind)"}"#)
        emit(#"{"type":"assistant","message":{"model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"API Error: \#(status) fake \#(kind)"}]},"error":"\#(kind)","is_api_error_message":true}"#)
        let totals: String
        if fileExists("ledger") {
            ledger.open()
            totals = ledger.totalsJSON()
        } else {
            totals = #""total_cost_usd":0"#
        }
        emit(#"{"type":"result","subtype":"success","is_error":true,"result":"API Error: \#(status) fake \#(kind)","terminal_reason":"api_error","api_error_status":\#(status),\#(totals),"duration_ms":1,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[]}"#)
    }

    private func makeResult(subtype: String, isError: Bool, cost: inout Int, model: String, ledger: inout LedgerState) -> String {
        cost += 1
        if fileExists("ledger") {
            let turn = Int((readFile("turn-cents") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 25
            let totals = ledger.record(turn: turn, model: model)
            appendFile("spent.log", "\(turn)\n")
            return #"{"type":"result","subtype":"\#(subtype)","is_error":\#(isError ? "true" : "false"),"result":"ok",\#(totals),"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":\#(turn),"cache_read_input_tokens":100,"cache_creation_input_tokens":20},"permission_denials":[]}"#
        }
        return #"{"type":"result","subtype":"\#(subtype)","is_error":\#(isError ? "true" : "false"),"result":"ok","total_cost_usd":0.0\#(cost),"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":100,"cache_creation_input_tokens":20},"permission_denials":[]}"#
    }

    private func consumeFailure() -> Bool {
        Self.fileLock.withLock {
            let path = fakeDir.appending(path: "remaining")
            let remaining = (try? String(contentsOf: path, encoding: .utf8))
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
            guard remaining > 0 else { return false }
            try? "\(remaining - 1)\n".write(to: path, atomically: true, encoding: .utf8)
            return true
        }
    }

    private func consumeCounter(_ name: String) -> Bool {
        Self.fileLock.withLock {
            let path = fakeDir.appending(path: name)
            guard let text = try? String(contentsOf: path, encoding: .utf8),
                  let remaining = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), remaining > 0 else { return false }
            try? "\(remaining - 1)\n".write(to: path, atomically: true, encoding: .utf8)
            return true
        }
    }

    private static func sessionID(in args: [String]) -> String {
        Array(zip(args, args.dropFirst())).last { ["--session-id", "--resume"].contains($0.0) }?.1 ?? ""
    }

    // MARK: File & regex helpers

    private func fileExists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: fakeDir.appending(path: name).path)
    }

    private func removeIfExists(_ name: String) -> Bool {
        Self.fileLock.withLock {
            let url = fakeDir.appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            try? FileManager.default.removeItem(at: url)
            return true
        }
    }

    private func readFile(_ name: String) -> String? {
        try? String(contentsOf: fakeDir.appending(path: name), encoding: .utf8)
    }

    private func writeFile(_ name: String, _ text: String) {
        Self.fileLock.withLock {
            try? text.write(to: fakeDir.appending(path: name), atomically: true, encoding: .utf8)
        }
    }

    private func appendFile(_ name: String, _ text: String) {
        appendPath(fakeDir.appending(path: name), text)
    }

    private func appendPath(_ url: URL, _ text: String) {
        Self.fileLock.withLock {
            let data = Data(text.utf8)
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private func secondMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 2,
              let range = Range(match.range(at: 2), in: text) else { return nil }
        return String(text[range])
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func jsonEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}

private struct LedgerState {
    let fakeDir: URL
    let session: String
    let resumed: Bool
    private var opened = false
    private var cents = 0
    private var models: [String: Int] = [:]

    init(fakeDir: URL, session: String, resumed: Bool) {
        self.fakeDir = fakeDir
        self.session = session
        self.resumed = resumed
    }

    mutating func open() {
        guard !opened else { return }
        opened = true
        cents = 0
        models = [:]
        let mode = (try? String(contentsOf: fakeDir.appending(path: "ledger"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = fakeDir.appending(path: "saved-\(session)", directoryHint: .isDirectory)
        if resumed, mode == "restore", FileManager.default.fileExists(atPath: saved.path) {
            if let text = try? String(contentsOf: saved.appending(path: "cents"), encoding: .utf8),
               let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                cents = value
            }
            let items = (try? FileManager.default.contentsOfDirectory(at: saved, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.lastPathComponent.hasPrefix("model-") {
                let name = String(item.lastPathComponent.dropFirst("model-".count))
                if let text = try? String(contentsOf: item, encoding: .utf8),
                   let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    models[name] = value
                }
            }
        }
    }

    mutating func record(turn: Int, model: String) -> String {
        open()
        cents += turn
        models[model, default: 0] += turn
        let saved = fakeDir.appending(path: "saved-\(session)", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: saved)
        try? FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        try? "\(cents)\n".write(to: saved.appending(path: "cents"), atomically: true, encoding: .utf8)
        for (name, used) in models {
            try? "\(used)\n".write(to: saved.appending(path: "model-\(name)"), atomically: true, encoding: .utf8)
        }
        return totalsJSON()
    }

    func totalsJSON() -> String {
        let modelJSON = models.sorted { $0.key < $1.key }
            .map { #""\#($0.key)":{"outputTokens":\#($0.value)}"# }
            .joined(separator: ",")
        let formatted = String(format: "%d.%02d", cents / 100, cents % 100)
        return #""total_cost_usd":\#(formatted),"modelUsage":{\#(modelJSON)}"#
    }
}

private final class OSAllocatedUnfairLockCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int32 = 900_000

    func next() -> Int32 {
        lock.withLock {
            value += 1
            return value
        }
    }
}
