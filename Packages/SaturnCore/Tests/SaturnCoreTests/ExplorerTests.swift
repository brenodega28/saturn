import Foundation
import GRDB
import Testing
@testable import SaturnCore

enum ExplorerFake {
    static let script = #"""
    printf '%s\n' "$@" > "$FAKE_DIR/explorer-args.txt"
    prompt=""
    while [ $# -gt 0 ]; do
      case "$1" in
        -p) prompt="$2"; shift ;;
      esac
      shift
    done
    mode=$(cat "$FAKE_DIR/explorer-mode" 2>/dev/null)
    tool() {
      printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"%s","input":{"%s":"%s"}}]}}\n' "$1" "$2" "$3"
    }
    emit() {
      reply=$(cat | sed 's/\\/\\\\/g; s/"/\\"/g' | awk 'BEGIN{ORS=""} NR>1{print "\\n"} {print}')
      printf '%s\n' '{"type":"system","subtype":"init","session_id":"s"}'
      tool Glob pattern '**/*.swift'
      printf '%s\n' 'not json at all'
      printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}'
      printf '{"type":"result","subtype":"success","is_error":false,"result":"%s"}\n' "$reply"
    }
    case "$prompt" in
      *"SATURN EXPLORER MAP"*)
        [ "$mode" = "fail" ] && { echo "boom" >&2; exit 3; }
        [ "$mode" = "badjson" ] && { echo "Sorry, no JSON today" | emit; exit 0; }
        [ "$mode" = "errorresult" ] && { printf '%s\n' '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"Prompt is too long"}'; exit 0; }
        [ "$mode" = "slow" ] && { tool Read file_path 'api/Refund.swift'; tool Bash command 'ls -la'; touch "$FAKE_DIR/explorer-started"; sleep 30; }
        emit < "$FAKE_DIR/map.json"
        ;;
      *"SATURN EXPLORER PAGES"*)
        [ "$mode" = "badpages" ] && { echo '{"items":[]}' | emit; exit 0; }
        ids=$(printf '%s' "$prompt" | grep -o '"id":"[^"]*"' | sed 's/"id":"//; s/"$//')
        printf '%s\n' $ids >> "$FAKE_DIR/written.txt"
        {
          printf '{"items":['
          sep=""
          for id in $ids; do
            printf '%s{"id":"%s","notes":"Notes for %s","page":{"about":"About %s","stats":[{"k":"Files","v":1}],"sections":[{"id":"main","title":"Main","kind":"list","items":["one"]}],"usedBy":[],"storedIn":{"name":"t","detail":"d"}}}' "$sep" "$id" "$id" "$id"
            sep=","
          done
          printf ']}\n'
        } | emit
        ;;
      *) echo "unexpected prompt" >&2; exit 9 ;;
    esac
    """#

    static func entry(_ id: String, parent: String? = nil, level: String = "item", files: [String] = [], name: String? = nil, links: [String] = []) -> [String: Any] {
        var entry: [String: Any] = [
            "id": id, "part": String(id.split(separator: "/").first ?? ""), "level": level, "kind": level == "item" ? "type" : level,
            "kindLabel": level == "item" ? "Type" : level.capitalized, "tone": "accent", "name": name ?? id, "files": files,
            "links": links.map { ["to": $0, "label": "uses"] },
        ]
        if let parent { entry["parentId"] = parent }
        return entry
    }
}

@MainActor
struct ExplorerFixture {
    let repo: TestRepository
    let bin: URL
    let database: AppDatabase
    let project: Project
    let service: ExplorerService

    var projectId: Int64 { project.id! }

    static func make() async throws -> ExplorerFixture {
        let repo = try await TestRepository.make()
        let bin = try FakeTools.make(["claude": ExplorerFake.script])
        let database = try AppDatabase.inMemory()
        let project = try await database.writer.write { db in
            var project = Project(name: "Shop", path: repo.root.path, isOpen: true, createdAt: .now, lastOpenedAt: .now)
            try project.insert(db)
            return project
        }
        var environment = ProcessInfo.processInfo.environment
        environment["FAKE_DIR"] = bin.path
        environment["PATH"] = ToolLocator().searchPath
        let launch = ExplorerModel.Launch(executable: bin.appending(path: "claude"), environment: environment)
        let service = ExplorerService(
            database: database, scratch: bin.appending(path: "scratch"), failureLinger: .milliseconds(300), modelTimeout: .seconds(60)
        ) { launch }
        let fixture = ExplorerFixture(repo: repo, bin: bin, database: database, project: project, service: service)
        try await fixture.commit([
            "api/Refund.swift": "struct Refund {}\n",
            "api/RefundService.swift": "struct RefundService {}\n",
            "db/schema.sql": "create table refunds();\n",
        ], message: "Add shop")
        return fixture
    }

    func cleanUp() {
        repo.delete()
        try? FileManager.default.removeItem(at: bin)
    }

    func commit(_ files: [String: String?], message: String) async throws {
        for (path, content) in files {
            let url = repo.root.appending(path: path)
            if let content {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        }
        try await repo.git.run(["add", "-A"], in: repo.root)
        try await repo.git.run(["commit", "-m", message], in: repo.root)
    }

    func setMap(_ entries: [[String: Any]]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["items": entries], options: [.sortedKeys])
        try data.write(to: bin.appending(path: "map.json"))
    }

    func setMode(_ mode: String) throws {
        try mode.write(to: bin.appending(path: "explorer-mode"), atomically: true, encoding: .utf8)
    }

    func takeWritten() -> [String] {
        let url = bin.appending(path: "written.txt")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: url)
        return text.split(separator: "\n").map(String.init).sorted()
    }

    func generate() async throws {
        try await service.start(project: project, git: repo.git)
        await service.wait(projectId: projectId)
    }

    func rows() throws -> [String: Row] {
        try database.writer.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM explorerItem WHERE projectId = ?", arguments: [projectId])
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as String, $0) })
        }
    }

    func snapshotRow() throws -> Row? {
        try database.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM explorerSnapshot WHERE projectId = ?", arguments: [projectId])
        }
    }

    func head() async throws -> String {
        try await repo.git.run(["rev-parse", "HEAD"], in: repo.root).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func info() async throws -> ExplorerSnapshotInfo {
        try await service.snapshotInfo(project: project, git: repo.git) { _ in ChatStage.building.rawValue }
    }

    static let firstMap: [[String: Any]] = [
        ExplorerFake.entry("api", level: "root"),
        ExplorerFake.entry("api/Refund", parent: "api", files: ["api/Refund.swift"], links: ["db/schema"]),
        ExplorerFake.entry("api/RefundService", parent: "api", files: ["./api/RefundService.swift"], links: ["api/Refund", "stripe"]),
        ExplorerFake.entry("db/schema", files: ["db/schema.sql"]),
        ExplorerFake.entry("stripe", level: "external"),
    ]
}

@Suite(.serialized) @MainActor struct ExplorerGenerationTests {
    @Test func firstGenerateWritesEveryItemAndSnapshot() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)

        try await f.generate()

        #expect(f.takeWritten() == ["api", "api/Refund", "api/RefundService", "db/schema", "stripe"])
        let snapshot = try #require(try f.database.explorerSnapshot(projectId: f.projectId))
        #expect(snapshot.commit == (try await f.head()))
        #expect(snapshot.itemCount == 5)
        #expect(!snapshot.model.isEmpty)
        let items = try f.database.explorerItems(projectId: f.projectId)
        let service = try #require(items.first { $0.id == "api/RefundService" })
        #expect(service.files == ["api/RefundService.swift"])
        #expect(service.fileHashes.keys.sorted() == ["api/RefundService.swift"])
        #expect(service.parentId == "api")
        #expect(service.links.map(\.to) == ["api/Refund", "stripe"])
        #expect(service.notes == "Notes for api/RefundService")
        #expect(service.page.about == "About api/RefundService")
        #expect(service.page.stats == [ExplorerPage.Stat(k: "Files", v: "1")])
        #expect(service.page.sections.first?.kind == .list)
        #expect(f.service.runs.isEmpty)

        let arguments = try String(contentsOf: f.bin.appending(path: "explorer-args.txt"), encoding: .utf8)
        #expect(arguments.contains("--tools\nRead,Grep,Glob\n"))
        #expect(arguments.contains("--output-format\nstream-json\n--verbose\n"))
        #expect(!arguments.contains("Bash"))
        #expect(!arguments.contains("Edit"))
    }

    @Test func secondGenerateWritesOnlyNewAndChangedItems() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()
        _ = f.takeWritten()
        let before = try f.rows()
        let firstSnapshot = try #require(try f.database.explorerSnapshot(projectId: f.projectId))

        try await f.commit([
            "api/Ledger.swift": "struct Ledger {}\n",
            "api/Refund.swift": "struct Refund { let amount: Int }\n",
            "db/schema.sql": nil,
        ], message: "Change shop")
        var second = ExplorerFixture.firstMap.filter { $0["id"] as? String != "db/schema" }
        second.append(ExplorerFake.entry("api/Ledger", parent: "api", files: ["api/Ledger.swift"]))
        second[1] = ExplorerFake.entry("api/Refund", parent: "api", files: ["api/Refund.swift"], links: ["api/Ledger"])
        try f.setMap(second)

        try await f.generate()

        #expect(f.takeWritten() == ["api/Ledger", "api/Refund"])
        let after = try f.rows()
        #expect(after["db/schema"] == nil)
        #expect(Set(after.keys) == ["api", "api/Ledger", "api/Refund", "api/RefundService", "stripe"])
        for id in ["api", "api/RefundService", "stripe"] {
            #expect(after[id] == before[id], "\(id) changed")
        }
        #expect(after["api/Refund"] != before["api/Refund"])
        let refund = try #require(try f.database.explorerItems(projectId: f.projectId).first { $0.id == "api/Refund" })
        #expect(refund.links.map(\.to) == ["api/Ledger"])
        let snapshot = try #require(try f.database.explorerSnapshot(projectId: f.projectId))
        #expect(snapshot.commit == (try await f.head()))
        #expect(snapshot.commit != firstSnapshot.commit)
        #expect(snapshot.itemCount == 5)
    }

    @Test func mapOnlyChangesUpdateTheRowWithoutRewritingThePage() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()
        _ = f.takeWritten()
        let before = try f.database.explorerItems(projectId: f.projectId)

        var renamed = ExplorerFixture.firstMap
        renamed[4] = ExplorerFake.entry("stripe", level: "external", name: "Stripe API")
        try f.setMap(renamed)
        try await f.generate()

        #expect(f.takeWritten().isEmpty)
        let after = try f.database.explorerItems(projectId: f.projectId)
        let old = try #require(before.first { $0.id == "stripe" })
        let new = try #require(after.first { $0.id == "stripe" })
        #expect(new.name == "Stripe API")
        #expect(new.notes == old.notes && new.page == old.page && new.fileHashes == old.fileHashes)
        #expect(after.filter { $0.id != "stripe" } == before.filter { $0.id != "stripe" })
    }

    @Test(arguments: ["fail", "badjson", "badpages", "errorresult"])
    func failedRunKeepsThePreviousSnapshot(mode: String) async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()
        let rows = try f.rows()
        let snapshot = try f.snapshotRow()

        try await f.commit(["api/Refund.swift": "struct Refund { let reason: String }\n"], message: "Touch refund")
        try f.setMode(mode)
        try await f.generate()

        #expect(try f.rows() == rows)
        #expect(try f.snapshotRow() == snapshot)
        let error = try #require(f.service.runs[f.projectId]?.error)
        #expect(!error.isEmpty)
        try await waitUntil(timeout: .seconds(5)) { f.service.runs.isEmpty }
        let worktrees = try await f.repo.git.run(["worktree", "list"], in: f.repo.root)
        #expect(worktrees.split(separator: "\n").count == 1)
    }

    @Test func failureEntryIsClearedByTheNextGenerate() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try f.setMode("fail")
        try await f.generate()
        #expect(f.service.runs[f.projectId]?.error != nil)

        try f.setMode("ok")
        try await f.service.start(project: f.project, git: f.repo.git)
        #expect(f.service.runs[f.projectId]?.error == nil)
        await f.service.wait(projectId: f.projectId)
        #expect(f.service.runs.isEmpty)
        #expect(try f.database.explorerSnapshot(projectId: f.projectId) != nil)
    }

    @Test func cancelMidRunKeepsThePreviousSnapshot() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()
        let rows = try f.rows()
        let snapshot = try f.snapshotRow()

        try await f.commit(["api/Refund.swift": "struct Refund { let id: Int }\n"], message: "Touch refund")
        try f.setMode("slow")
        try await f.service.start(project: f.project, git: f.repo.git)
        #expect(f.service.runs[f.projectId]?.phase == .mapping)
        await #expect(throws: ExplorerError.alreadyRunning) { try await f.service.start(project: f.project, git: f.repo.git) }
        try await waitUntil(timeout: .seconds(10)) {
            FileManager.default.fileExists(atPath: f.bin.appending(path: "explorer-started").path)
        }
        try await waitUntil(timeout: .seconds(5)) { f.service.runs[f.projectId]?.recent.count == 2 }
        #expect(f.service.runs[f.projectId]?.recent.map(\.tool) == ["Read", "Bash"])
        #expect(f.service.runs[f.projectId]?.recent.map(\.detail) == ["api/Refund.swift", "ls -la"])
        let started = ContinuousClock.now
        f.service.cancel(projectId: f.projectId)
        #expect(f.service.runs.isEmpty)
        try await waitUntil(timeout: .seconds(10)) { !f.service.isRunning(projectId: f.projectId) }
        #expect(ContinuousClock.now - started < .seconds(10))

        #expect(try f.rows() == rows)
        #expect(try f.snapshotRow() == snapshot)
    }

    @Test func outOfDateFlipsAfterANewCommitOnTheBaseBranch() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        let empty = try await f.info()
        #expect(empty.commit == nil && empty.outOfDate == false && empty.items.isEmpty)
        #expect(empty.baseHead == (try await f.head()))

        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()
        let fresh = try await f.info()
        #expect(fresh.outOfDate == false)
        #expect(fresh.items.count == 5)
        #expect(fresh.commit == fresh.baseHead)

        try await f.commit(["NOTES.md": "later\n"], message: "Later")
        let stale = try await f.info()
        #expect(stale.outOfDate == true)
        #expect(stale.baseHead != stale.commit)
    }

    @Test func removingTheProjectDeletesItsExplorerRows() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        try f.setMap(ExplorerFixture.firstMap)
        try await f.generate()

        try f.database.forgetProject(id: f.projectId)

        #expect(try f.rows().isEmpty)
        #expect(try f.snapshotRow() == nil)
    }
}

@Suite(.serialized) @MainActor struct ExplorerWorkTests {
    @Test func workMapsOpenAndRecentlyMergedTasksButNotOldOnes() async throws {
        let f = try await ExplorerFixture.make()
        defer { f.cleanUp() }
        let git = f.repo.git
        let root = f.repo.root
        let now = Date()

        try await git.run(["checkout", "-q", "-b", "crew/ledger"], in: root)
        try await f.commit(["api/Ledger.swift": "struct Ledger {}\n", "api/Refund.swift": "struct Refund { let ledger: Int }\n"], message: "Add ledger")
        try await git.run(["checkout", "-q", "main"], in: root)
        try await git.run(["merge", "--no-ff", "--no-edit", "crew/ledger"], in: root)
        try await git.run(["branch", "-D", "crew/ledger"], in: root)

        try await git.run(["checkout", "-q", "-b", "crew/old"], in: root)
        try await f.commit(["db/schema.sql": "create table refunds(id int);\n"], message: "Old change")
        try await git.run(["checkout", "-q", "main"], in: root)
        try await git.run(["merge", "--no-ff", "--no-edit", "crew/old"], in: root)
        try await git.run(["branch", "-D", "crew/old"], in: root)

        var map = ExplorerFixture.firstMap
        map.append(ExplorerFake.entry("api/Ledger", parent: "api", files: ["api/Ledger.swift"]))
        try f.setMap(map)
        try await f.generate()

        let worktree = f.bin.appending(path: "open-worktree")
        try await git.run(["worktree", "add", "-q", "-b", "crew/open", worktree.path, "main"], in: root)
        try "struct RefundService { let retries = 3 }\n".write(to: worktree.appending(path: "api/RefundService.swift"), atomically: true, encoding: .utf8)
        try "struct Fresh {}\n".write(to: worktree.appending(path: "api/Fresh.swift"), atomically: true, encoding: .utf8)

        let pid = f.projectId
        let (open, merged, old) = try await f.database.writer.write { db in
            var open = Chat(projectId: pid, title: "Retry refunds", body: "", source: .chat, status: .running, kind: .task, createdAt: now, updatedAt: now)
            try open.insert(db)
            var openRun = Run(projectId: pid, taskId: open.id!, status: .running, startedAt: now, title: "Retry refunds")
            try openRun.insert(db)
            var agent = Agent(
                projectId: pid, runId: openRun.id, role: "builder", name: "Builder 1", worktreePath: worktree.path, branch: "crew/open",
                status: .working, baseBranch: "main", createdAt: now, updatedAt: now
            )
            try agent.insert(db)

            let mergedAt = now.addingTimeInterval(-2 * 24 * 3600)
            var merged = Chat(projectId: pid, title: "Ledger", body: "", source: .chat, status: .done, closedAt: mergedAt, kind: .task, createdAt: mergedAt, updatedAt: mergedAt)
            try merged.insert(db)
            var mergedRun = Run(projectId: pid, taskId: merged.id!, status: .succeeded, startedAt: mergedAt, title: "Ledger", deliveryBranch: "crew/ledger", baseBranch: "main", mergedAt: mergedAt)
            try mergedRun.insert(db)

            let oldAt = now.addingTimeInterval(-20 * 24 * 3600)
            var old = Chat(projectId: pid, title: "Old schema", body: "", source: .chat, status: .done, closedAt: oldAt, kind: .task, createdAt: oldAt, updatedAt: oldAt)
            try old.insert(db)
            var oldRun = Run(projectId: pid, taskId: old.id!, status: .succeeded, startedAt: oldAt, title: "Old schema", deliveryBranch: "crew/old", baseBranch: "main", mergedAt: oldAt)
            try oldRun.insert(db)
            return (open, merged, old)
        }

        let info = try await f.info()
        let work = Dictionary(uniqueKeysWithValues: info.items.map { ($0.id, $0.work) })

        #expect(work["api/RefundService"]?.map(\.taskId) == [open.id!])
        #expect(work["api/RefundService"]?.first?.change == .changed)
        #expect(work["api/RefundService"]?.first?.status == .running)
        #expect(work["api/RefundService"]?.first?.stage == ChatStage.building.rawValue)
        #expect(work["api/RefundService"]?.first?.title == "Retry refunds")
        #expect(work["api/Ledger"]?.map(\.taskId) == [merged.id!])
        #expect(work["api/Ledger"]?.first?.change == .new)
        #expect(work["api/Refund"]?.map(\.taskId) == [merged.id!])
        #expect(work["api/Refund"]?.first?.change == .changed)
        #expect(work["db/schema"] == [])
        #expect(info.items.allSatisfy { !$0.work.contains { $0.taskId == old.id! } })
        #expect(work["stripe"] == [])

        try? await git.run(["worktree", "remove", "--force", worktree.path], in: root)
    }

    @Test func workPrefersNewWhenATaskAddsAnyOfTheItemsFiles() {
        let item = ExplorerItem(projectId: 1, id: "a", part: "a", level: .item, kind: "k", kindLabel: "K", tone: .neutral, name: "A", files: ["a.swift", "b.swift"], updatedAt: .now)
        let at = Date(timeIntervalSince1970: 100)
        let tasks = [
            ExplorerTaskChanges(taskId: 1, title: "One", status: .running, stage: "building", at: at, files: ["a.swift": .changed, "b.swift": .new]),
            ExplorerTaskChanges(taskId: 2, title: "Two", status: .running, stage: "building", at: at.addingTimeInterval(10), files: ["a.swift": .changed]),
            ExplorerTaskChanges(taskId: 3, title: "Three", status: .running, stage: "building", at: at, files: ["c.swift": .new]),
        ]
        let work = ExplorerWork.work(for: item, in: tasks)
        #expect(work.map(\.taskId) == [2, 1])
        #expect(work.map(\.change) == [.changed, .new])
        #expect(ExplorerWork.change(for: .untracked) == .new)
        #expect(ExplorerWork.change(for: .deleted) == .changed)
    }
}

@Suite struct ExplorerDecodingTests {
    @Test func liveStateExplorersDefaultToEmpty() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var object = try #require(JSONSerialization.jsonObject(with: encoder.encode(LiveState())) as? [String: Any])
        #expect(object.removeValue(forKey: "explorers") != nil)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(LiveState.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(state.explorers.isEmpty)
    }

    @Test func liveStateExplorersRoundTrip() throws {
        var state = LiveState()
        state.explorers = ["4": LiveExplorerRun(phase: .writing, done: 2, total: 6, startedAt: Date(timeIntervalSince1970: 0), error: nil)]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(state)
        #expect(String(decoding: data, as: UTF8.self).contains(#""explorers":{"4":{"#))
        #expect(try decoder.decode(LiveState.self, from: data).explorers == state.explorers)
    }

    static let canned = #"""
    {"type":"system","subtype":"init","session_id":"abc","tools":["Read","Grep","Glob"]}
    {"type":"assistant","message":{"content":[{"type":"text","text":"Let me look."},{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"git ls-files\n  | head -50","description":"List"}}]}}
    {"type":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/repo/api/Refund.swift"}},{"type":"tool_use","id":"t3","name":"Grep","input":{"pattern":"struct \\w+","path":"api"}}]}}
    {"type":"assistant","message":{"content":[{"type":"tool_use",
    {"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"api/Refund.swift"}]}}
    {"type":"assistant","message":{"content":[{"type":"tool_use","id":"t4","name":"WebSearch","input":{"query":"refunds"}}]}}
    {"type":"result","subtype":"success","is_error":false,"duration_ms":10,"result":"Here:\n{\"items\":[]}"}
    """#

    @Test func streamLinesBecomeActivitiesAndTheResultIsTheReply() throws {
        let at = Date(timeIntervalSince1970: 5)
        let activities = Self.canned.split(separator: "\n").flatMap { ExplorerStream.activities(in: $0, at: at) }
        #expect(activities == [
            ExplorerActivity(at: at, tool: "Bash", detail: "git ls-files | head -50"),
            ExplorerActivity(at: at, tool: "Read", detail: "/repo/api/Refund.swift"),
            ExplorerActivity(at: at, tool: "Grep", detail: #"struct \w+"#),
            ExplorerActivity(at: at, tool: "WebSearch", detail: "refunds"),
        ])
        let result = try #require(ExplorerStream.result(in: Self.canned))
        #expect(result == ExplorerStream.Result(text: "Here:\n{\"items\":[]}", isError: false))
        #expect(try ExplorerModel.decode(ExplorerMap.self, from: result.text).items.isEmpty)
    }

    @Test func streamWithoutAResultHasNoReplyAndLongDetailsAreCapped() {
        #expect(ExplorerStream.result(in: "{\"type\":\"system\"}\nnot json\n") == nil)
        let detail = ExplorerStream.detail(tool: "Bash", input: ["command": .string(String(repeating: "a", count: 500))])
        #expect(detail.count == ExplorerStream.detailLimit)
        #expect(detail.hasSuffix("…"))
        #expect(ExplorerStream.detail(tool: "Task", input: ["count": .number(1)]) == "")
    }

    @Test func liveRunKeepsTheLastFiftyActivitiesAndOldJSONDecodes() throws {
        var run = LiveExplorerRun(phase: .mapping, startedAt: Date(timeIntervalSince1970: 0))
        for index in 0..<60 { run.record(ExplorerActivity(at: Date(timeIntervalSince1970: 0), tool: "Read", detail: "\(index)")) }
        #expect(run.recent.count == 50)
        #expect(run.recent.first?.detail == "10" && run.recent.last?.detail == "59")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = String(decoding: try encoder.encode(run), as: UTF8.self)
        #expect(json.contains(#""recent":[{"#) && json.contains(#""at":"1970-01-01T00:00:00Z""#))
        #expect(try decoder.decode(LiveExplorerRun.self, from: Data(json.utf8)) == run)
        let old = #"{"phase":"writing","done":2,"total":6,"startedAt":"1970-01-01T00:00:00Z"}"#
        #expect(try decoder.decode(LiveExplorerRun.self, from: Data(old.utf8)).recent == [])
    }

    @Test func mapCleaningDropsUnknownParentsAndLinksAndRejectsDuplicates() throws {
        let json = #"""
        {"items":[
          {"id":"a","level":"root","kind":"app","name":"A","files":["./a.swift","/a.swift","b.swift"],"links":[{"to":"zzz"},{"to":"a"},{"to":"c"}]},
          {"id":"c","parentId":"missing","level":"weird","tone":"loud","kind":"screen"}
        ]}
        """#
        let map = try ExplorerModel.decode(ExplorerMap.self, from: "Here you go:\n```json\n\(json)\n```").cleaned()
        #expect(map.items[0].files == ["a.swift", "b.swift"])
        #expect(map.items[0].links == [ExplorerLink(to: "c")])
        #expect(map.items[1].parentId == nil)
        #expect(map.items[1].level == .item && map.items[1].tone == .neutral && map.items[1].kindLabel == "screen" && map.items[1].name == "c")
        #expect(throws: ExplorerError.self) { try ExplorerMap(items: [map.items[0], map.items[0]]).cleaned() }
        #expect(throws: ExplorerError.self) { try ExplorerModel.decode(ExplorerMap.self, from: "no json") }
    }

    @Test func mapPromptCarriesThePreviousMapOnlyWhenThereIsOne() {
        let entry = ExplorerMapEntry(id: "orders/views", part: "orders", level: .group, kind: "views", kindLabel: "Views", tone: .neutral, name: "views", files: ["orders/views.py", "orders/urls.py"])
        let first = ExplorerPrompts.map(commit: "abc")
        let again = ExplorerPrompts.map(commit: "abc", previous: [entry])
        #expect(!first.contains("previous map"))
        #expect(again.contains("The previous map of this repository follows"))
        #expect(again.contains(#""id":"orders\/views""#) || again.contains(#""id":"orders/views""#))
        #expect(again.contains("orders/urls.py"))
    }

    @Test func planKeepsThePageOfAnItemThatOnlyChangedId() {
        let hashes = ["orders/views.py": "h1"]
        let stored = ExplorerItem(
            projectId: 1, id: "orders/routing/views", part: "orders", level: .item, kind: "route", kindLabel: "Route", tone: .neutral,
            name: "order_list", files: ["orders/views.py"], fileHashes: hashes, notes: "old notes", updatedAt: Date(timeIntervalSince1970: 1)
        )
        let renamed = ExplorerDraft(
            entry: ExplorerMapEntry(id: "orders/views/order_list", part: "orders", level: .item, kind: "route", kindLabel: "Route", tone: .neutral, name: "order_list", files: ["orders/views.py"]),
            fileHashes: hashes
        )
        let plan = ExplorerPlan.make(drafts: [renamed], stored: [stored], now: Date(timeIntervalSince1970: 2))
        #expect(plan.toWrite.isEmpty)
        #expect(plan.mapUpdates.map(\.id) == ["orders/views/order_list"])
        #expect(plan.mapUpdates.first?.notes == "old notes")
        #expect(plan.deletions == ["orders/routing/views"])

        let edited = ExplorerDraft(entry: renamed.entry, fileHashes: ["orders/views.py": "h2"])
        #expect(ExplorerPlan.make(drafts: [edited], stored: [stored], now: .now).toWrite.count == 1)
    }

    @Test func pageDecodesLeniently() throws {
        let page = try JSONDecoder().decode(ExplorerPage.self, from: Data(#"{"about":"x","stats":[{"k":"n","v":3}],"sections":[{"id":"s","title":"S","kind":"diagram"}]}"#.utf8))
        #expect(page.stats == [ExplorerPage.Stat(k: "n", v: "3")])
        #expect(page.sections.first?.kind == .text)
        #expect(page.usedBy.isEmpty && page.storedIn == nil)
    }
}

@Suite(.serialized) @MainActor struct ExplorerDaemonTests {
    @Test func getAndGenerateWorkThroughTheDaemon() async throws {
        let h = try await DaemonHarness.make()
        defer { Task { await h.cleanUp() } }
        try ("#!/bin/sh\n" + ExplorerFake.script + "\n").write(to: h.bin.appending(path: "claude"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.bin.appending(path: "claude").path)
        for (path, content) in ["api/Refund.swift": "struct Refund {}\n", "api/RefundService.swift": "struct RefundService {}\n", "db/schema.sql": "x\n"] {
            let url = h.repo.root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        try await h.repo.git.run(["add", "-A"], in: h.repo.root)
        try await h.repo.git.run(["commit", "-m", "Shop"], in: h.repo.root)
        let data = try JSONSerialization.data(withJSONObject: ["items": ExplorerFixture.firstMap])
        try data.write(to: h.bin.appending(path: "map.json"))

        let client = try await h.connectedClient()
        defer { client.stop() }
        let project = try await client.send(ProjectCommands.Open(path: h.repo.root.path))
        let projectID = try #require(project.id)

        let before = try await client.send(ExplorerCommands.Get(projectID: projectID))
        #expect(before.commit == nil && before.items.isEmpty && !before.outOfDate)

        let started = try await client.send(ExplorerCommands.Generate(projectID: projectID))
        #expect(started.started)
        try await waitUntil(timeout: .seconds(30)) { !h.host.explorer.isRunning(projectId: projectID) }
        try await waitUntil(timeout: .seconds(5)) { client.live.explorers.isEmpty }

        let after = try await client.send(ExplorerCommands.Get(projectID: projectID))
        #expect(after.items.count == 5)
        #expect(after.commit == after.baseHead)
        #expect(after.outOfDate == false)
        #expect(after.items.first { $0.id == "api/Refund" }?.page.about == "About api/Refund")

        try "slow".write(to: h.bin.appending(path: "explorer-mode"), atomically: true, encoding: .utf8)
        _ = try await client.send(ExplorerCommands.Generate(projectID: projectID))
        try await waitUntil(timeout: .seconds(5)) { client.live.explorers[String(projectID)]?.phase == .mapping }
        await #expect(throws: CommandFailure.self) { try await client.send(ExplorerCommands.Generate(projectID: projectID)) }
        _ = try await client.send(ExplorerCommands.Cancel(projectID: projectID))
        try await waitUntil(timeout: .seconds(5)) { client.live.explorers.isEmpty }
        try await waitUntil(timeout: .seconds(10)) { !h.host.explorer.isRunning(projectId: projectID) }
        #expect(try await client.send(ExplorerCommands.Get(projectID: projectID)).items.count == 5)
    }
}
