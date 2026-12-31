import Foundation
import Testing
@testable import SaturnCore

@Suite struct TranscriptLayoutTests {
    private func tool(_ name: String, _ input: [String: JSONValue] = [:], result: String? = "ok", isError: Bool = false) -> TranscriptEntry.Content {
        .tool(ToolActivity(id: UUID().uuidString, name: name, input: .object(input), result: result, isError: isError))
    }

    private func entries(_ contents: [TranscriptEntry.Content]) -> [TranscriptEntry] {
        contents.enumerated().map { TranscriptEntry(id: $0.offset, content: $0.element) }
    }

    private func shape(_ items: [TranscriptItem]) -> [String] {
        items.map { item in
            switch item {
            case .entry(let entry):
                switch entry.content {
                case .tool(let tool): "tool:\(tool.name)"
                case .assistant: "assistant"
                case .thinking: "thinking"
                default: "other"
                }
            case .group(let group): "group:\(group.summary)"
            case .subagent(let entry, let children):
                "subagent:\(entry.id)[\(shape(children).joined(separator: ","))]"
            }
        }
    }

    private func child(_ name: String, of parent: String, path: String? = nil, result: String? = "ok") -> TranscriptEntry.Content {
        .tool(ToolActivity(
            id: UUID().uuidString, name: name, input: .object(path.map { ["file_path": .string($0)] } ?? [:]),
            result: result, isError: false, parentToolUseID: parent
        ))
    }

    @Test func nestsSubagentToolCallsUnderTheirTaskWithoutMergingIntoParentGroups() {
        let task = TranscriptEntry.Content.tool(ToolActivity(id: "toolu_task", name: "Task", input: .object(["description": .string("Explore")]), result: nil, isError: false))
        let items = TranscriptLayout.items(entries([
            tool("Read", ["file_path": .string("/a")]),
            task,
            child("Read", of: "toolu_task", path: "/x"),
            tool("Read", ["file_path": .string("/b")]),
            child("Read", of: "toolu_task", path: "/y"),
            child("Read", of: "toolu_task", path: "/z"),
            child("Bash", of: "toolu_task", result: nil),
            tool("Read", ["file_path": .string("/c")]),
            tool("Read", ["file_path": .string("/d")]),
        ]))

        #expect(shape(items) == [
            "tool:Read",
            "subagent:1[group:Read 3 files,tool:Bash]",
            "group:Read 3 files",
        ])
        guard case .group(let parentReads) = items[2] else { Issue.record("expected the parent's reads grouped"); return }
        #expect(parentReads.tools.map(\.filePath) == ["/b", "/c", "/d"])
        #expect(parentReads.tools.allSatisfy { $0.parentToolUseID == nil })
    }

    @Test func nestsSubagentsInsideSubagentsAndKeepsOrphansAtTheTop() {
        let outer = TranscriptEntry.Content.tool(ToolActivity(id: "outer", name: "Task", input: .null, result: "done", isError: false))
        let inner = TranscriptEntry.Content.tool(ToolActivity(id: "inner", name: "Agent", input: .null, result: "done", isError: false, parentToolUseID: "outer"))
        let items = TranscriptLayout.items(entries([
            outer,
            inner,
            child("Grep", of: "inner"),
            child("Glob", of: "missing"),
            tool("Task"),
        ]))

        #expect(shape(items) == ["subagent:0[subagent:1[tool:Grep]]", "tool:Glob", "tool:Task"])
    }

    @Test func ignoresSubagentTodoListsForThePinnedChecklist() {
        let main: JSONValue = .object(["todos": .array([.object(["content": .string("Main"), "status": .string("pending")])])])
        let sub: JSONValue = .object(["todos": .array([.object(["content": .string("Sub"), "status": .string("pending")])])])
        let list = entries([
            .tool(ToolActivity(id: "1", name: "TodoWrite", input: main, result: "ok", isError: false)),
            .tool(ToolActivity(id: "2", name: "TodoWrite", input: sub, result: "ok", isError: false, parentToolUseID: "task")),
        ])

        #expect(TranscriptLayout.latestTodos(in: list).map(\.content) == ["Main"])
    }

    @Test func groupsConsecutiveFinishedToolsOfTheSameKind() {
        let items = TranscriptLayout.items(entries([
            tool("Read", ["file_path": .string("/a")]),
            tool("Read", ["file_path": .string("/b")]),
            tool("Read", ["file_path": .string("/a")]),
            tool("Bash"),
            tool("Bash"),
            tool("Bash"),
            .assistant("Done"),
            tool("Grep"),
            tool("Glob"),
        ]))

        #expect(shape(items) == ["group:Read 2 files", "group:Ran 3 commands", "assistant", "group:Searched 2 times"])
        if case .group(let group) = items[0] { #expect(group.id == 0) }
        if case .group(let group) = items[1] { #expect(group.id == 3) }
    }

    @Test func leavesSinglesRunningToolsAndSubagentsUngrouped() {
        let items = TranscriptLayout.items(entries([
            tool("Read", ["file_path": .string("/a")]),
            tool("Edit"),
            tool("Edit", result: nil),
            tool("Task"),
            tool("Task"),
        ]))

        #expect(shape(items) == ["tool:Read", "tool:Edit", "tool:Edit", "tool:Task", "tool:Task"])
    }

    @Test func emptyFinishedThinkingDoesNotBreakAGroup() {
        let items = TranscriptLayout.items(entries([
            tool("Bash"),
            .thinking(ThinkingBlock(text: "", isFinished: true)),
            tool("Bash"),
            .thinking(ThinkingBlock(text: "Hmm", isFinished: true)),
            tool("Bash"),
        ]))

        #expect(shape(items) == ["group:Ran 2 commands", "thinking", "tool:Bash"])
    }

    @Test func countsFailuresInAGroup() {
        let items = TranscriptLayout.items(entries([tool("Bash"), tool("Bash", result: "Exit code 1", isError: true)]))

        guard case .group(let group) = items.first else { Issue.record("expected a group"); return }
        #expect(group.failureCount == 1)
    }

    @Test func appendsALiveEntryNotYetInTheList() {
        let list = entries([.user("hi")])
        let live = TranscriptEntry(id: 1, content: .assistant("Partial"), isStreaming: true)

        #expect(shape(TranscriptLayout.items(list, live: live)) == ["other", "assistant"])
        #expect(shape(TranscriptLayout.items(list + [live], live: live)) == ["other", "assistant"])
    }

    @Test func reportsWhatTheSessionIsDoingNow() {
        let running = tool("Bash", ["command": .string("make")], result: nil)
        #expect(TranscriptLayout.activity(entries([.user("go")])) == .working)
        #expect(TranscriptLayout.activity(entries([.user("go"), .assistant("Wri")]).map {
            var entry = $0
            entry.isStreaming = $0.id == 1
            return entry
        }) == .replying("Wri"))
        let thinking = ThinkingBlock(text: "plan", isFinished: false)
        #expect(TranscriptLayout.activity(entries([.user("go"), .thinking(thinking)])) == .thinking(thinking))
        guard case .tool(let active) = TranscriptLayout.activity(entries([.user("go"), running, .assistant("meanwhile")])) else {
            Issue.record("expected the running tool")
            return
        }
        #expect(active.name == "Bash")
    }

    @Test func readsTheLatestTodoList() {
        let first: JSONValue = .object(["todos": .array([.object(["content": .string("Old"), "status": .string("pending")])])])
        let second: JSONValue = .object(["todos": .array([
            .object(["content": .string("Build"), "status": .string("completed"), "activeForm": .string("Building")]),
            .object(["content": .string("Test"), "status": .string("in_progress")]),
            .object(["content": .string("Ship"), "status": .string("weird")]),
        ])])
        let list = entries([
            .tool(ToolActivity(id: "1", name: "TodoWrite", input: first, result: "ok", isError: false)),
            .tool(ToolActivity(id: "2", name: "TodoWrite", input: second, result: nil, isError: false)),
        ])

        #expect(TranscriptLayout.latestTodos(in: list) == [
            TodoItem(content: "Build", activeForm: "Building", status: .completed),
            TodoItem(content: "Test", status: .inProgress),
            TodoItem(content: "Ship", status: .pending),
        ])
        #expect(TranscriptLayout.latestTodos(in: entries([.user("x")])).isEmpty)
    }

    @Test func summarizesShellResults() {
        let failed = ToolActivity(id: "1", name: "Bash", input: .null, result: "Exit code 2\nboom", isError: true)
        let passed = ToolActivity(id: "2", name: "Bash", input: .null, result: "fine", isError: false)
        let denied = ToolActivity(id: "3", name: "Bash", input: .null, result: "Permission denied", isError: true)

        #expect(ToolResultSummary.exitCode(of: failed) == 2)
        #expect(ToolResultSummary.shellOutput(of: failed) == "boom")
        #expect(ToolResultSummary.exitCode(of: passed) == 0)
        #expect(ToolResultSummary.exitCode(of: denied) == nil)
    }

    @Test func extractsPathsAndCountsFromSearchResults() {
        let files = ToolActivity(id: "1", name: "Grep", input: .object(["pattern": .string("x")]), result: "Found 2 files\n/repo/a.swift\n/repo/b.swift", isError: false)
        let content = ToolActivity(id: "2", name: "Grep", input: .object(["output_mode": .string("content")]), result: "/repo/a.swift:3:let x\n/repo/a.swift:9:x()\nsrc/b.swift:1:x", isError: false)
        let glob = ToolActivity(id: "3", name: "Glob", input: .null, result: "/repo/one.md\n/repo/two md.md", isError: false)
        let none = ToolActivity(id: "4", name: "Glob", input: .null, result: "No files found", isError: false)
        let count = ToolActivity(id: "5", name: "Grep", input: .object(["output_mode": .string("count")]), result: "/a:3\n/b:4", isError: false)

        #expect(ToolResultSummary.paths(in: files) == ["/repo/a.swift", "/repo/b.swift"])
        #expect(ToolResultSummary.countLabel(for: files) == "2 files")
        #expect(ToolResultSummary.paths(in: content) == ["/repo/a.swift", "src/b.swift"])
        #expect(ToolResultSummary.countLabel(for: content) == "3 lines")
        #expect(ToolResultSummary.paths(in: glob) == ["/repo/one.md", "/repo/two md.md"])
        #expect(ToolResultSummary.countLabel(for: glob) == "2 files")
        #expect(ToolResultSummary.countLabel(for: none) == "No files")
        #expect(ToolResultSummary.countLabel(for: count) == "7 matches")
    }

    @Test func countsLinesRead() {
        let read = ToolActivity(id: "1", name: "Read", input: .null, result: "     1→import A\n     2→\n     3→let b", isError: false)

        #expect(ToolResultSummary.countLabel(for: read) == "3 lines")
    }

    @Test func formatsElapsedTimeAndTokens() {
        #expect(LiveFormat.elapsed(4.7) == "4s")
        #expect(LiveFormat.elapsed(65) == "1m 05s")
        #expect(LiveFormat.elapsed(3725) == "1h 02m")
        #expect(LiveFormat.tokens(1) == "1 token")
        #expect(LiveFormat.tokens(950) == "950 tokens")
        #expect(LiveFormat.tokens(1000) == "1k tokens")
        #expect(LiveFormat.tokens(1250) == "1.2k tokens")
        #expect(LiveFormat.tokens(12_600) == "13k tokens")
    }

    @Test func locatesFilesInTheMostSpecificRoot() {
        let roots = ["/repo", "/repo/.crew/dev", "/other"]

        #expect(CodeFileLocator.locate("/repo/.crew/dev/src/a.swift", cwd: nil, roots: roots) == CodeFileLocation(rootIndex: 1, relativePath: "src/a.swift"))
        #expect(CodeFileLocator.locate("/private/repo/README.md", cwd: nil, roots: roots) == CodeFileLocation(rootIndex: 0, relativePath: "README.md"))
        #expect(CodeFileLocator.locate("src/b.swift", cwd: "/repo/.crew/dev", roots: roots) == CodeFileLocation(rootIndex: 1, relativePath: "src/b.swift"))
        #expect(CodeFileLocator.locate("../x/y", cwd: "/other/sub", roots: roots) == CodeFileLocation(rootIndex: 2, relativePath: "x/y"))
        #expect(CodeFileLocator.locate("/elsewhere/a", cwd: nil, roots: roots) == nil)
        #expect(CodeFileLocator.locate("rel", cwd: nil, roots: roots) == nil)
        #expect(CodeFileLocator.locate("/repo", cwd: nil, roots: roots) == nil)
    }

    @Test func showsPathsRelativeToTheWorkingDirectory() {
        #expect(CodeFileLocator.displayPath("/private/repo/src/a.swift", root: "/repo") == "src/a.swift")
        #expect(CodeFileLocator.displayPath("/elsewhere/a", root: "/repo") == "/elsewhere/a")
        #expect(CodeFileLocator.displayPath("src/a", root: "/repo") == "src/a")
        #expect(CodeFileLocator.displayPath("/repo/a", root: nil) == "/repo/a")
    }

    @Test func messagesOfOnlyInvisibleBlanksAreHidden() {
        let blanks = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter(CharacterSet.whitespacesAndNewlines.contains)
        #expect(blanks.contains("\u{200B}"))
        for blank in blanks {
            let entries = [
                TranscriptEntry(id: 0, content: .user("hi")),
                TranscriptEntry(id: 1, content: .assistant(String(Character(blank))), isStreaming: false),
            ]
            #expect(TranscriptLayout.items(entries).count == 1, "U+\(String(blank.value, radix: 16)) should be hidden")
        }
    }

    @Test func memoizedLayoutAndSplitItemsMatchAcrossStreamingAndAppends() {
        var list = entries([
            .user("start"),
            tool("Read", ["file_path": .string("/a")]),
            tool("Read", ["file_path": .string("/b")]),
            .assistant("Midpoint"),
            tool("Bash"),
        ])

        // Stream live deltas on unchanged entries
        for step in 1...25 {
            let live = TranscriptEntry(id: 100, content: .assistant("chunk \(step)"), isStreaming: true)
            let combined = TranscriptLayout.items(list, live: live)
            let split = TranscriptLayout.splitItems(list, live: live)
            let flattened = split.prefix + (split.trailing.map { [$0] } ?? [])
            #expect(flattened == combined)
            #expect(shape(combined) == ["other", "group:Read 2 files", "assistant", "tool:Bash", "assistant"])
            #expect(TranscriptLayout.activity(list, live: live) == .replying("chunk \(step)"))
        }

        // Live finished tool merges into trailing Bash group
        let liveBash = TranscriptEntry(id: 101, content: tool("Bash"))
        let merged = TranscriptLayout.items(list, live: liveBash)
        let mergedSplit = TranscriptLayout.splitItems(list, live: liveBash)
        #expect(mergedSplit.prefix + (mergedSplit.trailing.map { [$0] } ?? []) == merged)
        #expect(shape(merged) == ["other", "group:Read 2 files", "assistant", "group:Ran 2 commands"])

        // Appending entries (mutating CoW buffer) updates layout & todos accurately
        let todoInput: JSONValue = .object(["todos": .array([.object(["content": .string("Ship"), "status": .string("in_progress")])])])
        list.append(TranscriptEntry(id: 5, content: .tool(ToolActivity(id: "t-todo", name: "TodoWrite", input: todoInput, result: "ok", isError: false))))
        list.append(TranscriptEntry(id: 6, content: .tool(ToolActivity(id: "sub-1", name: "Task", input: .null, result: nil, isError: false))))
        let subChild = TranscriptEntry(id: 7, content: child("Read", of: "sub-1", path: "/x"))
        let withSubChild = TranscriptLayout.items(list, live: subChild)
        let splitSubChild = TranscriptLayout.splitItems(list, live: subChild)
        #expect(splitSubChild.prefix + (splitSubChild.trailing.map { [$0] } ?? []) == withSubChild)
        #expect(shape(withSubChild).last == "subagent:6[tool:Read]")
        #expect(TranscriptLayout.latestTodos(in: list).map(\.content) == ["Ship"])
    }

    @Test func memoizationHandlesShrinkInPlaceMutationOrphanSubagentsAndActivityEdgeCases() {
        var list = entries([
            .user("go"),
            tool("Read", ["file_path": .string("/a")]),
            tool("Read", ["file_path": .string("/b")]),
            .assistant("Step 1"),
        ])
        #expect(shape(TranscriptLayout.items(list)) == ["other", "group:Read 2 files", "assistant"])

        // Shrink entries
        list.removeLast()
        #expect(shape(TranscriptLayout.items(list)) == ["other", "group:Read 2 files"])

        // Mutate in-place (same count, changed content)
        list[2] = TranscriptEntry(id: 2, content: tool("Bash"))
        #expect(shape(TranscriptLayout.items(list)) == ["other", "tool:Read", "tool:Bash"])

        // Orphan child appearing BEFORE its subagent arrives (both in tail and in live)
        var orphanList = entries([
            child("Read", of: "late-sub", path: "/x"),
            .assistant("Settled boundary"),
        ])
        #expect(shape(TranscriptLayout.items(orphanList)) == ["tool:Read", "assistant"])

        let lateSubLive = TranscriptEntry(id: 99, content: .tool(ToolActivity(id: "late-sub", name: "Task", input: .null, result: "ok", isError: false)))
        let liveItems = TranscriptLayout.items(orphanList, live: lateSubLive)
        let liveSplit = TranscriptLayout.splitItems(orphanList, live: lateSubLive)
        #expect(liveSplit.prefix + (liveSplit.trailing.map { [$0] } ?? []) == liveItems)
        #expect(shape(liveItems) == ["assistant", "subagent:99[tool:Read]"])

        orphanList.append(lateSubLive)
        #expect(shape(TranscriptLayout.items(orphanList)) == ["assistant", "subagent:99[tool:Read]"])

        // Activity parity when live.id is already in entries
        let finishedList = [
            TranscriptEntry(id: 0, content: .user("hi")),
            TranscriptEntry(id: 1, content: .assistant("done"), isStreaming: false),
        ]
        _ = TranscriptLayout.items(finishedList) // prime cache
        let staleStreamingLive = TranscriptEntry(id: 1, content: .assistant("partial"), isStreaming: true)
        #expect(TranscriptLayout.activity(finishedList, live: staleStreamingLive) == .working)

        let streamingEndList = [
            TranscriptEntry(id: 0, content: .user("hi")),
            TranscriptEntry(id: 1, content: .assistant("still typing"), isStreaming: true),
        ]
        _ = TranscriptLayout.items(streamingEndList) // prime cache
        let duplicateFinishedLive = TranscriptEntry(id: 0, content: .user("hi"))
        #expect(TranscriptLayout.activity(streamingEndList, live: duplicateFinishedLive) == .replying("still typing"))
    }
}
