import Foundation
@testable import SaturnCore

enum FakeClaude {
    static let inProcessMarker = "# saturn-fake-claude-stock"

    static let script = #"""
    # saturn-fake-claude-stock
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
    resumed=no
    model=default
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--session-id" ] || [ "$prev" = "--resume" ]; then session="$arg"; fi
      if [ "$prev" = "--resume" ]; then resumed=yes; fi
      if [ "$prev" = "--model" ]; then model="$arg"; fi
      if [ "$prev" = "--permission-mode" ]; then permission="$arg"; fi
      prev="$arg"
    done
    reported_permission="${permission:-default}"
    if [ -f "$FAKE_DIR/refuse-modes" ] && grep -qx "$reported_permission" "$FAKE_DIR/refuse-modes"; then reported_permission=default; fi
    [ -f "$FAKE_DIR/report-model" ] && model="$(cat "$FAKE_DIR/report-model")"
    printf '%s\n' "$(printf '%s' "$*" | tr '\n' ' ')" >> "$FAKE_DIR/args.log"
    echo "key=${ANTHROPIC_API_KEY:-} token=${ANTHROPIC_AUTH_TOKEN:-}" >> "$FAKE_DIR/env.log"
    mode="${FAKE_MODE:-normal}"
    [ -f "$FAKE_DIR/mode" ] && mode="$(cat "$FAKE_DIR/mode")"
    source="none"
    [ -n "${ANTHROPIC_API_KEY:-}" ] && source="ANTHROPIC_API_KEY"
    [ "$mode" = "wrongsource" ] && source="apiKeyHelper"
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
    memory_turn() {
      if printf '%s' "$1" | grep -q 'reply with the complete updated memory'; then
        printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"<memory>\n- Flaky checkout specs live in spec/checkout\n- The user wants short summaries\n</memory>"}]}}'
        return
      fi
      path=$(printf '%s' "$1" | sed -E 's/.*Your memory file is ([^ ]+[.]md)[.].*/\1/')
      real="$(cd "$(dirname "$path")" && pwd -P)/$(basename "$path")"
      printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"m1","name":"Write","input":{"file_path":"%s","content":"notes"}}]}}\n' "$path"
      case " $* " in
        *"Write(/$real)"*)
          printf -- '- Run the tests with make test\n- Keep commits small\n' > "$path"
          printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"m1","content":"written","is_error":false}]}}\n'
          ;;
        *)
          printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"m1","content":"Permission denied","is_error":true}]}}\n'
          ;;
      esac
    }
    say() {
      printf '{"type":"assistant","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$1"
    }
    stream() {
      printf '{"type":"stream_event","event":%s,"session_id":"%s","parent_tool_use_id":null,"uuid":"u-%s"}\n' "$1" "$session" "$$"
    }
    streaming_turn() {
      stream '{"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[]}}'
      stream '{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}'
      stream '{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Plan the "}}'
      stream '{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"edit"}}'
      printf '%s\n' '{"type":"system","subtype":"thinking_tokens","estimated_tokens":4}'
      printf '%s\n' '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"thinking","thinking":"Plan the edit","signature":"sig"}]}}'
      stream '{"type":"content_block_stop","index":0}'
      stream '{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}'
      stream '{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"All "}}'
      stream '{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"don"}}'
      printf '%s\n' '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"All done"}]}}'
      stream '{"type":"content_block_stop","index":1}'
      stream '{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":9}}'
      stream '{"type":"message_stop"}'
    }
    merge_resolve() {
      task=$(cat "$FAKE_DIR/merge-task")
      for conflicted in $(git diff --name-only --diff-filter=U); do
        grep -v '^<<<<<<<\|^=======\|^>>>>>>>' "$conflicted" > "$conflicted.resolved"
        mv "$conflicted.resolved" "$conflicted"
        git add "$conflicted"
      done
      git -c user.name=Fake -c user.email=fake@x commit -q --no-edit >/dev/null 2>&1
      call_tool requeue_merge "{\"task_id\":$task,\"summary\":\"Kept both sides\",\"checks\":[\"timeout 600 make test (passed)\"]}"
      call_tool report_to_commander '{"summary":"Resolved the README conflict keeping both sides; make test passed."}'
      say "Resolved and requeued."
    }
    merge_turn() {
      if printf '%s' "$1" | grep -q 'Saturn merge queue (not written by the user): merging task'; then
        task=$(printf '%s' "$1" | sed -E 's/.*merging task ([0-9]+).*/\1/' | head -n 1)
        echo "$task" > "$FAKE_DIR/merge-task"
        echo "$task" >> "$FAKE_DIR/merge-tasks.log"
        call_tool take_merge_conflict "{\"task_id\":$task}"
        say "Taking the conflict."
        return 0
      fi
      if printf '%s' "$1" | grep -q 'Your merge worktree is ready'; then
        if [ -f "$FAKE_DIR/merge-needs-user" ]; then
          rm "$FAKE_DIR/merge-needs-user"
          call_tool report_to_commander '{"summary":"Both sides rename the plan tiers differently.","needs_user":true,"question":"Keep the Gold tier name or the Premium one?"}'
          say "Asked the Commander."
          return 0
        fi
        merge_resolve
        return 0
      fi
      if printf '%s' "$1" | grep -q 'Message from the Commander:'; then
        printf '%s\n' "$1" > "$FAKE_DIR/merge-answer.txt"
        merge_resolve
        return 0
      fi
      if printf '%s' "$1" | grep -q 'It asks:'; then
        call_tool ask_human '{"question":"The merge agent asks: keep the Gold tier name or the Premium one?"}'
        say "Asked you."
        return 0
      fi
      if printf '%s' "$1" | grep -q 'MERGE-RELAY'; then
        call_tool message_merge_agent '{"text":"The user says: keep Gold."}'
        say "Passed it on."
        return 0
      fi
      return 1
    }
    tool_use() {
      printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"%s","name":"mcp__saturn__%s","input":{}}]}}\n' "$1" "$2"
    }
    tool_result() {
      printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"%s","content":"done","is_error":%s}]}}\n' "$1" "$2"
    }
    spec_draft() {
      tool_use sd1 draft_spec
      call_tool draft_spec '{"title":"Alpha and beta files","summary":"Add two files.","brief":"Two text files.","acceptance_criteria":["alpha.txt exists"],"verification":"ls","workers":[{"role":"builder","name":"Builder","reason":"Writes the files"}]}'
      tool_result sd1 "$1"
    }
    spec_turn() {
      if printf '%s' "$1" | grep -q 'SPEC-CLOSE'; then
        spec_draft false
        say "SUMMARY of the spec."
        return 0
      fi
      if printf '%s' "$1" | grep -q 'SPEC-BEFORE'; then
        say "BEFORE the spec."
        spec_draft false
        say "SUMMARY of the spec."
        return 0
      fi
      if printf '%s' "$1" | grep -q 'SPEC-FAIL'; then
        spec_draft true
        say "FAILED to draft."
        return 0
      fi
      if printf '%s' "$1" | grep -q 'SPEC-ASK'; then
        spec_draft false
        say "SUMMARY of the spec."
        tool_use ak1 ask_human
        call_tool ask_human '{"question":"Which tier name?"}'
        return 0
      fi
      return 1
    }
    workflow_turn() {
      if merge_turn "$1"; then return; fi
      if spec_turn "$1"; then return; fi
      if printf '%s' "$1" | grep -q 'saturn:rate-repo'; then
        rating='{"categories":[{"id":"instructions","points":15},{"id":"tests","points":12},{"id":"build","points":15},{"id":"types","points":9},{"id":"structure","points":11},{"id":"tooling","points":10}],"fixes":[{"id":"env","title":"Document the environment variables","detail":"Seven variables are undocumented.","category":"instructions","points":3,"effort":"~10 min","where":"AGENTS.md","prompt":"FIX-ENV Document every environment variable in AGENTS.md."},{"id":"tests","title":"Add one command that runs every test","detail":"Suites run separately.","category":"tests","points":6,"effort":"~10 min","where":"Makefile","prompt":"FIX-TESTS Add a make test target that runs every suite."},{"id":"strict","title":"Turn on strict mode in TypeScript","detail":"312 implicit anys.","category":"types","points":5,"effort":"~2 h","where":"frontend/tsconfig.json","prompt":"FIX-STRICT Turn on strict mode and fix the errors."}],"report":"# Agent readiness: 72/100 · Good\n\nMostly ready.","summary":"Agents can do most work here."}'
        [ -f "$FAKE_DIR/rating.json" ] && rating="$(cat "$FAKE_DIR/rating.json")"
        call_tool post_repo_rating "$rating"
        say "Rated the repo."
        return
      fi
      if printf '%s' "$1" | grep -q 'CHAT-PROPOSE'; then
        call_tool propose_run '{"title":"Add alpha and beta","brief":"Create alpha.txt and beta.txt, as agreed."}'
        say "I proposed a run for that."
        return
      fi
      if printf '%s' "$1" | grep -q 'CHAT-STATUS'; then
        status=$(printf '%s' "$1" | sed -E 's/.*CHAT-STATUS ([a-z]+).*/\1/' | head -n 1)
        call_tool set_chat_status "{\"status\":\"$status\",\"reason\":\"Tests pass\"}"
        say "Status set."
        return
      fi
      if printf '%s' "$1" | grep -q 'CHAT-RELAY'; then
        target=$(printf '%s' "$1" | sed -E 's/.*CHAT-RELAY ([A-Za-z]+ [A-Za-z]+ [0-9]+).*/\1/')
        call_tool message_agent "{\"agent\":\"$target\",\"message\":\"Also add a gamma line\"}"
        say "Passed it on."
        return
      fi
      if printf '%s' "$1" | grep -q 'LIST-AGENTS-NOW'; then
        url=$(sed -E 's/.*"url":"([^"]+)".*/\1/' "$mcpfile" | sed 's#\\/#/#g')
        printf '%s' '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_agents","arguments":{}}}' > "$FAKE_DIR/request-$$.json"
        curl -s -X POST -H 'Content-Type: application/json' --data-binary @"$FAKE_DIR/request-$$.json" "$url" > "$FAKE_DIR/listed-agents.txt"
        say "Checked agents."
        return
      fi
      if printf '%s' "$1" | grep -q 'RETRY-NOW'; then
        while [ -f "$FAKE_DIR/pilot-waits" ]; do sleep 0.05; done
        say "Trying another way."
        return
      fi
      if printf '%s' "$1" | grep -q 'Get it going again before you tell the user' && [ -f "$FAKE_DIR/commander-recovers" ]; then
        task=$(printf '%s' "$1" | sed -E 's/.*: task ([0-9]+) .*/\1/' | head -n 1)
        call_tool message_task "{\"task_id\":$task,\"message\":\"RETRY-NOW with a different fix.\"}"
        say "Told the Pilot to try again."
        return
      fi
      if printf '%s' "$1" | grep -q 'you are the Pilot of the task' && [ -f "$FAKE_DIR/plan-on-seed" ]; then
        call_tool submit_plan '{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add beta","agent":"builder","files":["beta.txt"]}]}'
        return
      fi
      if printf '%s' "$1" | grep -q 'CHAT'; then
        say "Thinking about it."
        say "The repo only has a README."
        return
      fi
      if printf '%s' "$1" | grep -q 'update your memory'; then
        shift
        memory_turn "$line" "$@"
        return
      fi
      if printf '%s' "$1" | grep -q 'Each task gets its own builder' && [ -f "$FAKE_DIR/plan-stall" ]; then
        sleep 30 & wait $!
        return
      fi
      if printf '%s' "$1" | grep -q 'Each task gets its own builder' && printf '%s' "$1" | grep -q '## Crew models'; then
        cheap=$(printf '%s' "$1" | sed -nE 's/.*a `model` \(([^ ]+) or ([^)]+)\).*/\2/p' | head -n 1)
        [ -f "$FAKE_DIR/plan-model" ] && cheap=$(cat "$FAKE_DIR/plan-model")
        steps=$(printf '%s' "$1" | sed -nE 's/.*with its model and reason: ([^.]+)\..*/\1/p' | head -n 1)
        checkers=""
        saved_ifs=$IFS; IFS=','
        for step in $steps; do
          step=${step# }
          checkers="$checkers${checkers:+,}{\"step\":\"$step\",\"model\":\"$cheap\",\"model_reason\":\"Small check\"}"
        done
        IFS=$saved_ifs
        call_tool submit_plan "{\"summary\":\"Two parallel tasks\",\"tasks\":[{\"id\":\"alpha\",\"title\":\"Add alpha\",\"agent\":\"builder\",\"files\":[\"alpha.txt\"],\"model\":\"$cheap\",\"model_reason\":\"One small file\"},{\"id\":\"beta\",\"title\":\"Add beta\",\"agent\":\"builder\",\"files\":[\"beta.txt\"],\"model\":\"$cheap\",\"model_reason\":\"One small file\"}],\"checkers\":[$checkers]}"
        if [ -f "$FAKE_DIR/plan-pause" ]; then
          touch "$FAKE_DIR/plan-submitted"
          while [ ! -f "$FAKE_DIR/plan-release" ]; do sleep 0.05; done
        fi
        return
      fi
      if printf '%s' "$1" | grep -q 'Each task gets its own builder'; then
        if [ -f "$FAKE_DIR/plan-same-title" ]; then
          call_tool submit_plan '{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add alpha","agent":"builder","files":["beta.txt"]}]}'
          return
        fi
        call_tool submit_plan '{"summary":"Two parallel tasks","tasks":[{"title":"Add alpha","agent":"builder","files":["alpha.txt"]},{"title":"Add beta","agent":"builder","files":["beta.txt"]}]}'
        if [ -f "$FAKE_DIR/plan-pause" ]; then
          touch "$FAKE_DIR/plan-submitted"
          while [ ! -f "$FAKE_DIR/plan-release" ]; do sleep 0.05; done
        fi
        return
      fi
      if printf '%s' "$1" | grep -q 'submit_verdict'; then
        printf '%s\n' "$session" >> "$FAKE_DIR/verdict-sessions"
        if [ -f "$FAKE_DIR/qa-no-verdict" ]; then
          left="$(cat "$FAKE_DIR/qa-no-verdict")"
          if [ "$left" -gt 0 ]; then
            echo $((left - 1)) > "$FAKE_DIR/qa-no-verdict"
            say "I looked around but forgot the verdict."
            return
          fi
        fi
        if printf '%s' "$1" | grep -q '`passed` or `failed`'; then
          call_tool submit_verdict '{"outcome":"passed","summary":"All tests pass"}'
        elif [ -f "$FAKE_DIR/reject" ]; then
          rm "$FAKE_DIR/reject"
          call_tool submit_verdict '{"outcome":"changes_requested","summary":"Alpha needs a second line","issues":[{"description":"Add a second line to alpha.txt","file":"alpha.txt"}]}'
        else
          call_tool submit_verdict '{"outcome":"approved","summary":"Looks good"}'
        fi
        return
      fi
      if printf '%s' "$1" | grep -q 'Resolve a merge conflict'; then
        for conflicted in $(git diff --name-only --diff-filter=U); do
          grep -v '^<<<<<<<\|^=======\|^>>>>>>>' "$conflicted" > "$conflicted.resolved"
          mv "$conflicted.resolved" "$conflicted"
          git add "$conflicted"
        done
        git -c user.name=Fake -c user.email=fake@x commit -q --no-edit >/dev/null 2>&1
        call_tool submit_result '{"summary":"Resolved the conflict keeping both sides"}'
        return
      fi
      if printf '%s' "$1" | grep -q 'Checks failed'; then
        printf '%s\n' "$1" > "$FAKE_DIR/last-correction.txt"
        echo fixed > status.txt
        [ -f "$FAKE_DIR/touch-readme" ] && echo "weakened" >> README.md
        git add -A >/dev/null 2>&1
        git -c user.name=Fake -c user.email=fake@x commit -qm "Fix checks" >/dev/null 2>&1
        call_tool submit_result '{"summary":"Fixed the checks"}'
        return
      fi
      if printf '%s' "$1" | grep -q '## Test first'; then
        echo "reproduces the bug" > repro.txt
        [ -f "$FAKE_DIR/bad-repro" ] && echo fixed > fixed.txt
        git add -A >/dev/null 2>&1
        git -c user.name=Fake -c user.email=fake@x commit -qm "Reproduce: refunds over the captured total" >/dev/null 2>&1
        echo fixed > fixed.txt
        git add -A >/dev/null 2>&1
        git -c user.name=Fake -c user.email=fake@x commit -qm "Fix refunds" >/dev/null 2>&1
        call_tool submit_result '{"summary":"Reproduced, then fixed"}'
        return
      fi
      if printf '%s' "$1" | grep -q 'submit_result'; then
        name=$(basename "$PWD")
        file="$name.txt"
        if printf '%s' "$1" | grep -q 'Your task: Add alpha\|for “Add alpha”'; then file="alpha.txt"; fi
        if printf '%s' "$1" | grep -q 'Your task: Add beta\|for “Add beta”'; then file="beta.txt"; fi
        if [ "$file" = "alpha.txt" ] && [ -f "$FAKE_DIR/move-main" ]; then
          rm "$FAKE_DIR/move-main"
          root=$(git worktree list --porcelain | head -1 | sed 's/^worktree //')
          echo "main moved on" > "$root/alpha.txt"
          git -C "$root" add alpha.txt >/dev/null 2>&1
          git -C "$root" -c user.name=Fake -c user.email=fake@x commit -qm "Main changes alpha" >/dev/null 2>&1
        fi
        echo "work by $name" >> "$file"
        git add "$file" >/dev/null 2>&1
        if [ -f "$FAKE_DIR/touch-readme" ]; then echo "weakened" >> README.md; git add README.md >/dev/null 2>&1; fi
        git -c user.name=Fake -c user.email=fake@x commit -qm "Work on $file" >/dev/null 2>&1
        call_tool create_pin "{\"file\":\"$PWD/$file\",\"start_line\":1,\"end_line\":1,\"title\":\"Check $file\",\"explanation\":\"New file\"}"
        call_tool submit_result "{\"summary\":\"Wrote $file\"}"
      fi
    }
    init() {
      init_model=claude-fake-1
      [ -f "$FAKE_DIR/init-model" ] && init_model="$(cat "$FAKE_DIR/init-model")"
      printf '{"type":"system","subtype":"init","session_id":"%s","model":"%s","cwd":"%s","claude_code_version":"9.9.9","apiKeySource":"%s","permissionMode":"%s"}\n' "$session" "$init_model" "$PWD" "$source" "$reported_permission"
      if [ "$mode" = "wrongsource" ]; then sleep 5; fi
    }
    ledger_open() {
      live="$FAKE_DIR/live-$$"
      [ -d "$live" ] && return
      mkdir -p "$live"
      echo 0 > "$live/cents"
      if [ "$resumed" = yes ] && [ "$(cat "$FAKE_DIR/ledger")" = restore ] && [ -d "$FAKE_DIR/saved-$session" ]; then
        cp "$FAKE_DIR/saved-$session"/* "$live"/
      fi
    }
    ledger_totals() {
      cents="$(cat "$live/cents")"
      models=""
      for f in "$live"/model-*; do
        [ -f "$f" ] && models="$models${models:+,}\"${f##*/model-}\":{\"outputTokens\":$(cat "$f")}"
      done
      printf '"total_cost_usd":%d.%02d,"modelUsage":{%s}' $((cents / 100)) $((cents % 100)) "$models"
    }
    ledger_result() {
      ledger_open
      turn=25
      [ -f "$FAKE_DIR/turn-cents" ] && turn="$(cat "$FAKE_DIR/turn-cents")"
      echo $(( $(cat "$live/cents") + turn )) > "$live/cents"
      used=0
      [ -f "$live/model-$model" ] && used="$(cat "$live/model-$model")"
      echo $((used + turn)) > "$live/model-$model"
      rm -rf "$FAKE_DIR/saved-$session"
      cp -R "$live" "$FAKE_DIR/saved-$session"
      echo "$turn" >> "$FAKE_DIR/spent.log"
      printf '{"type":"result","subtype":"%s","is_error":%s,"result":"ok",%s,"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":%s,"cache_read_input_tokens":100,"cache_creation_input_tokens":20},"permission_denials":[]}\n' "$1" "$2" "$(ledger_totals)" "$turn"
    }
    api_failure() {
      printf '{"type":"system","subtype":"api_retry","attempt":1,"max_retries":10,"retry_delay_ms":500,"error_status":%s,"error":"%s"}\n' "$1" "$2"
      printf '{"type":"assistant","message":{"model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"API Error: %s fake %s"}]},"error":"%s","is_api_error_message":true}\n' "$1" "$2" "$2"
      totals='"total_cost_usd":0'
      if [ -f "$FAKE_DIR/ledger" ]; then ledger_open; totals="$(ledger_totals)"; fi
      printf '{"type":"result","subtype":"success","is_error":true,"result":"API Error: %s fake %s","terminal_reason":"api_error","api_error_status":%s,%s,"duration_ms":1,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[]}\n' "$1" "$2" "$1" "$totals"
    }
    failing() {
      remaining=1
      [ -f "$FAKE_DIR/remaining" ] && remaining="$(cat "$FAKE_DIR/remaining")"
      [ "$remaining" -gt 0 ] || return 1
      echo $((remaining - 1)) > "$FAKE_DIR/remaining"
    }
    result() {
      cost=$((cost + 1))
      if [ -f "$FAKE_DIR/ledger" ]; then ledger_result "$1" "$2"; return; fi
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
          if [ "$mode" = "crash" ]; then echo "boom: invalid api key" >&2; exit 3; fi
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
          if [ "$mode" = "crashonce" ] && failing; then echo "claude: killed" >&2; exit 139; fi
          if [ "$mode" = "ratelimit" ] && failing; then api_failure 429 rate_limit; continue; fi
          if [ "$mode" = "overloaded" ] && failing; then api_failure 529 server_error; continue; fi
          if [ "$mode" = "autherror" ] && failing; then api_failure 401 authentication_failed; continue; fi
          if [ "$mode" = "workflow" ]; then
            workflow_turn "$line" "$@"
            result success false
            continue
          fi
          if [ "$mode" = "streaming" ]; then
            streaming_turn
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
    if [ "$mode" = "linger-after-result" ] || [ -f "$FAKE_DIR/linger" ]; then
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
