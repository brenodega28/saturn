import Foundation
import Testing
@testable import SaturnCore

@Suite struct TranscriptLayoutStateTests {
    private typealias Split = TranscriptLayout.SplitItems

    private func activity(_ name: String, id: String, parent: String? = nil, finished: Bool = true) -> ToolActivity {
        ToolActivity(id: id, name: name, input: .object(["file_path": .string("/\(id)")]), result: finished ? "ok" : nil, isError: false, parentToolUseID: parent)
    }

    private func call(_ id: Int, _ name: String, tool: String? = nil, parent: String? = nil, finished: Bool = true) -> TranscriptEntry {
        TranscriptEntry(id: id, content: .tool(activity(name, id: tool ?? "tool-\(id)", parent: parent, finished: finished)))
    }

    private func text(_ id: Int, _ text: String = "text", streaming: Bool = false) -> TranscriptEntry {
        TranscriptEntry(id: id, content: .assistant(text), isStreaming: streaming)
    }

    private func thinking(_ id: Int, _ text: String, finished: Bool = true) -> TranscriptEntry {
        TranscriptEntry(id: id, content: .thinking(ThinkingBlock(text: text, isFinished: finished)))
    }

    private func group(_ kind: ToolKind, _ entries: TranscriptEntry...) -> TranscriptItem {
        let tools = entries.compactMap { entry -> ToolActivity? in
            if case .tool(let tool) = entry.content { tool } else { nil }
        }
        return .group(ToolGroup(kind: kind, tools: tools, id: entries[0].id))
    }

    private func forgetCachedLayouts() {
        _ = TranscriptLayout.items([text(-1, "unrelated")])
    }

    private func itemsFromScratch(_ entries: [TranscriptEntry], live: TranscriptEntry? = nil) -> [TranscriptItem] {
        forgetCachedLayouts()
        return TranscriptLayout.items(entries.map { $0 }, live: live)
    }

    private func expect(
        _ entries: [TranscriptEntry], live: TranscriptEntry?, prefix: [TranscriptItem], trailing: TranscriptItem?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(TranscriptLayout.splitItems(entries, live: live) == Split(prefix: prefix, trailing: trailing), sourceLocation: sourceLocation)
        #expect(TranscriptLayout.items(entries, live: live) == prefix + (trailing.map { [$0] } ?? []), sourceLocation: sourceLocation)
    }

    @Test func emptyTranscriptsShowOnlyALiveEntryThatIsNotBlank() {
        expect([], live: nil, prefix: [], trailing: nil)
        expect([], live: text(1), prefix: [], trailing: .entry(text(1)))
        expect([], live: thinking(1, " \n"), prefix: [], trailing: nil)
        expect([], live: call(1, "Bash"), prefix: [], trailing: .entry(call(1, "Bash")))
    }

    @Test func aLiveEntryFollowsTheTranscriptUnlessItIsBlankOrAlreadyThere() {
        let entries = [text(0), call(1, "Bash")]
        let shown: [TranscriptItem] = [.entry(text(0)), .entry(call(1, "Bash"))]
        expect(entries, live: nil, prefix: shown, trailing: nil)
        expect(entries, live: text(1, "same id"), prefix: shown, trailing: nil)
        expect(entries, live: text(2, " \n"), prefix: shown, trailing: nil)
        expect(entries, live: thinking(2, ""), prefix: shown, trailing: nil)
        expect(entries, live: text(2, "", streaming: true), prefix: shown, trailing: .entry(text(2, "", streaming: true)))
        expect(entries, live: thinking(2, "", finished: false), prefix: shown, trailing: .entry(thinking(2, "", finished: false)))
        expect(entries, live: text(-4), prefix: shown, trailing: .entry(text(-4)))
    }

    @Test func aFinishedLiveToolJoinsATrailingRunOfItsKind() {
        let one = [text(0), call(1, "Bash")]
        let bash = call(9, "Bash")
        expect(one, live: bash, prefix: [.entry(text(0)), group(.shell, call(1, "Bash"), bash)], trailing: nil)

        let two = [text(0), call(1, "Read"), call(2, "NotebookRead")]
        let runOfTwo = group(.read, call(1, "Read"), call(2, "NotebookRead"))
        let read = call(9, "Read")
        expect(two, live: read, prefix: [.entry(text(0)), group(.read, call(1, "Read"), call(2, "NotebookRead"), read)], trailing: nil)
        expect(two, live: bash, prefix: [.entry(text(0)), runOfTwo], trailing: .entry(bash))
        expect(two, live: call(9, "Read", finished: false), prefix: [.entry(text(0)), runOfTwo], trailing: .entry(call(9, "Read", finished: false)))
        expect(two, live: call(9, "TodoWrite"), prefix: [.entry(text(0)), runOfTwo], trailing: .entry(call(9, "TodoWrite")))

        let blankAfterRun = two + [thinking(3, " ")]
        expect(blankAfterRun, live: read, prefix: [.entry(text(0)), group(.read, call(1, "Read"), call(2, "NotebookRead"), read)], trailing: nil)
        expect([call(1, "mcp__a")], live: call(2, "mcp__b"), prefix: [.entry(call(1, "mcp__a"))], trailing: .entry(call(2, "mcp__b")))
        expect([call(1, "TodoWrite")], live: call(2, "TodoWrite"), prefix: [.entry(call(1, "TodoWrite"))], trailing: .entry(call(2, "TodoWrite")))
    }

    @Test func aLiveEntryThatChangesNestingIsPlacedInsideTheTranscript() {
        let task = call(1, "Task", tool: "sub")
        let child = call(9, "Read", parent: "sub")
        expect([text(0), task, text(2)], live: child, prefix: [.entry(text(0)), .subagent(task, children: [.entry(child)]), .entry(text(2))], trailing: nil)

        let orphan = call(1, "Read", parent: "late")
        let late = call(9, "Agent", tool: "late")
        expect([orphan, text(2)], live: late, prefix: [.entry(text(2)), .subagent(late, children: [.entry(orphan)])], trailing: nil)

        let stranger = call(9, "Read", parent: "unknown")
        expect([text(0), call(1, "Read")], live: stranger, prefix: [.entry(text(0)), group(.read, call(1, "Read"), stranger)], trailing: nil)
        expect([text(0), task], live: call(9, "Task", tool: "sub", parent: "sub"), prefix: [.entry(text(0)), .entry(task)], trailing: .entry(call(9, "Task", tool: "sub", parent: "sub")))
    }

    @Test func repeatedAndNestedSubagentsKeepTheirCallsWithTheFirstOne() {
        let first = call(0, "Task", tool: "sub")
        let nested = call(1, "Task", tool: "inner", parent: "sub")
        let deep = call(2, "Bash", parent: "inner")
        let again = call(3, "Task", tool: "sub")
        let later = call(4, "Read", parent: "sub")
        #expect(itemsFromScratch([first, nested, deep, again, later]) == [
            .subagent(first, children: [.subagent(nested, children: [.entry(deep)]), .entry(later)]), .entry(again),
        ])
        let selfParent = call(0, "Task", tool: "loop", parent: "loop")
        #expect(itemsFromScratch([selfParent]) == [.entry(selfParent)])
        #expect(itemsFromScratch([call(0, "Task", tool: "a", parent: "b"), call(1, "Task", tool: "b", parent: "a"), text(2)]) == [.entry(text(2))])
    }

    @Test func aTranscriptKeepsTheRightLayoutWhileItGrowsShrinksAndChanges() {
        forgetCachedLayouts()
        var entries = [call(0, "Read", parent: "late"), text(1)]
        #expect(TranscriptLayout.items(entries) == [.entry(entries[0]), .entry(text(1))])
        entries.append(call(2, "Bash"))
        #expect(TranscriptLayout.items(entries) == [.entry(entries[0]), .entry(text(1)), .entry(entries[2])])
        entries.append(call(3, "Bash"))
        #expect(TranscriptLayout.items(entries) == [.entry(entries[0]), .entry(text(1)), group(.shell, entries[2], entries[3])])
        entries.append(call(4, "Task", tool: "late"))
        entries.append(text(5))
        let adopted: [TranscriptItem] = [.entry(text(1)), group(.shell, entries[2], entries[3]), .subagent(entries[4], children: [.entry(entries[0])])]
        #expect(TranscriptLayout.items(entries) == adopted + [.entry(text(5))])
        entries.append(call(6, "Grep", parent: "late"))
        #expect(TranscriptLayout.items(entries) == [
            .entry(text(1)), group(.shell, entries[2], entries[3]), .subagent(entries[4], children: [.entry(entries[0]), .entry(entries[6])]), .entry(text(5)),
        ])
        entries.removeLast(2)
        #expect(TranscriptLayout.items(entries) == adopted)
        entries[1] = text(1, "edited")
        #expect(TranscriptLayout.items(entries) == [.entry(text(1, "edited"))] + adopted.dropFirst())
        entries[0] = text(0)
        #expect(TranscriptLayout.items(entries) == [
            .entry(text(0)), .entry(text(1, "edited")), group(.shell, entries[2], entries[3]), .entry(entries[4]),
        ])
    }

    @Test func aRunOfToolsStaysOpenAcrossBlankEntriesWhileTheTranscriptGrows() {
        for blank in [thinking(2, " \n"), text(2, "")] {
            forgetCachedLayouts()
            var entries = [text(0), call(1, "Bash"), blank]
            #expect(TranscriptLayout.items(entries) == [.entry(text(0)), .entry(call(1, "Bash"))])
            entries.append(call(3, "Bash"))
            #expect(TranscriptLayout.items(entries) == [.entry(text(0)), group(.shell, call(1, "Bash"), call(3, "Bash"))])
        }
    }

    @Test(arguments: 1...40) func growingATranscriptGivesTheSameLayoutAsStartingOver(seed: UInt64) {
        var random = SeededGenerator(state: seed &* 0x9E37_79B9_7F4A_7C15)
        var entries: [TranscriptEntry] = []
        for step in 0..<30 {
            if Int.random(in: 0..<12, using: &random) == 0, !entries.isEmpty {
                entries.removeLast()
            } else if Int.random(in: 0..<12, using: &random) == 0, let index = entries.indices.randomElement(using: &random) {
                entries[index] = randomEntry(entries[index].id, using: &random)
            } else {
                entries.append(randomEntry(step, using: &random))
            }
            let live = Bool.random(using: &random) ? randomEntry(Int.random(in: 0..<4, using: &random) == 0 ? step : 1000, using: &random) : nil
            let grown = TranscriptLayout.items(entries, live: live)
            #expect(grown == itemsFromScratch(entries, live: live), "seed \(seed), step \(step)")
        }
    }

    private func randomEntry(_ id: Int, using random: inout SeededGenerator) -> TranscriptEntry {
        let blank = Int.random(in: 0..<4, using: &random) == 0
        let finished = Int.random(in: 0..<5, using: &random) > 0
        switch Int.random(in: 0..<10, using: &random) {
        case 0: return TranscriptEntry(id: id, content: .user("go"))
        case 1, 2: return text(id, blank ? " " : "text", streaming: !finished)
        case 3: return thinking(id, blank ? "" : "thought", finished: finished)
        case 4, 5:
            let subagent = Int.random(in: 0..<6, using: &random)
            let parent = Bool.random(using: &random) && subagent > 0 ? "sub-\(Int.random(in: 0..<subagent, using: &random))" : nil
            return call(id, "Task", tool: "sub-\(subagent)", parent: parent, finished: finished)
        default:
            let name = ["Bash", "Read", "Grep", "TodoWrite"].randomElement(using: &random)!
            let parent = Int.random(in: 0..<3, using: &random) == 0 ? "sub-\(Int.random(in: 0..<6, using: &random))" : nil
            return call(id, name, parent: parent, finished: finished)
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
