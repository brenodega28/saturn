import Foundation
import Testing
@testable import SaturnCore

@Suite("CostOptimizations")
struct CostOptimizationUnitTests {
    @Test("ClaudeEvent parses assistant context usage and Transcript tracks it per session")
    func parsesAndTracksContextTokens() {
        let init1 = #"{"type":"system","subtype":"init","session_id":"s1","model":"opus","cwd":"."}"#
        let turn1 = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"}],"usage":{"input_tokens":120,"cache_read_input_tokens":140000,"cache_creation_input_tokens":15000}}}"#
        let init2 = #"{"type":"system","subtype":"init","session_id":"s2","model":"opus","cwd":"."}"#
        let turn2 = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Fresh"}],"usage":{"input_tokens":50,"cache_read_input_tokens":12000,"cache_creation_input_tokens":4000}}}"#

        let events = ClaudeEvent.parse(line: turn1)
        #expect(events.contains(.contextUsage(155_120)))

        var transcript = Transcript(lines: [init1, turn1])
        #expect(transcript.lastContextTokens == 155_120)

        for event in ClaudeEvent.parse(line: init2) { transcript.apply(event) }
        #expect(transcript.lastContextTokens == 0)

        for event in ClaudeEvent.parse(line: turn2) { transcript.apply(event) }
        #expect(transcript.lastContextTokens == 16_050)
    }

    @Test("ContextRollover wraps recent exchanges and formats token summary")
    func contextRolloverBuildsContinuityHandoff() {
        var transcript = Transcript()
        transcript.apply(.userMessage("How is merge queue wired?"))
        transcript.apply(.assistantText("MergeQueue serializes merges per project."))
        let next = AgentTurn("Now add a timeout")

        let rolled = ContextRollover.handoffTurn(transcript: transcript, currentTurn: next, previousTokens: 162_500)
        #expect(rolled.text.contains("previous context reached 162k"))
        #expect(rolled.text.contains("MergeQueue serializes merges per project."))
        #expect(rolled.text.contains("Now add a timeout"))
        #expect(ContextRollover.summary(previousTokens: 162_500) == "Started a fresh session to keep context lean (was 162k tokens).")
    }

    @Test("Saturn repo .saturn/checks.yaml and workflows load with zero errors")
    func repoChecksAndWorkflowsValidate() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let config = ProjectConfigLoader.load(repository: repoRoot)
        #expect(config.issues.isEmpty)
        let checks = try #require(config.checks)
        #expect(checks.checks.contains { $0.name == "changed-areas" })
        for name in ["saturn-delivery", "small-task", "feature-delivery"] {
            let wf = try #require(config.workflow(name))
            #expect(wf.step("checks")?.type == .check)
            #expect(wf.step("build")?.next == "checks")
            #expect(wf.step("checks")?.next == "review")
        }
    }
}

@MainActor
@Suite(.serialized)
struct CostOptimizationEndToEndTests {
    private func installContextReportingClaude(in directory: URL, reportedCacheRead: Int) throws -> URL {
        let script = directory.appending(path: "fake-claude-context")
        let logFile = directory.appending(path: "claude-launches.log").path
        let inputLog = directory.appending(path: "claude-inputs.log").path
        let body = """
        #!/bin/sh
        session="ctx-new"
        mode="unknown"
        perm="default"
        prev=""
        for arg in "$@"; do
            if [ "$prev" = "--session-id" ]; then session="$arg"; mode="new"; fi
            if [ "$prev" = "--resume" ]; then session="$arg"; mode="resume"; fi
            if [ "$prev" = "--permission-mode" ]; then perm="$arg"; fi
            prev="$arg"
        done
        echo "LAUNCH mode=$mode session=$session" >> "\(logFile)"
        read -r line
        echo "$line" >> "\(inputLog)"
        printf '{"type":"system","subtype":"init","session_id":"%s","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"%s"}\\n' "$session" "$perm"
        printf '{"type":"assistant","message":{"content":[{"type":"text","text":"REPLY_FOR_%s"}],"usage":{"input_tokens":100,"cache_read_input_tokens":%d,"cache_creation_input_tokens":500}}}\\n' "$session" \(reportedCacheRead)
        printf '{"type":"result","subtype":"success","is_error":false,"result":"REPLY_FOR_%s","total_cost_usd":0.05,"duration_ms":10,"usage":{"input_tokens":100,"output_tokens":20,"cache_read_input_tokens":%d,"cache_creation_input_tokens":500},"permission_denials":[]}\\n' "$session" \(reportedCacheRead)
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func installCountingRateLimitClaude(in directory: URL, allowAfterFile: URL? = nil) throws -> URL {
        let script = directory.appending(path: "fake-claude-rl")
        let countFile = directory.appending(path: "claude-count.log").path
        let gateCheck = allowAfterFile.map {
            """
            if [ -f "\($0.path)" ]; then
                printf '{"type":"system","subtype":"init","session_id":"c-ok","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"default"}\\n'
                printf '{"type":"assistant","message":{"content":[{"type":"text","text":"OK_AFTER_LIMIT"}]}}\\n'
                printf '{"type":"result","subtype":"success","is_error":false,"result":"OK_AFTER_LIMIT","total_cost_usd":0.01,"duration_ms":10,"usage":{"input_tokens":5,"output_tokens":5},"permission_denials":[]}\\n'
                exit 0
            fi
            """
        } ?? ""
        let body = """
        #!/bin/sh
        echo x >> "\(countFile)"
        read -r line
        \(gateCheck)
        printf '{"type":"system","subtype":"init","session_id":"c-rl","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"default"}\\n'
        printf '{"type":"assistant","error":"rate_limit","is_api_error_message":true,"message":{"content":[{"type":"text","text":"You have hit your limit"}]}}\\n'
        printf '{"type":"result","subtype":"error","is_error":true,"result":"You have hit your limit","terminal_reason":"api_error","api_error_status":429,"total_cost_usd":0,"duration_ms":10,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[]}\\n'
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func installCountingRateLimitAgy(in directory: URL) throws -> URL {
        let script = directory.appending(path: "fake-agy-rl")
        let countFile = directory.appending(path: "agy-count.log").path
        let body = """
        #!/bin/sh
        echo x >> "\(countFile)"
        read -r line
        printf '{"event":"init","conversation_id":"agy-rl"}\\n'
        printf '{"event":"result","result":{"status":"ERROR","error":"RESOURCE_EXHAUSTED: Quota exceeded","duration_seconds":0.02}}\\n'
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    @Test("Commander automatically rolls over to a fresh session once context exceeds limit")
    func commanderRollsOverContextWhenThresholdReached() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installContextReportingClaude(in: harness.bin, reportedCacheRead: 160_000)
        harness.runtime.chatOwnerContextLimit = 150_000

        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        let engine = RunEngine(database: harness.database, driver: driver)
        let chat = ChatSession(runtime: harness.runtime, engine: engine, driver: driver)

        let main = try harness.database.ensureMainChat(projectId: harness.project.id!)
        try await chat.send("First commander message", to: main, in: harness.project)
        let session = try #require(chat.ownerSession(for: main))
        try await waitUntil(timeout: .seconds(10)) { session.agent.status == .idle && !session.isRunning }
        let firstSessionID = try #require(session.agent.sessionId)
        #expect(session.lastContextTokens >= 160_000)

        try await chat.send("Second commander message", to: main, in: harness.project)
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .idle && !session.isRunning && session.agent.sessionId != firstSessionID
        }

        let launches = try String(contentsOf: harness.bin.appending(path: "claude-launches.log"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
            .filter { $0.contains("mode=new") || $0.contains("mode=resume") }
        #expect(launches.count == 2)
        #expect(launches[0].contains("mode=new"))
        #expect(launches[1].contains("mode=new"))

        let inputs = try String(contentsOf: harness.bin.appending(path: "claude-inputs.log"), encoding: .utf8)
        #expect(inputs.contains("Saturn started a fresh session to keep context lean"))
        #expect(inputs.contains("Second commander message"))
    }

    @Test("Bloated builder starts a fresh session on review loopback with branch diff handoff")
    func bloatedBuilderStartsFreshSessionOnLoopBack() async throws {
        let setup = try await WorkflowDriverTests().makeSetup()
        defer { setup.harness.cleanUp() }
        // Setting builderReworkContextLimit = 0 exercises the fresh-session loopback path deterministically.
        setup.harness.runtime.builderReworkContextLimit = 0
        try "".write(to: setup.harness.bin.appending(path: "reject"), atomically: true, encoding: .utf8)

        let run = try WorkflowDriverTests().startRun(setup)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .planApproval)
        let planStep = try setup.harness.database.runSteps(runId: run.id!).first { $0.stepId == "plan" }
        let plan = try #require(planStep?.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.plan)
        try setup.engine.approvePlan(run, plan: plan)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .approval, timeout: .seconds(60))

        let agents = try setup.harness.database.agents(inProject: setup.project.id!).filter { $0.runId == run.id }
        let alphaBuilder = try #require(agents.first { $0.planTaskId != nil && $0.task == "Add alpha" })
        let alphaLaunches = setup.harness.launches().filter { $0.contains("You are \(alphaBuilder.name),") }
        #expect(alphaLaunches.count == 2)
        #expect(alphaLaunches.allSatisfy { $0.contains("--session-id") && !$0.contains("--resume") })
        let alphaTranscript = try String(contentsOf: setup.harness.runtime.paths.transcript(alphaBuilder.id!), encoding: .utf8)
        #expect(alphaTranscript.contains("This is a fresh session to keep context small"))
        #expect(alphaTranscript.contains("git diff"))
    }

    @Test("Rate-limited session does not ping-pong infinitely when provider limit expires during retries")
    func rateLimitDoesNotPingPongBetweenProviders() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installCountingRateLimitClaude(in: harness.bin)
        harness.runtime.agyExecutable = try installCountingRateLimitAgy(in: harness.bin)
        harness.runtime.autoFailover = true
        // Provider limit expires BEFORE apiRetryDelays so the old code would ping-pong forever.
        harness.runtime.providerLimitCooldown = .milliseconds(50)
        harness.runtime.apiRetryDelays = [.milliseconds(120), .milliseconds(120)]

        let session = try await harness.spawn()
        try await waitUntil(timeout: .seconds(10)) { session.agent.status == .failed }

        let claudeCount = (try? String(contentsOf: harness.bin.appending(path: "claude-count.log"), encoding: .utf8))?
            .split(separator: "\n").count ?? 0
        let agyCount = (try? String(contentsOf: harness.bin.appending(path: "agy-count.log"), encoding: .utf8))?
            .split(separator: "\n").count ?? 0
        // 1 initial Claude hit -> 1 failover to Antigravity + 2 bounded retries = 3 Antigravity attempts max, NEVER bouncing back to Claude.
        #expect(claudeCount == 1)
        #expect(agyCount == 3)
    }

    @Test("Queued sessions stay paused while provider is limited with no fallback, then run once limit lifts")
    func providerLimitQueuesNewTurnsUntilLimitClears() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        let allowFile = harness.bin.appending(path: "allow")
        harness.runtime.claudeExecutable = try installCountingRateLimitClaude(in: harness.bin, allowAfterFile: allowFile)
        harness.runtime.autoFailover = false
        harness.runtime.markProviderLimited(.claude, until: Date.now.addingTimeInterval(60), reason: "Limit hit")

        let session = try await harness.spawn()
        try await Task.sleep(for: .milliseconds(250))
        #expect(session.isQueued)
        #expect(session.retryingAt != nil)
        #expect(!FileManager.default.fileExists(atPath: harness.bin.appending(path: "claude-count.log").path))

        try "ok".write(to: allowFile, atomically: true, encoding: .utf8)
        harness.runtime.clearProviderLimit(.claude)
        try await waitUntil(timeout: .seconds(10)) { session.agent.status == .idle && !session.isRunning && !session.isQueued }
        let count = try String(contentsOf: harness.bin.appending(path: "claude-count.log"), encoding: .utf8)
            .split(separator: "\n").count
        #expect(count == 1)
    }

    @Test("Consecutive provider limits escalate cooldown and reset after a successful turn")
    func providerLimitCooldownEscalatesAndResets() {
        let now = Date.now
        let db = try! AppDatabase.inMemory()
        let paths = AppPaths(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let runtime = AgentRuntime(database: db, paths: paths, secrets: InMemorySecretStore(), providerMode: nil)
        runtime.providerLimitCooldown = .seconds(60)

        runtime.markProviderLimited(.claude, now: now)
        let first = runtime.activeLimit(for: .claude, at: now)?.until.timeIntervalSince(now) ?? 0
        #expect(abs(first - 60) < 1)

        // Second limit after first expired escalates to 2x (120s).
        let later = now.addingTimeInterval(65)
        runtime.markProviderLimited(.claude, now: later)
        let second = runtime.activeLimit(for: .claude, at: later)?.until.timeIntervalSince(later) ?? 0
        #expect(abs(second - 120) < 1)

        // After a successful turn, streak resets back to 1x (60s).
        runtime.noteProviderSucceeded(.claude)
        let evenLater = later.addingTimeInterval(130)
        runtime.markProviderLimited(.claude, now: evenLater)
        let reset = runtime.activeLimit(for: .claude, at: evenLater)?.until.timeIntervalSince(evenLater) ?? 0
        #expect(abs(reset - 60) < 1)
    }
}
