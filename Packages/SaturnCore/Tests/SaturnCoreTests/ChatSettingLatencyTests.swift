import Foundation
import GRDB
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SATURN_LATENCY_BENCH"] != nil))
struct ChatSettingLatencyTests {
    static let floodingClaude = #"""
    session=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "--session-id" ] || [ "$prev" = "--resume" ]; then session="$arg"; fi
      prev="$arg"
    done
    while IFS= read -r line; do
      case "$line" in
        *'"type":"user"'*)
          printf '{"type":"system","subtype":"init","session_id":"%s","model":"claude-fake-1","cwd":"%s","claude_code_version":"9.9.9","apiKeySource":"none","permissionMode":"default"}\n' "$session" "$PWD"
          i=0
          while [ ! -f "$FAKE_DIR/stop" ] && [ $i -lt 4000 ]; do
            j=0
            while [ $j -lt 40 ]; do
              printf '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"chunk %s "}},"session_id":"%s","parent_tool_use_id":null,"uuid":"u-%s"}\n' "$j" "$session" "$i"
              j=$((j + 1))
            done
            printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Streaming line %s of a long Commander turn"},{"type":"tool_use","id":"t%s","name":"Bash","input":{"command":"ls -la"}}]}}\n' "$i" "$i"
            printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t%s","content":"total 0","is_error":false}]}}\n' "$i"
            i=$((i + 1))
            [ $((i % 20)) -eq 0 ] && sleep 0.01
          done
          printf '{"type":"result","subtype":"success","is_error":false,"result":"ok","total_cost_usd":0.01,"duration_ms":5,"usage":{"input_tokens":10,"output_tokens":5},"permission_denials":[]}\n'
          ;;
      esac
    done
    """#

    @Test func measuresSelectionToConfirmation() async throws {
        let h = try await DaemonHarness.make(mode: "normal")
        try "#!/bin/sh\n\(Self.floodingClaude)\n".write(to: h.bin.appending(path: "claude"), atomically: true, encoding: .utf8)
        let client = try await h.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        defer { connection.stop() }
        let project = try await connection.send(ProjectCommands.Open(path: h.repo.root.path))
        let chat = try await connection.send(ChatCommands.MainChat(projectID: project.id!))
        let chatID = try #require(chat.id)

        let idle = try await measure(connection, chatID: chatID, refreshing: false)
        let idleRefreshing = try await measure(connection, chatID: chatID, refreshing: true)

        try await connection.send(ChatCommands.Send(chatID: chatID, text: "Stream a lot"))
        try await waitUntil(timeout: .seconds(20)) { (try? h.host.database.chatOwner(taskId: chatID)).flatMap { $0 } != nil }
        let owner = try #require(try h.host.database.chatOwner(taskId: chatID))
        try await waitUntil(timeout: .seconds(20)) { h.host.runtime.session(for: owner)?.isRunning == true }
        try await Task.sleep(for: .seconds(1))
        let seqBefore = try h.host.changeLog.latestSeq()
        let busyStart = ContinuousClock.now
        let busy = try await measure(connection, chatID: chatID, refreshing: false)
        let busyRefreshing = try await measure(connection, chatID: chatID, refreshing: true)
        #expect(h.host.runtime.session(for: owner)?.isRunning == true)
        let changesPerSecond = Double(try h.host.changeLog.latestSeq() - seqBefore) / (Self.milliseconds(ContinuousClock.now - busyStart) / 1000)
        let streamed = (try? Data(contentsOf: h.paths.transcript(owner.id!)))?.count ?? 0
        try "".write(to: h.bin.appending(path: "stop"), atomically: true, encoding: .utf8)

        print("chat-setting latency (ms)\n  idle send: \(idle)\n  idle sendRefreshing: \(idleRefreshing)\n  busy send: \(busy)\n  busy sendRefreshing: \(busyRefreshing)\n  transcript bytes: \(streamed), row changes/s while busy: \(Int(changesPerSecond))")
        await h.cleanUp()
    }

    private func measure(_ connection: DaemonConnection, chatID: Int64, refreshing: Bool) async throws -> LatencySummary {
        var confirm: [Double] = []
        var revision: [Double] = []
        let levels: [GrillLevel] = [.high, .low, .standard]
        for index in 0..<30 {
            let level = levels[index % levels.count]
            let startRevision = connection.revision
            let start = ContinuousClock.now
            let command = ChatCommands.SetPlanOptions(chatID: chatID, planMode: nil, grillLevel: level)
            if refreshing { try await connection.sendRefreshing(command) } else { try await connection.send(command) }
            confirm.append(Self.milliseconds(ContinuousClock.now - start))
            try await waitForRevision(connection, after: startRevision, chatID: chatID, level: level)
            revision.append(Self.milliseconds(ContinuousClock.now - start))
            try await Task.sleep(for: .milliseconds(30))
        }
        return LatencySummary(confirm: confirm, revision: revision)
    }

    private func waitForRevision(_ connection: DaemonConnection, after start: Int, chatID: Int64, level: GrillLevel) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while connection.revision == start || (try? connection.database.task(id: chatID))?.grillLevel != level {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}

struct LatencySummary: CustomStringConvertible {
    let confirm: [Double]
    let revision: [Double]

    var description: String {
        "confirm p50 \(Self.format(Self.median(confirm))) max \(Self.format(confirm.max() ?? 0)); view-refresh p50 \(Self.format(Self.median(revision))) max \(Self.format(revision.max() ?? 0))"
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    static func format(_ value: Double) -> String { String(format: "%.1f", value) }
}
