import Foundation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct MarkdownMemoTests {
    @Test func repeatedTextParsesOnce() {
        var parses = 0
        let memo = MarkdownMemo { _ in parses += 1; return [] }
        _ = memo.blocks("# Hello")
        _ = memo.blocks("# Hello")
        _ = memo.blocks("# Hello")
        #expect(parses == 1)
        _ = memo.blocks("other")
        #expect(parses == 2)
    }

    @Test func evictsLeastRecentlyUsed() {
        let cache = MemoCache<Int, Int>(capacity: 2)
        var makes = 0
        for key in [1, 2, 1, 3] { _ = cache.value(for: key) { makes += 1; return key } }
        #expect(makes == 3)
        _ = cache.value(for: 1) { makes += 1; return 1 }
        #expect(makes == 3)
        _ = cache.value(for: 2) { makes += 1; return 2 }
        #expect(makes == 4)
    }

    @Test func memoCacheHandlesHighVolumeAndCapacityOne() {
        let tiny = MemoCache<Int, Int>(capacity: 1)
        _ = tiny.value(for: 1) { 10 }
        #expect(tiny.count == 1)
        _ = tiny.value(for: 2) { 20 }
        #expect(tiny.count == 1)
        #expect(tiny.get(1) == nil)
        #expect(tiny.get(2) == 20)

        let bounded = MemoCache<Int, Int>(capacity: 64)
        for i in 0..<500 {
            _ = bounded.value(for: i) { i * 2 }
        }
        #expect(bounded.count == 64)
        #expect(bounded.get(0) == nil)
        #expect(bounded.get(499) == 998)
        bounded.removeAll()
        #expect(bounded.count == 0)
    }

    @Test func streamingMarkdownDoesNotPolluteCompletedCacheAndMatchesFullParse() {
        let memo = MarkdownMemo()
        let full = "# Title\n\nParagraph one.\n\n- item 1\n- item 2\n\n```swift\nlet x = 42\n```\n\nDone."
        var prefix = ""
        for ch in full {
            prefix.append(ch)
            let blocks = memo.blocks(prefix, isStreaming: true)
            #expect(blocks == MarkdownParser.blocks(prefix))
        }
        #expect(memo.cachedEntryCount == 0)
        let final = memo.blocks(full, isStreaming: false)
        #expect(final == MarkdownParser.blocks(full))
        #expect(memo.cachedEntryCount == 1)
    }

    @Test func streamingCodeBlockHighlightMatchesCompletedHighlight() {
        let lines = [
            "import Foundation",
            "public struct Counter {",
            "    var value: Int = 0 // start",
            "    mutating func increment() { value += 1 }",
            "}",
        ]
        var acc = ""
        for line in lines {
            if !acc.isEmpty { acc += "\n" }
            acc += line
            let streaming = CodeBlockView.highlighted(acc, language: .swift, isStreaming: true)
            let expected = CodeBlockView.highlighted(acc, language: .swift, isStreaming: false)
            #expect(streaming == expected)
        }
    }

    @Test func changesStoreCachesPathsTiersPinsAndIsolatesLineSelection() {
        let store = ChangesStore()
        var authDiff = FileDiff(oldPath: "src/auth/Login.swift", newPath: "src/auth/Login.swift", change: .modified, patch: "p1")
        authDiff.hunks = [PatchHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 2, lines: [
            PatchLine(kind: .context, text: "import Foundation", oldLine: 1, newLine: 1),
            PatchLine(kind: .added, text: "let ok = true", oldLine: nil, newLine: 2),
        ])]
        var docsDiff = FileDiff(oldPath: "docs/guide.md", newPath: "docs/guide.md", change: .modified, patch: "p2")
        docsDiff.hunks = [PatchHunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 1, lines: [
            PatchLine(kind: .added, text: "# Guide", oldLine: nil, newLine: 1),
        ])]

        let agent = Agent(id: 1, projectId: 1, runId: 1, role: "builder", name: "Dev 1", status: .idle, createdAt: .now, updatedAt: .now)
        let changeSet = RunChangeSet(runId: 1, branches: [BranchChanges(agent: agent, branch: "b1", base: "main", files: [docsDiff, authDiff])])
        let pinOnAuth = Pin(id: 1, runId: 1, agentId: 1, file: "src/auth/Login.swift", startLine: 2, endLine: 2, title: "Auth check", explanation: "Verify", status: .open, createdAt: .now, updatedAt: .now)
        let pinOutside = Pin(id: 2, runId: 1, agentId: 1, file: "missing.swift", startLine: 1, endLine: 1, title: "Other", explanation: "Note", status: .changeRequested, createdAt: .now, updatedAt: .now)

        store.apply(changeSet: changeSet, policy: ReviewPolicy(), labels: [], pins: [pinOnAuth, pinOutside])

        // Core sorted before Low
        #expect(store.allPaths.map(\.path) == ["src/auth/Login.swift", "docs/guide.md"])
        #expect(store.tier(of: "src/auth/Login.swift") == .core)
        #expect(store.tier(of: "docs/guide.md") == .low)
        #expect(store.pins(for: store.allPaths[0]).map(\.id) == [1])
        #expect(store.pins(for: store.allPaths[1]).isEmpty)
        #expect(store.pinsOutsideChanges.map(\.id) == [2])
        #expect(store.openPins.map(\.id) == [1])
        #expect(store.changeRequests.map(\.id) == [2])

        // CachedDiffRows caches by (entry, pins, lineLimit) and builds split lazily
        let entry0 = store.allPaths[0].diffs[0]
        let rowsA = store.diffRows(for: entry0, pins: [pinOnAuth], lineLimit: 400)
        let rowsB = store.diffRows(for: entry0, pins: [pinOnAuth], lineLimit: 400)
        #expect(rowsA === rowsB)
        #expect(rowsA.unified.count >= 3)
        #expect(rowsA.split.count >= 3)

        // EntrySelectionBox isolates line clicks to the active entry
        let box0 = store.selectionBox(for: entry0.id)
        let entry1 = store.allPaths[1].diffs[0]
        let box1 = store.selectionBox(for: entry1.id)
        store.selectLine(LineTarget(side: .new, line: 2), in: entry0.id, extending: false)
        #expect(box0.selection?.range == 2...2)
        #expect(box1.selection == nil)
        store.selectLine(LineTarget(side: .new, line: 1), in: entry1.id, extending: false)
        #expect(box0.selection == nil)
        #expect(box1.selection?.range == 1...1)

        // Toggling layout clears selection
        store.layout = .split
        #expect(store.lineSelection == nil)
        #expect(box1.selection == nil)

        // Adding or removing pins updates pins(for:) and produces fresh CachedDiffRows
        let pin2 = Pin(id: 3, runId: 1, agentId: 1, file: "src/auth/Login.swift", startLine: 1, endLine: 1, title: "New pin", explanation: "Check", status: .open, createdAt: .now, updatedAt: .now)
        store.pins = [pinOnAuth, pin2, pinOutside]
        #expect(store.pins(for: store.allPaths[0]).map(\.id) == [1, 3])
        let rowsAfterPin = store.diffRows(for: entry0, pins: store.pins(for: store.allPaths[0]), lineLimit: 400)
        #expect(rowsAfterPin !== rowsA)
        #expect(rowsAfterPin.unified.count > rowsA.unified.count)

        // Switching runs clears selection and boxes
        store.selectLine(LineTarget(side: .new, line: 2), in: entry0.id, extending: false)
        #expect(store.lineSelection != nil)
        store.select(runID: 99)
        #expect(store.lineSelection == nil)
        #expect(box0.selection == nil)
    }

    @Test func changesStoreShowsAgentAndReviewChangesWithoutReloadingTheDiff() {
        let store = ChangesStore()
        var agent = Agent(id: 1, projectId: 1, runId: 1, role: "builder", name: "Dev 1", status: .working, createdAt: .now, updatedAt: .now)
        store.updateRunState(agents: [agent], reviews: .empty)
        #expect(store.runAgentsByID[1]?.status == .working)

        agent.status = .failed
        let reviewer = Agent(id: 2, projectId: 1, runId: 1, role: "reviewer", name: "Checker 1", status: .working, createdAt: .now, updatedAt: .now)
        store.updateRunState(agents: [agent, reviewer], reviews: .empty)
        #expect(store.runAgentsByID[1]?.status == .failed)
        #expect(store.runAgentsByID[2]?.name == "Checker 1")
    }

    @Test func memoCacheReleasesNodesWithoutRetainCycles() {
        final class Box {}
        weak var weakA: Box?
        weak var weakB: Box?
        do {
            let cache = MemoCache<String, Box>(capacity: 4)
            let a = Box()
            let b = Box()
            weakA = a
            weakB = b
            _ = cache.value(for: "a") { a }
            _ = cache.value(for: "b") { b }
            #expect(cache.get("a") === a)
            #expect(cache.count == 2)
        }
        #expect(weakA == nil)
        #expect(weakB == nil)
    }

    @Test func streamingCodeBlockHighlightMatchesCompletedAtLimitAndWithUnicode() {
        let unicode = "let icon = \"1\u{FE0F}\u{20E3} café 🚀\"\n// 注释\nlet x = 42"
        #expect(CodeBlockView.highlighted(unicode, language: .swift, isStreaming: true) == CodeBlockView.highlighted(unicode, language: .swift, isStreaming: false))

        let limit = CodeBlockView.highlightLineLimit
        let atLimit = Array(repeating: "let x = 1", count: limit).joined(separator: "\n")
        let overLimitTrailingNewline = atLimit + "\n"
        #expect(CodeBlockView.highlighted(atLimit, language: .swift, isStreaming: true) == CodeBlockView.highlighted(atLimit, language: .swift, isStreaming: false))
        #expect(CodeBlockView.highlighted(overLimitTrailingNewline, language: .swift, isStreaming: true) == CodeBlockView.highlighted(overLimitTrailingNewline, language: .swift, isStreaming: false))
    }
}
