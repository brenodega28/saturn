import Foundation
import Testing
@testable import SaturnCore

@Suite struct AntigravityModelsTests {
    @Test func parsesLiveAgyModelsOutputWithSpinnerFrames() {
        let sample = """
        \r⠋ Fetching available models...\r⠙ Fetching available models...\rgemini-4-neon-high             Gemini 4 Neon (High)
        gemini-4-neon-xhigh            Gemini 4 Neon (XHigh)
        gemini-pro-orchestrator-neon   Orchestrator (Neon)
        claude-opus-5-5-high           Claude Opus 5.5 (High)
        gemini-4-neon-high             Gemini 4 Neon (High)
        """
        let parsed = AntigravityModels.parse(sample)
        #expect(parsed.map(\.id) == [
            "agy:gemini-4-neon-high",
            "agy:gemini-4-neon-xhigh",
            "agy:gemini-pro-orchestrator-neon",
            "agy:claude-opus-5-5-high",
        ])

        let piped = "gemini-4-neon-high\tGemini 4 Neon (High)\ngemini-pro-orchestrator-neon\tOrchestrator (Neon)\n"
        #expect(AntigravityModels.parse(piped).map(\.id) == ["agy:gemini-4-neon-high", "agy:gemini-pro-orchestrator-neon"])
        #expect(parsed.map(\.title) == [
            "Gemini 4 Neon (High)",
            "Gemini 4 Neon (XHigh)",
            "Orchestrator (Neon)",
            "Claude Opus 5.5 (High)",
        ])
        #expect(parsed[2].detail == "Planner + executor")
        #expect(parsed.allSatisfy { $0.providerID == ModelCatalog.antigravityProviderID })
    }

    @Test func providersUseDiscoveredModelsWhenAvailable() throws {
        let discovered = [
            AntigravityModels.option(slug: "gemini-5-nova-high", title: "Gemini 5 Nova (High)"),
        ]
        let providers = ModelCatalog.providers(antigravityModels: discovered)
        let agy = try #require(providers.first { $0.id == ModelCatalog.antigravityProviderID })
        #expect(agy.models == discovered)
        #expect(ModelCatalog.title(for: "agy:gemini-5-nova-high", in: providers) == "Gemini 5 Nova (High)")
        #expect(ModelCatalog.cliModelName(for: "agy:gemini-5-nova-high") == "gemini-5-nova-high")
        #expect(!ModelCatalog.supportsEffort("agy:gemini-5-nova-high"))
        #expect(ModelCatalog.supportsEffort("opus"))
    }
}

@Suite struct AntigravityEventAndTranscriptTests {
    @Test func parsesStreamingSessionToolCallsAndResult() {
        let lines = [
            #"{"event":"init","conversation_id":"conv-123","init":{"model":"gemini-4-neon-high","cwd":"/tmp/repo","permission_mode":"always-proceed"}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":0,"state":"DONE","step_type":"user_input"}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":1,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"swift test"}}}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":1,"state":"DONE","step_type":"tool","tool_name":"run_command","duration_seconds":0.4,"tool_info":{"name":"run_command","parameters":{"CommandLine":"swift test"},"output":"ok\n"}}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":2,"state":"DONE","step_type":"tool","tool_name":"edit_file","tool_info":{"name":"edit_file","parameters":{"Path":"/tmp/repo/App.swift","Target":"old","Replacement":"new"},"output":"edited"}}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":3,"state":"ACTIVE","step_type":"agent_response","text_delta":"All "}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":3,"state":"DONE","step_type":"agent_response","text_delta":"done."}}"#,
            #"{"event":"result","result":{"conversation_id":"conv-123","status":"SUCCESS","response":"All done.","duration_seconds":1.5,"num_turns":1,"usage":{"input_tokens":120,"output_tokens":15,"thinking_tokens":5,"cache_read_tokens":40,"total_tokens":135}}}"#,
        ]

        var transcript = Transcript()
        for line in lines {
            for event in ClaudeEvent.parse(line: line) {
                transcript.apply(event)
            }
        }

        #expect(transcript.session?.sessionID == "conv-123")
        #expect(transcript.session?.model == "gemini-4-neon-high")
        let tools = transcript.entries.compactMap { entry -> ToolActivity? in
            if case .tool(let tool) = entry.content { return tool }
            return nil
        }
        #expect(tools.count == 2)
        #expect(tools[0].name == "run_command")
        #expect(tools[0].target(relativeTo: "/tmp/repo") == "swift test")
        #expect(tools[0].result == "ok\n")
        #expect(tools[1].name == "edit_file")
        #expect(tools[1].target(relativeTo: "/tmp/repo") == "App.swift")
        #expect(tools[1].diff?.contains { $0.kind == .added && $0.text == "new" } == true)

        let replies = transcript.entries.compactMap { entry -> String? in
            if case .assistant(let text) = entry.content { return text }
            return nil
        }
        #expect(replies == ["All done."])

        let finished = transcript.entries.compactMap { entry -> TurnResult? in
            if case .turnFinished(let result) = entry.content { return result }
            return nil
        }
        #expect(finished.count == 1)
        #expect(finished[0].usage == TokenUsage(input: 120, output: 15, cacheRead: 40, cacheWrite: 0))
        #expect(finished[0].durationMS == 1500)
    }

    @Test func parsesErrorResultAsAPIError() {
        let line = #"{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"authentication required: run agy login","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0}}}"#
        let events = ClaudeEvent.parse(line: line)
        #expect(events.contains { event in
            if case .apiError(let error) = event {
                return error.kind == "authentication_failed" && !error.isTransient
            }
            return false
        })
    }
}

@Suite struct AntigravityLaunchAndHookTests {
    @Test func launchArgumentsAndConfigDirectoryAreConfiguredCleanly() throws {
        let temp = FileManager.default.temporaryDirectory.appending(path: "saturn-agy-cfg-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)

        let endpoint = MCPEndpoint(
            agentID: 7,
            token: "tok-123",
            url: URL(string: "http://127.0.0.1:4567/mcp/tok-123")!,
            tools: [.submitResult, .askHuman]
        )
        let hookURL = URL(string: "http://127.0.0.1:4567/hooks/tok-123")!
        let configDir = try AntigravityLaunch.prepareConfigDirectory(
            at: temp,
            systemPrompt: "Call `mcp__saturn__submit_result` when done.",
            mcpEndpoint: endpoint,
            hookURL: hookURL,
            hasChecks: true,
            hasProtectedPaths: true,
            policy: PermissionPolicy(profile: PermissionsConfig().resolve(for: .builder), readOnly: false),
            mode: .auto
        )

        let ruleText = try String(contentsOf: configDir.appending(path: ".agents/rules/saturn.md"), encoding: .utf8)
        #expect(ruleText.contains("trigger: always_on"))
        #expect(ruleText.contains("mcp_saturn_submit_result"))
        #expect(!ruleText.contains("mcp__saturn__"))

        let mcpJSON = try #require(JSONValue.parse(try String(contentsOf: configDir.appending(path: ".agents/mcp_config.json"), encoding: .utf8)))
        #expect(mcpJSON["mcpServers"]?["saturn"]?["serverUrl"]?.string == "http://127.0.0.1:4567/mcp/tok-123")
        #expect(mcpJSON["mcpServers"]?["saturn"]?["tools"]?["submit_result"]?["eager"]?.bool == true)

        let hooksJSON = try #require(JSONValue.parse(try String(contentsOf: configDir.appending(path: ".agents/hooks.json"), encoding: .utf8)))
        #expect(hooksJSON["saturn"]?["PreToolUse"] != nil)
        #expect(hooksJSON["saturn"]?["Stop"] != nil)

        let launch = ClaudeLaunch(
            executable: URL(filePath: "/usr/local/bin/agy"),
            worktree: temp,
            session: .resume("conv-abc"),
            model: "agy:claude-opus-5-5-high",
            systemPrompt: "sys",
            environment: [:],
            provider: .antigravity,
            hooks: .object(["PreToolUse": .array([])]),
            mode: .auto,
            agyConfigDirectory: configDir
        )
        let args = launch.arguments
        #expect(args.contains("--input-format"))
        #expect(args.contains("stream-json"))
        #expect(args.contains("--model"))
        #expect(args.contains("claude-opus-5-5-high"))
        #expect(args.contains("--conversation"))
        #expect(args.contains("conv-abc"))
        #expect(args.contains("--add-dir"))
        #expect(args.contains("--dangerously-skip-permissions"))
    }

    @Test func hookTranslationNormalizesAntigravityToolsAndResponses() {
        let input = JSONValue.object([
            "hookEventName": .string("PreToolUse"),
            "cwd": .string("/tmp/work"),
            "toolCall": .object([
                "id": .string("t1"),
                "name": .string("run_command"),
                "args": .object(["CommandLine": .string("git push origin main")]),
            ]),
        ])
        let normalized = AgentRuntime.normalizeAntigravityHookInput(event: "PreToolUse", input: input)
        #expect(normalized["hook_event_name"]?.string == "PreToolUse")
        #expect(normalized["tool_name"]?.string == "Bash")
        #expect(normalized["tool_input"]?["command"]?.string == "git push origin main")

        let claudeDenial = AgentRuntime.decision("deny", reason: "Blocked push")
        let agyDenial = AgentRuntime.translateAntigravityHookResponse(event: "PreToolUse", response: claudeDenial)
        #expect(agyDenial["decision"]?.string == "deny")
        #expect(agyDenial["reason"]?.string == "Blocked push")

        let stopBlock = JSONValue.object(["decision": .string("block"), "reason": .string("Tests fail")])
        let agyStop = AgentRuntime.translateAntigravityHookResponse(event: "Stop", response: stopBlock)
        #expect(agyStop["decision"]?.string == "continue")
        #expect(agyStop["reason"]?.string == "Tests fail")
    }
}

@MainActor
@Suite(.serialized) struct AntigravityEndToEndTests {
    static let fakeAgyScript = #"""
    case "$1" in
      --version)
        echo "1.5.28"
        exit 0
        ;;
      login)
        if [ "$2" = "--status" ]; then
          if [ -f "$FAKE_DIR/agy-logged-out" ]; then
            echo "Not signed in."
            exit 1
          fi
          echo "Signed in as dev@example.com (Google OAuth)."
          exit 0
        fi
        if [ -f "$FAKE_DIR/agy-login-sleep" ]; then
          sleep "$(cat "$FAKE_DIR/agy-login-sleep")"
        fi
        if [ -f "$FAKE_DIR/agy-login-fail" ]; then
          echo "OAuth cancelled in browser" >&2
          exit 1
        fi
        rm -f "$FAKE_DIR/agy-logged-out"
        echo "Signed in as dev@example.com (Google OAuth)."
        exit 0
        ;;
      logout)
        if [ -f "$FAKE_DIR/agy-logout-fail" ]; then
          echo "Logout failed" >&2
          exit 1
        fi
        touch "$FAKE_DIR/agy-logged-out"
        echo "Signed out."
        exit 0
        ;;
      models)
        if [ -f "$FAKE_DIR/agy-logged-out" ]; then
          echo "authentication required: run agy login" >&2
          exit 1
        fi
        printf 'gemini-4-neon-high             Gemini 4 Neon (High)\n'
        printf 'gemini-4-hydrogen-low          Gemini 4 Hydrogen (Low)\n'
        printf 'gemini-pro-orchestrator-neon   Orchestrator (Neon)\n'
        printf 'claude-opus-5-5-high           Claude Opus 5.5 (High)\n'
        exit 0
        ;;
    esac
    case " $* " in
      *" --output-format text "*)
        printf '%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" >> "$FAKE_DIR/agy-titles.log"
        echo "Antigravity Generated Title"
        exit 0
        ;;
    esac
    model="gemini-4-neon-high"
    conv="agy-conv-42"
    add_dir=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--model" ]; then model="$arg"; fi
      if [ "$prev" = "--conversation" ]; then conv="$arg"; fi
      if [ "$prev" = "--add-dir" ] && [ -f "$arg/.agents/mcp_config.json" ]; then add_dir="$arg"; fi
      prev="$arg"
    done
    printf '%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" >> "$FAKE_DIR/agy-args.log"
    printf '{"event":"init","conversation_id":"%s","init":{"model":"%s","cwd":"%s","permission_mode":"always-proceed"}}\n' "$conv" "$model" "$(pwd)"
    while IFS= read -r line; do
      printf '%s\n' "$line" >> "$FAKE_DIR/agy-stdin.log"
      if [ -n "$add_dir" ] && printf '%s' "$line" | grep -q 'CALL-RESULT'; then
        url=$(sed -E 's/.*"serverUrl":"([^"]+)".*/\1/' "$add_dir/.agents/mcp_config.json" | sed 's#\\/#/#g')
        payload='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"submit_result","arguments":{"summary":"Built via Antigravity"}}}'
        curl -s -X POST -H 'Content-Type: application/json' --data "$payload" "$url" >> "$FAKE_DIR/agy-mcp.log"
        echo >> "$FAKE_DIR/agy-mcp.log"
      fi
      printf '{"event":"step_update","step_update":{"conversation_id":"%s","step_index":1,"state":"ACTIVE","step_type":"agent_response","text_delta":"Hello from "}}\n' "$conv"
      printf '{"event":"step_update","step_update":{"conversation_id":"%s","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"Antigravity!"}}\n' "$conv"
      printf '{"event":"result","result":{"conversation_id":"%s","status":"SUCCESS","response":"Hello from Antigravity!","duration_seconds":0.25,"num_turns":1,"usage":{"input_tokens":50,"output_tokens":8,"thinking_tokens":2,"cache_read_tokens":10,"total_tokens":58}}}\n' "$conv"
    done
    """#

    @Test func environmentCheckerDetectsAgyModelsAndAllowsAgyOnlySetup() async throws {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": Self.fakeAgyScript,
        ])
        defer { try? FileManager.default.removeItem(at: bin) }

        let checker = EnvironmentChecker(
            locator: ToolLocator(searchDirectories: [bin]),
            runner: CommandRunner(environment: ["FAKE_DIR": bin.path, "PATH": "/usr/bin:/bin"]),
            secrets: InMemorySecretStore(),
            mode: nil
        )
        let report = await checker.check()

        #expect(report.git.isOK)
        #expect(report.claude == .missing)
        #expect(report.agy == .found(path: bin.appending(path: "agy"), version: "1.5.28"))
        #expect(report.agyModels?.count == 4)
        #expect(report.agyProblem == nil)
        #expect(report.agyStatus == .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 4, problem: nil))
        #expect(report.isAntigravityReady)
        #expect(report.isReady)
        #expect(SystemAlert.detect(environment: report, planUsage: nil, projects: [], remoteErrors: [:]).isEmpty)
    }

    @Test func environmentCheckerReportsSignInProblemWhenAgyLoggedOut() async throws {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": Self.fakeAgyScript,
        ])
        defer { try? FileManager.default.removeItem(at: bin) }
        try "1".write(to: bin.appending(path: "agy-logged-out"), atomically: true, encoding: .utf8)

        let checker = EnvironmentChecker(
            locator: ToolLocator(searchDirectories: [bin]),
            runner: CommandRunner(environment: ["FAKE_DIR": bin.path, "PATH": "/usr/bin:/bin"]),
            secrets: InMemorySecretStore(),
            mode: nil
        )
        let report = await checker.check()
        #expect(report.agy?.isOK == true)
        #expect(report.agyModels == nil)
        #expect(report.agyProblem?.contains("agy login") == true)
        if case .signedOut = report.agyStatus {} else {
            Issue.record("Expected .signedOut, got \(String(describing: report.agyStatus))")
        }
        #expect(!report.isAntigravityReady)
        #expect(!report.isReady)
    }

    @Test func agentRuntimeRunsAntigravityBuilderWithMCPAndResumesConversation() async throws {
        let h = try await AgentHarness.make(provider: nil)
        defer { h.cleanUp() }
        let agyURL = h.bin.appending(path: "agy")
        try ("#!/bin/sh\n" + Self.fakeAgyScript + "\n").write(to: agyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agyURL.path)
        h.runtime.agyExecutable = agyURL

        let sink = RecordingSink()
        h.runtime.mcpServer = try await SaturnMCPServer.start(sink: sink, hooks: nil)
        h.runtime.handoffTools = { _ in [.submitResult] }

        let session = try #require(try await h.runtime.spawn(
            in: h.project, kind: .builder, count: 1, git: h.repo.git,
            model: "agy:gemini-4-neon-high", task: "CALL-RESULT Build the widget"
        ).first)
        try await waitUntil { session.agent.status == .idle && session.transcript.entries.contains { if case .turnFinished = $0.content { true } else { false } } }

        #expect(session.agent.sessionId == "agy-conv-42")
        #expect(sink.received.contains { if case .result("Built via Antigravity") = $0.message { true } else { false } })

        // Turn 2 should resume the exact Antigravity conversation ID
        session.send("Follow up check")
        try await waitUntil {
            let log = (try? String(contentsOf: h.bin.appending(path: "agy-args.log"), encoding: .utf8)) ?? ""
            return log.split(separator: "\n").count >= 2 && session.agent.status == .idle
        }
        let argsLog = try String(contentsOf: h.bin.appending(path: "agy-args.log"), encoding: .utf8)
        let lines = argsLog.split(separator: "\n").map(String.init)
        #expect(lines[0].contains("--model gemini-4-neon-high"))
        #expect(!lines[0].contains("--conversation"))
        #expect(lines[1].contains("--conversation agy-conv-42"))

        // Switching provider resets the session ID so Claude won't try to resume an Antigravity conversation
        session.setModel("opus")
        #expect(session.agent.sessionId == nil)
    }

    @Test func leadChatAndTitlerWorkWithAntigravity() async throws {
        let h = try await AgentHarness.make(provider: nil)
        defer { h.cleanUp() }
        let agyURL = h.bin.appending(path: "agy")
        try ("#!/bin/sh\n" + Self.fakeAgyScript + "\n").write(to: agyURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agyURL.path)
        h.runtime.agyExecutable = agyURL

        let driver = AgentRunDriver(runtime: h.runtime)
        let engine = RunEngine(database: h.database, driver: driver)
        let chat = ChatSession(runtime: h.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("Explain the project", in: h.project, chatModel: "agy:gemini-4-neon-high", kind: .task)
        let chatId = try #require(created.id)
        try await waitUntil {
            let messages = (try? h.database.chatMessages(taskId: chatId)) ?? []
            return messages.contains { $0.kind == .agent && $0.text.contains("Hello from Antigravity!") }
        }
        try await waitUntil {
            (try? h.database.task(id: chatId))??.title == "Antigravity Generated Title"
        }
    }
}

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SATURN_REAL_AGY"] == "1"))
struct RealAntigravityTests {
    @Test func realAgyDiscoversAllModelsAndRunsCommanderTurn() async throws {
        let locator = ToolLocator()
        let agy = try #require(locator.locate("agy"))
        let checker = EnvironmentChecker(
            locator: locator,
            runner: CommandRunner(environment: locator.environment()),
            secrets: InMemorySecretStore(),
            mode: nil
        )
        let report = await checker.check()
        #expect(report.isAntigravityReady)
        let models = try #require(report.agyModels)
        #expect(models.count >= 10)

        let h = try await AgentHarness.make(provider: nil)
        defer { h.cleanUp() }
        h.runtime.agyExecutable = agy
        h.runtime.processEnvironment = locator.environment()

        let driver = AgentRunDriver(runtime: h.runtime)
        let engine = RunEngine(database: h.database, driver: driver)
        let chat = ChatSession(runtime: h.runtime, engine: engine, driver: driver)

        let created = try await chat.createRequest("Reply with exactly one word: SATURN_AGY_OK", in: h.project, chatModel: "agy:gemini-4-hydrogen-low", kind: .task)
        let chatId = try #require(created.id)
        try await waitUntil(timeout: .seconds(45)) {
            let messages = (try? h.database.chatMessages(taskId: chatId)) ?? []
            return messages.contains { $0.kind == .agent && $0.text.contains("SATURN_AGY_OK") }
        }
    }
}
