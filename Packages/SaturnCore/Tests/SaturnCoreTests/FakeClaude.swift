import Foundation
@testable import SaturnCore

enum FakeClaude {
    static let script = #"""
    case " $* " in
      *" --output-format text "*)
        printf '%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" >> "$FAKE_DIR/titles.log"
        title_mode=""
        [ -f "$FAKE_DIR/title-mode" ] && title_mode="$(cat "$FAKE_DIR/title-mode")"
        [ "$title_mode" = "fail" ] && { echo "title failed" >&2; exit 1; }
        [ "$title_mode" = "slow" ] && sleep 0.3
        [ -f "$FAKE_DIR/title" ] && cat "$FAKE_DIR/title"
        exit 0
        ;;
    esac
    session=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--session-id" ] || [ "$prev" = "--resume" ]; then session="$arg"; fi
      if [ "$prev" = "--permission-mode" ]; then permission="$arg"; fi
      prev="$arg"
    done
    reported_permission="${permission:-default}"
    printf '%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" >> "$FAKE_DIR/args.log"
    echo "key=${ANTHROPIC_API_KEY:-} token=${ANTHROPIC_AUTH_TOKEN:-}" >> "$FAKE_DIR/env.log"
    mode="${FAKE_MODE:-normal}"
    [ -f "$FAKE_DIR/mode" ] && mode="$(cat "$FAKE_DIR/mode")"
    source="none"
    [ -n "${ANTHROPIC_API_KEY:-}" ] && source="ANTHROPIC_API_KEY"
    [ "$mode" = "persistent" ] && echo $$ >> "$FAKE_DIR/pids.log"
    cost=0
    mcpfile=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--mcp-config" ]; then mcpfile="$arg"; fi
      prev="$arg"
    done
    call_tool() {
      url=$(sed -E 's/.*"url":"([^"]+)".*/\1/' "$mcpfile" | sed 's#\\/#/#g')
      printf '%s' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}" > "$FAKE_DIR/request-$$.json"
      curl -s -X POST -H 'Content-Type: application/json' --data-binary @"$FAKE_DIR/request-$$.json" "$url" >> "$FAKE_DIR/mcp.log"
      echo >> "$FAKE_DIR/mcp.log"
    }
    say() {
      printf '{"type":"assistant","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$1"
    }
    init() {
      printf '{"type":"system","subtype":"init","session_id":"%s","model":"%s","cwd":"%s","claude_code_version":"9.9.9","apiKeySource":"%s","permissionMode":"%s"}\n' "$session" claude-fake-1 "$PWD" "$source" "$reported_permission"
    }
    result() {
      cost=$((cost + 1))
      printf '{"type":"result","subtype":"%s","is_error":%s,"result":"ok","total_cost_usd":0.0%s,"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":100,"cache_creation_input_tokens":20},"permission_denials":[]}\n' "$1" "$2" "$cost"
    }
    background_turn() {
      [ "$mode" = "persistent" ] && [ -f "$FAKE_DIR/background" ] || return 0
      delay="$(cat "$FAKE_DIR/background")"
      rm "$FAKE_DIR/background"
      (
        sleep "$delay"
        say "Background task finished"
        result success false
      ) &
    }
    while IFS= read -r line; do
      case "$line" in
        *control_request*)
          printf '{"type":"control_response","response":{"subtype":"success"}}\n'
          printf '{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}\n'
          result error_during_execution true
          ;;
        *'"type":"user"'*)
          init
          printf '%s\n' "$line" >> "$FAKE_DIR/turns.log"
          if printf '%s' "$line" | grep -q 'SLOW-CHAT'; then
            printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Late output from the slow turn"}]}}\n'
            continue
          fi
          if printf '%s' "$line" | grep -q 'BG-JOB-START'; then
            printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"bg1","name":"Bash","input":{"command":"sleep 30","description":"Sleep thirty","run_in_background":true}}]}}'
            printf '%s\n' '{"type":"system","subtype":"task_started","task_id":"bc69qma8c","tool_use_id":"bg1","description":"Sleep thirty","is_backgrounded":true,"task_type":"local_bash","written_at":"2026-12-29T01:43:29.142Z"}'
            printf '%s\n' '{"type":"user","message":{"content":[{"tool_use_id":"bg1","type":"tool_result","content":"Command running in background with ID: bc69qma8c. Output is being written to: /tmp/tasks/bc69qma8c.output.","is_error":false}]}}'
            say "Started it."
            result success false
            continue
          fi
          if printf '%s' "$line" | grep -q 'BG-JOB-STOP'; then
            printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"bg2","name":"TaskStop","input":{"task_id":"bc69qma8c"}}]}}'
            printf '%s\n' '{"type":"system","subtype":"task_notification","task_id":"bc69qma8c","tool_use_id":"bg1","status":"stopped","summary":"Sleep thirty"}'
            printf '%s\n' '{"type":"user","message":{"content":[{"tool_use_id":"bg2","type":"tool_result","content":"Stopped"}]}}'
            say "Stopped it."
            result success false
            continue
          fi
          if [ "$mode" = "background-wait" ]; then
            if [ ! -f "$FAKE_DIR/bg-started" ]; then
              touch "$FAKE_DIR/bg-started"
              printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"bgm","name":"Monitor","input":{"command":"tail -f build.log","description":"Watch the build"}}]}}'
              printf '%s\n' '{"type":"system","subtype":"task_started","task_id":"mon1","tool_use_id":"bgm","description":"Watch the build","is_backgrounded":true,"task_type":"monitor","command":"tail -f build.log"}'
              printf '%s\n' '{"type":"user","message":{"content":[{"tool_use_id":"bgm","type":"tool_result","content":"Monitor started (task mon1)","is_error":false}]}}'
              if [ -f "$FAKE_DIR/ask" ]; then call_tool ask_human "{\"question\":\"$(cat "$FAKE_DIR/ask")\"}"; fi
              say "The build runs in the background."
              result success false
              bg_pending=yes
              continue
            fi
            if [ ! -f "$FAKE_DIR/no-handoff" ]; then call_tool submit_verdict '{"outcome":"passed","summary":"Checked after the background work"}'; fi
            say "Done"
            result success false
            continue
          fi
          printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Working on it"},{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"%s/README.md","old_string":"hello","new_string":"hello\\nworld"}}]}}\n' "$PWD"
          printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"updated","is_error":false}]}}\n'
          if [ "$mode" = "slow" ]; then
            printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"pytest -q"}}]}}\n'
            continue
          fi
          printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Done"}]}}\n'
          result success false
          background_turn
          ;;
      esac
    done
    if [ -n "${bg_pending:-}" ]; then
      printf 'compiling\nBuild succeeded\n' > "$FAKE_DIR/mon1.output"
      bg_seconds=1
      [ -f "$FAKE_DIR/bg-seconds" ] && bg_seconds="$(cat "$FAKE_DIR/bg-seconds")"
      if [ "$bg_seconds" != never ]; then
        sleep "$bg_seconds"
        printf '{"type":"system","subtype":"task_notification","task_id":"mon1","tool_use_id":"bgm","status":"completed","output_file":"%s","summary":"Build watch finished"}\n' "$FAKE_DIR/mon1.output"
      fi
      echo $$ >> "$FAKE_DIR/linger.pids"
      sleep 600 &
      echo $! >> "$FAKE_DIR/linger.pids"
      wait
    fi
    if [ "$mode" = "lingering" ]; then (sleep 30) & fi
    if [ "$mode" = "linger-after-result" ]; then
      echo $$ >> "$FAKE_DIR/linger.pids"
      sleep 600 &
      echo $! >> "$FAKE_DIR/linger.pids"
      wait
    fi
    exit 0
    """#

    static func install() throws -> URL {
        try FakeTools.make(["claude": script])
    }
}

@MainActor
struct AgentHarness {
    let repo: TestRepository
    let bin: URL
    let data: URL
    let database: AppDatabase
    let runtime: AgentRuntime
    let project: Project

    static func make(
        mode: String = "normal",
        provider: ProviderMode? = .claudeSignIn,
        secrets: InMemorySecretStore = InMemorySecretStore(),
        repo providedRepo: TestRepository? = nil,
        data providedData: URL? = nil,
        launcher: any AgentProcessLauncher = InProcessAgentLauncher()
    ) async throws -> AgentHarness {
        let repo: TestRepository
        if let providedRepo { repo = providedRepo } else { repo = try await TestRepository.make() }
        let bin = try FakeClaude.install()
        let data = providedData ?? FileManager.default.temporaryDirectory.appending(path: "saturn-data-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try mode.write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: repo.root)
        let runtime = makeRuntime(database: database, data: data, bin: bin, provider: provider, secrets: secrets, launcher: launcher)
        return AgentHarness(repo: repo, bin: bin, data: data, database: database, runtime: runtime, project: project)
    }

    static func makeRuntime(
        database: AppDatabase,
        data: URL,
        bin: URL,
        provider: ProviderMode? = .claudeSignIn,
        secrets: InMemorySecretStore = InMemorySecretStore(),
        launcher: any AgentProcessLauncher = InProcessAgentLauncher()
    ) -> AgentRuntime {
        var environment = ProcessInfo.processInfo.environment
        environment["FAKE_DIR"] = bin.path
        environment["ANTHROPIC_API_KEY"] = "sk-ant-from-shell"
        environment["ANTHROPIC_AUTH_TOKEN"] = "token-from-shell"
        return AgentRuntime(
            database: database,
            paths: AppPaths(root: data),
            secrets: secrets,
            providerMode: provider,
            launcher: launcher,
            claudeExecutable: bin.appending(path: "claude"),
            processEnvironment: environment,
            stopGracePeriod: .milliseconds(150)
        )
    }

    func startHookServer() async throws {
        runtime.mcpServer = try await SaturnMCPServer.start(sink: RecordingSink())
    }

    func supervise(_ kinds: [AgentKind] = AgentKind.allCases) throws {
        try setPermissionMode(.supervised, for: kinds)
    }

    func setPermissionMode(_ mode: PermissionMode, for kinds: [AgentKind] = AgentKind.allCases) throws {
        var preferences = ProjectPreferences.load(repository: repo.root)
        for kind in kinds { preferences = preferences.settingPermissionMode(mode, for: kind) }
        try ProjectConfigLoader.write(preferences, repository: repo.root)
    }

    func setMode(_ mode: String) throws {
        try mode.write(to: bin.appending(path: "mode"), atomically: true, encoding: .utf8)
    }

    func launchEnvironments() -> [String] {
        ((try? String(contentsOf: bin.appending(path: "env.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    func launches() -> [String] {
        ((try? String(contentsOf: bin.appending(path: "args.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    func spawn(_ name: String = "Dev 1", task: String = "Add a world line to the README") async throws -> AgentSession {
        try await runtime.spawn(in: project, name: name, model: .haiku, task: task, git: repo.git)
    }

    func cleanUp() {
        runtime.mcpServer?.stop()
        repo.delete()
        try? FileManager.default.removeItem(at: bin)
        try? FileManager.default.removeItem(at: data)
    }
}

@MainActor
func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            throw CocoaError(.userCancelled, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for condition"])
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}
