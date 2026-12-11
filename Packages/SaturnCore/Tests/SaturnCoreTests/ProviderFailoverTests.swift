import Foundation
import Testing
@testable import SaturnCore

@Suite("ProviderFailover")
struct ProviderFailoverUnitTests {
    @Test("Maps model tiers cleanly between Claude Code and Antigravity")
    func tierMappingBetweenProviders() {
        #expect(ProviderFailover.fallbackModel(from: "opus", to: .antigravity) == "agy:claude-opus-5-5-high")
        #expect(ProviderFailover.fallbackModel(from: "fable", to: .antigravity) == "agy:claude-opus-5-5-high")
        #expect(ProviderFailover.fallbackModel(from: "sonnet", to: .antigravity) == "agy:claude-sonnet-5-5-medium")
        #expect(ProviderFailover.fallbackModel(from: "haiku", to: .antigravity) == "agy:gemini-4-hydrogen-low")

        // When discovered Antigravity models only contain Gemini models, falls back to Gemini tier
        let geminiOnly = [
            AntigravityModels.option(slug: "gemini-4-neon-high", title: "Gemini 4 Neon (High)"),
            AntigravityModels.option(slug: "gemini-4-carbon-medium", title: "Gemini 4 Carbon (Medium)"),
            AntigravityModels.option(slug: "gemini-4-hydrogen-low", title: "Gemini 4 Hydrogen (Low)"),
        ]
        #expect(ProviderFailover.fallbackModel(from: "opus", to: .antigravity, availableAntigravityModels: geminiOnly) == "agy:gemini-4-neon-high")
        #expect(ProviderFailover.fallbackModel(from: "sonnet", to: .antigravity, availableAntigravityModels: geminiOnly) == "agy:gemini-4-carbon-medium")
        #expect(ProviderFailover.fallbackModel(from: "haiku", to: .antigravity, availableAntigravityModels: geminiOnly) == "agy:gemini-4-hydrogen-low")

        // Antigravity -> Claude Code
        #expect(ProviderFailover.fallbackModel(from: "agy:gemini-4-neon-high", to: .claude) == "opus")
        #expect(ProviderFailover.fallbackModel(from: "agy:claude-opus-5-5-high", to: .claude) == "opus")
        #expect(ProviderFailover.fallbackModel(from: "agy:gemini-pro-orchestrator-neon", to: .claude) == "opus")
        #expect(ProviderFailover.fallbackModel(from: "agy:gemini-4-carbon-medium", to: .claude) == "sonnet")
        #expect(ProviderFailover.fallbackModel(from: "agy:claude-sonnet-5-5-medium", to: .claude) == "sonnet")
        #expect(ProviderFailover.fallbackModel(from: "agy:gemini-4-hydrogen-low", to: .claude) == "haiku")
    }

    @Test("Detects subscription and rate limit error messages")
    func detectsLimitMessages() {
        #expect(ProviderFailover.isLimitMessage("You've hit your limit · resets 5pm"))
        #expect(ProviderFailover.isLimitMessage("RESOURCE_EXHAUSTED: Quota exceeded for quota metric"))
        #expect(ProviderFailover.isLimitMessage("HTTP 429 Too Many Requests"))
        #expect(ProviderFailover.isLimitMessage("rate_limit_error"))
        #expect(!ProviderFailover.isLimitMessage("Invalid API key"))
        #expect(!ProviderFailover.isLimitMessage("Syntax error in Swift file"))
    }

    @Test("Builds context handoff only when prior assistant replies exist")
    func handoffIncludesPriorConversationOnlyWhenNeeded() {
        let fresh = Transcript()
        let firstTurn = AgentTurn("Build the login page")
        let freshResult = ProviderFailover.handoffTurn(
            from: .claude, to: .antigravity, newModelTitle: "Claude Opus 5.5 (High)",
            transcript: fresh, currentTurn: firstTurn
        )
        #expect(freshResult.text == "Build the login page")

        var ongoing = Transcript()
        ongoing.apply(.userMessage("Inspect auth.swift"))
        ongoing.apply(.assistantText("auth.swift uses JWT tokens."))
        ongoing.apply(.userMessage("Now add refresh tokens"))
        let secondTurn = AgentTurn("Now add refresh tokens")
        let handedOff = ProviderFailover.handoffTurn(
            from: .claude, to: .antigravity, newModelTitle: "Claude Opus 5.5 (High)",
            transcript: ongoing, currentTurn: secondTurn
        )
        #expect(handedOff.text.contains("Claude Code reached its subscription limit"))
        #expect(handedOff.text.contains("auth.swift uses JWT tokens."))
        #expect(handedOff.text.contains("Now add refresh tokens"))
    }

    @Test("SystemAlert emits failoverActive when fallback subscription is ready, and rateLimited otherwise")
    func systemAlertReflectsFailoverStatus() {
        let resets = Date.now.addingTimeInterval(1800)
        let bothReady = EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.47"),
            claude: .found(path: URL(fileURLWithPath: "/usr/local/bin/claude"), version: "2.1"),
            provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true),
            agy: .found(path: URL(fileURLWithPath: "/usr/local/bin/agy"), version: "1.5")
        )

        // Claude at 100%, Antigravity healthy, autoFailover ON -> failoverActive
        let failoverAlerts = SystemAlert.detect(
            environment: bothReady,
            planUsage: PlanUsage(session: PlanUsageWindow(utilization: 100, resetsAt: resets)),
            projects: [], remoteErrors: [:], autoFailover: true
        )
        #expect(failoverAlerts == [.failoverActive(from: .claude, to: .antigravity, resetsAt: resets)])

        // autoFailover OFF -> rateLimited
        let disabledAlerts = SystemAlert.detect(
            environment: bothReady,
            planUsage: PlanUsage(session: PlanUsageWindow(utilization: 100, resetsAt: resets)),
            projects: [], remoteErrors: [:], autoFailover: false
        )
        #expect(disabledAlerts == [.rateLimited(resetsAt: resets)])

        // Antigravity limited, Claude ready -> failoverActive to Claude
        let agyLimited = SystemAlert.detect(
            environment: bothReady,
            planUsage: nil,
            projects: [], remoteErrors: [:], autoFailover: true,
            providerLimits: [AgentProvider.antigravity.rawValue: resets]
        )
        #expect(agyLimited == [.failoverActive(from: .antigravity, to: .claude, resetsAt: resets)])

        // Both limited -> rateLimited
        let bothLimited = SystemAlert.detect(
            environment: bothReady,
            planUsage: PlanUsage(session: PlanUsageWindow(utilization: 100, resetsAt: resets)),
            projects: [], remoteErrors: [:], autoFailover: true,
            providerLimits: [AgentProvider.antigravity.rawValue: resets]
        )
        #expect(bothLimited == [.rateLimited(resetsAt: resets)])
    }
}

@MainActor
@Suite(.serialized)
struct ProviderFailoverEndToEndTests {
    private func installFakeAgy(in directory: URL, mode: String, reply: String = "AGY_FALLBACK_OK") throws -> URL {
        let script = directory.appending(path: "fake-agy")
        let logFile = directory.appending(path: "agy-launches.log").path
        let inputLog = directory.appending(path: "agy-inputs.log").path
        let body = """
        #!/bin/sh
        echo "$@" >> "\(logFile)"
        read -r line
        echo "$line" >> "\(inputLog)"
        if [ "\(mode)" = "ratelimit" ]; then
            printf '{"event":"init","conversation_id":"agy-rl-1"}\\n'
            printf '{"event":"result","result":{"status":"ERROR","error":"RESOURCE_EXHAUSTED: Antigravity quota exceeded","duration_seconds":0.05}}\\n'
            exit 0
        fi
        printf '{"event":"init","conversation_id":"agy-ok-1"}\\n'
        printf '{"event":"step_update","step":{"index":0,"type":"agent_response","state":"DONE","agent_response":{"text":"\(reply)"}}}\\n'
        printf '{"event":"result","result":{"status":"SUCCESS","response":"\(reply)","duration_seconds":0.1,"usage":{"input_tokens":10,"output_tokens":5}}}\\n'
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    private func installFakeClaude(in directory: URL, mode: String, reply: String = "CLAUDE_FALLBACK_OK") throws -> URL {
        let script = directory.appending(path: "fake-claude-custom")
        let logFile = directory.appending(path: "claude-launches.log").path
        let body = """
        #!/bin/sh
        echo "$@" >> "\(logFile)"
        perm="default"
        is_stream=0
        prev=""
        for arg in "$@"; do
            if [ "$prev" = "--permission-mode" ]; then perm="$arg"; fi
            if [ "$arg" = "--input-format" ]; then is_stream=1; fi
            prev="$arg"
        done
        if [ "$is_stream" = "0" ]; then
            printf '{"result":"Chat Title"}\\n'
            exit 0
        fi
        read -r line
        if [ "\(mode)" = "ratelimit" ]; then
            printf '{"type":"system","subtype":"init","session_id":"c-rl","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"%s"}\\n' "$perm"
            printf '{"type":"assistant","error":"rate_limit","is_api_error_message":true,"message":{"content":[{"type":"text","text":"You have hit your limit - resets 5pm"}]}}\\n'
            printf '{"type":"result","subtype":"error","is_error":true,"result":"You have hit your limit","terminal_reason":"api_error","api_error_status":429,"total_cost_usd":0,"duration_ms":10,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[]}\\n'
            exit 0
        fi
        if [ "\(mode)" = "once_then_ratelimit" ]; then
            marker="\(directory.path)/claude-turn-done"
            if [ ! -f "$marker" ]; then
                touch "$marker"
                printf '{"type":"system","subtype":"init","session_id":"c-1","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"%s"}\\n' "$perm"
                printf '{"type":"assistant","message":{"content":[{"type":"text","text":"FIRST_CLAUDE_REPLY"}]}}\\n'
                printf '{"type":"result","subtype":"success","is_error":false,"result":"FIRST_CLAUDE_REPLY","total_cost_usd":0.01,"duration_ms":10,"usage":{"input_tokens":5,"output_tokens":5},"permission_denials":[]}\\n'
                exit 0
            fi
            printf '{"type":"system","subtype":"init","session_id":"c-1","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"%s"}\\n' "$perm"
            printf '{"type":"assistant","error":"rate_limit","is_api_error_message":true,"message":{"content":[{"type":"text","text":"API Error: 429 rate_limit"}]}}\\n'
            printf '{"type":"result","subtype":"error","is_error":true,"result":"API Error: 429 rate_limit","terminal_reason":"api_error","api_error_status":429,"total_cost_usd":0,"duration_ms":10,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[]}\\n'
            exit 0
        fi
        printf '{"type":"system","subtype":"init","session_id":"c-ok","model":"opus","cwd":".","apiKeySource":"none","permissionMode":"%s"}\\n' "$perm"
        printf '{"type":"assistant","message":{"content":[{"type":"text","text":"\(reply)"}]}}\\n'
        printf '{"type":"result","subtype":"success","is_error":false,"result":"\(reply)","total_cost_usd":0.01,"duration_ms":10,"usage":{"input_tokens":5,"output_tokens":5},"permission_denials":[]}\\n'
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }

    @Test("Claude rate limit automatically switches a Commander chat to Antigravity and completes the turn")
    func claudeLimitFailsOverToAntigravity() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installFakeClaude(in: harness.bin, mode: "ratelimit")
        harness.runtime.agyExecutable = try installFakeAgy(in: harness.bin, mode: "ok", reply: "AGY_SAVED_THE_DAY")
        harness.runtime.autoFailover = true

        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.pollInterval = .milliseconds(15)
        let engine = RunEngine(database: harness.database, driver: driver)
        let chat = ChatSession(runtime: harness.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("Ship the feature", in: harness.project, chatModel: "opus", kind: .task)
        let session = try #require(chat.ownerSession(for: created))
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .idle && !session.isRunning && !session.isQueued
        }

        #expect(session.agent.model == "agy:claude-opus-5-5-high")
        #expect(harness.runtime.isProviderLimited(.claude))
        #expect(!harness.runtime.isProviderLimited(.antigravity))

        let storedChat = try #require(try harness.database.task(id: created.id!))
        #expect(storedChat.chatModel == "agy:claude-opus-5-5-high")

        let messages = try harness.database.chatMessages(taskId: created.id!)
        #expect(messages.contains { $0.kind == .agent && $0.text == "AGY_SAVED_THE_DAY" })
        #expect(messages.contains { $0.kind == .note && $0.text.contains("automatically switched to Antigravity") })

        let notices = session.transcript.entries.compactMap { entry -> SaturnNotice? in
            if case .notice(let notice, _) = entry.content { return notice }
            return nil
        }
        #expect(notices.contains(.providerSwitched))
    }

    @Test("Antigravity quota error automatically switches to Claude Code and completes the turn")
    func antigravityLimitFailsOverToClaude() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.agyExecutable = try installFakeAgy(in: harness.bin, mode: "ratelimit")
        harness.runtime.claudeExecutable = try installFakeClaude(in: harness.bin, mode: "ok", reply: "CLAUDE_SAVED_THE_DAY")
        harness.runtime.autoFailover = true

        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.pollInterval = .milliseconds(15)
        let engine = RunEngine(database: harness.database, driver: driver)
        let chat = ChatSession(runtime: harness.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("Review the PR", in: harness.project, chatModel: "agy:gemini-4-neon-high", kind: .task)
        let session = try #require(chat.ownerSession(for: created))
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .idle && !session.isRunning && !session.isQueued
        }

        #expect(session.agent.model == "opus")
        #expect(harness.runtime.isProviderLimited(.antigravity))
        #expect(!harness.runtime.isProviderLimited(.claude))

        let messages = try harness.database.chatMessages(taskId: created.id!)
        #expect(messages.contains { $0.kind == .agent && $0.text == "CLAUDE_SAVED_THE_DAY" })
        #expect(messages.contains { $0.kind == .note && $0.text.contains("automatically switched to Claude Code") })
    }

    @Test("Proactive failover skips a known-limited subscription without launching it")
    func proactiveFailoverSkipsLimitedProvider() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installFakeClaude(in: harness.bin, mode: "ok", reply: "SHOULD_NOT_RUN")
        harness.runtime.agyExecutable = try installFakeAgy(in: harness.bin, mode: "ok", reply: "PROACTIVE_AGY")
        harness.runtime.autoFailover = true
        harness.runtime.markProviderLimited(.claude, until: Date.now.addingTimeInterval(600), reason: "Plan at 100%")

        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.pollInterval = .milliseconds(15)
        let engine = RunEngine(database: harness.database, driver: driver)
        let chat = ChatSession(runtime: harness.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("Draft spec", in: harness.project, chatModel: "sonnet", kind: .task)
        let session = try #require(chat.ownerSession(for: created))
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .idle && !session.isRunning && !session.isQueued
        }

        #expect(session.agent.model == "agy:claude-sonnet-5-5-medium")
        let claudeLogPath = harness.bin.appending(path: "claude-launches.log").path
        #expect(!FileManager.default.fileExists(atPath: claudeLogPath))
        let messages = try harness.database.chatMessages(taskId: created.id!)
        #expect(messages.contains { $0.kind == .agent && $0.text == "PROACTIVE_AGY" })
    }

    @Test("Mid-conversation failover passes recent context to the fallback subscription")
    func midConversationFailoverCarriesContext() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installFakeClaude(in: harness.bin, mode: "once_then_ratelimit")
        harness.runtime.agyExecutable = try installFakeAgy(in: harness.bin, mode: "ok", reply: "CONTINUED_ON_AGY")
        harness.runtime.autoFailover = true

        let driver = AgentWorkflowDriver(runtime: harness.runtime)
        driver.pollInterval = .milliseconds(15)
        let engine = RunEngine(database: harness.database, driver: driver)
        let chat = ChatSession(runtime: harness.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("First message", in: harness.project, chatModel: "opus", kind: .task)
        let session = try #require(chat.ownerSession(for: created))
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .idle && !session.isRunning
        }
        #expect(session.agent.model == "opus")

        try await chat.send("Follow-up question", to: created, in: harness.project)
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.model == "agy:claude-opus-5-5-high" && session.agent.status == .idle && !session.isRunning
        }

        let inputLog = try String(contentsOf: harness.bin.appending(path: "agy-inputs.log"), encoding: .utf8)
        #expect(inputLog.contains("FIRST_CLAUDE_REPLY"))
        #expect(inputLog.contains("Follow-up question"))
    }

    @Test("When both subscriptions are limited, falls back to standard cooldown without looping")
    func bothLimitedFallsBackToCooldown() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.claudeExecutable = try installFakeClaude(in: harness.bin, mode: "ratelimit")
        harness.runtime.agyExecutable = try installFakeAgy(in: harness.bin, mode: "ratelimit")
        harness.runtime.apiRetryDelays = [.milliseconds(60)]
        harness.runtime.providerLimitCooldown = .seconds(30)
        harness.runtime.autoFailover = true

        let session = try await harness.spawn()
        try await waitUntil(timeout: .seconds(10)) {
            session.agent.status == .failed
        }
        #expect(harness.runtime.isProviderLimited(.claude))
        #expect(harness.runtime.isProviderLimited(.antigravity))
    }
}
