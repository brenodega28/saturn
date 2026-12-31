import Foundation
import Testing
@testable import SaturnCore

@Suite struct MarkdownBlocksTests {
    @Test func parsesHeadingsParagraphsAndRules() {
        let blocks = MarkdownParser.blocks("# Title\n\nFirst line\nsecond line\n\n---\n### Sub ###")

        #expect(blocks == [
            .heading(level: 1, text: "Title"),
            .paragraph("First line\nsecond line"),
            .rule,
            .heading(level: 3, text: "Sub"),
        ])
    }

    @Test func parsesNestedBulletAndNumberedLists() {
        let blocks = MarkdownParser.blocks("- one\n  - nested\n- two\n\n1. first\n2) second\n   continued")

        #expect(blocks == [
            .list(ordered: false, items: [
                MarkdownListItem(text: "one", depth: 0),
                MarkdownListItem(text: "nested", depth: 1),
                MarkdownListItem(text: "two", depth: 0),
            ]),
            .list(ordered: true, items: [
                MarkdownListItem(text: "first", number: 1),
                MarkdownListItem(text: "second\ncontinued", number: 2),
            ]),
        ])
    }

    @Test func keepsLooseListsTogetherAndReadsTaskBoxes() {
        let blocks = MarkdownParser.blocks("- [x] done\n\n- [ ] todo\n\nAfter")

        #expect(blocks == [
            .list(ordered: false, items: [
                MarkdownListItem(text: "done", isChecked: true),
                MarkdownListItem(text: "todo", isChecked: false),
            ]),
            .paragraph("After"),
        ])
    }

    @Test func readsTaskBoxesInOrderedAndNestedLists() {
        let blocks = MarkdownParser.blocks("1. [X] shipped\n   - [ ] follow up\n2. plain")

        #expect(blocks == [
            .list(ordered: true, items: [
                MarkdownListItem(text: "shipped", number: 1, isChecked: true),
                MarkdownListItem(text: "follow up", depth: 1, isChecked: false),
                MarkdownListItem(text: "plain", number: 2),
            ]),
        ])
    }

    @Test func plainListItemsAndLookalikesAreNotTasks() {
        let blocks = MarkdownParser.blocks("- item\n- [link](https://example.com)\n- [x]\n- []  empty")

        #expect(blocks == [
            .list(ordered: false, items: [
                MarkdownListItem(text: "item"),
                MarkdownListItem(text: "[link](https://example.com)"),
                MarkdownListItem(text: "[x]"),
                MarkdownListItem(text: "[]  empty"),
            ]),
        ])
    }

    @Test func splitsFrontMatterScalarsAndLists() {
        let split = MarkdownFrontMatter.split("---\ntitle: \"Spec: viewer\"\nstatus: draft\nlinked_runs:\n  - 12\n  - '14'\ntags: [ui, markdown]\nempty:\n---\n\n# Body\ntext")

        #expect(split.fields.map(\.key) == ["title", "status", "linked_runs", "tags", "empty"])
        #expect(split.fields.map(\.value) == ["Spec: viewer", "draft", "12, 14", "ui, markdown", ""])
        #expect(split.body == "# Body\ntext")
    }

    @Test func textWithoutFrontMatterIsUnchanged() {
        let text = "# Title\n\n---\nkey: value\n---"
        let split = MarkdownFrontMatter.split(text)

        #expect(split.fields.isEmpty)
        #expect(split.body == text)
    }

    @Test func unterminatedFrontMatterIsLeftAsBody() {
        let text = "---\ntitle: Draft\nstatus: draft\n\n# Body"
        let split = MarkdownFrontMatter.split(text)

        #expect(split.fields.isEmpty)
        #expect(split.body == text)
    }

    @Test func leadingRuleAroundProseIsNotFrontMatter() {
        let text = "---\nJust a paragraph between rules.\n---\nMore"
        let split = MarkdownFrontMatter.split(text)

        #expect(split.fields.isEmpty)
        #expect(split.body == text)
    }

    @Test func boldLineIsNotAListItem() {
        #expect(MarkdownParser.blocks("**Bold** start") == [.paragraph("**Bold** start")])
    }

    @Test func parsesFencedCodeWithLanguage() {
        let blocks = MarkdownParser.blocks("Look:\n```swift\nlet a = 1\n\nlet b = 2\n```\nDone")

        #expect(blocks == [
            .paragraph("Look:"),
            .code(language: "swift", code: "let a = 1\n\nlet b = 2", isClosed: true),
            .paragraph("Done"),
        ])
    }

    @Test func toleratesAnUnclosedFenceWhileStreaming() {
        let blocks = MarkdownParser.blocks("Here:\n```py\nprint(1)\n# not a heading")

        #expect(blocks == [
            .paragraph("Here:"),
            .code(language: "py", code: "print(1)\n# not a heading", isClosed: false),
        ])
    }

    @Test func fenceNeedsAMatchingClosingRun() {
        let blocks = MarkdownParser.blocks("````\n```\ninner\n```\n````")

        #expect(blocks == [.code(language: nil, code: "```\ninner\n```", isClosed: true)])
    }

    @Test func parsesBlockQuotesRecursively() {
        let blocks = MarkdownParser.blocks("> # Note\n> - a\n>\n> text\nafter")

        #expect(blocks == [
            .quote([.heading(level: 1, text: "Note"), .list(ordered: false, items: [MarkdownListItem(text: "a")]), .paragraph("text")]),
            .paragraph("after"),
        ])
    }

    @Test func parsesTablesWithAlignmentAndRaggedRows() {
        let blocks = MarkdownParser.blocks("| Name | Count | Note |\n|:-----|------:|:----:|\n| a | 1 |\n| b \\| c | 2 | x | extra |\n\nEnd")

        #expect(blocks == [
            .table(
                header: ["Name", "Count", "Note"],
                alignments: [.leading, .trailing, .center],
                rows: [["a", "1", ""], ["b | c", "2", "x"]]
            ),
            .paragraph("End"),
        ])
    }

    @Test func tableHeaderWithoutDelimiterYetStaysAParagraph() {
        #expect(MarkdownParser.blocks("| a | b |") == [.paragraph("| a | b |")])
    }

    @Test func paragraphStopsAtABlockStart() {
        let blocks = MarkdownParser.blocks("Intro\n- item\n```\ncode")

        #expect(blocks == [
            .paragraph("Intro"),
            .list(ordered: false, items: [MarkdownListItem(text: "item")]),
            .code(language: nil, code: "code", isClosed: false),
        ])
    }

    @Test func emptyTextHasNoBlocks() {
        #expect(MarkdownParser.blocks("").isEmpty)
        #expect(MarkdownParser.blocks("\n  \n").isEmpty)
    }

    @Test func incrementalParserMatchesFullParseAtEveryStreamingBoundary() {
        let document = """
        # Top Heading ###

        First paragraph line one
        line two before a table
        | Col A | Col B | Col C |
        |:------|------:|:-----:|
        | a \\| b | 1 | x |
        | c | 2 |

        - [x] loose item one

        - [ ] loose item two
          continued line
          - nested bullet

        1. ordered one
        2) ordered two

        > # Quoted heading
        > - quoted item
        >
        > quoted para

        ---

        ````swift
        ```
        let x = 1
        ```
        ````

        ~~~python
        def f():
            return 42
        ~~~

        Final paragraph.
        """

        // Test 1-byte, 3-byte, 7-byte, and CRLF streaming chunks
        for step in [1, 3, 7, 19] {
            var parser = IncrementalMarkdownParser()
            var offset = 0
            let utf8 = document.utf8
            let total = utf8.count
            while offset < total {
                offset = min(total, offset + step)
                var idx = utf8.index(utf8.startIndex, offsetBy: offset)
                while idx < document.endIndex && idx > document.startIndex && document.index(after: idx) == idx {
                    idx = utf8.index(after: idx)
                }
                let prefix = String(document[..<idx])
                let incremental = parser.parse(prefix)
                let full = MarkdownParser.blocks(prefix)
                #expect(incremental == full, "Mismatch at step=\(step), offset=\(offset)")
            }
        }

        // CRLF parity
        let crlf = document.replacingOccurrences(of: "\n", with: "\r\n")
        var crlfParser = IncrementalMarkdownParser()
        for cut in stride(from: 5, through: crlf.utf8.count, by: 11) {
            let idx = crlf.utf8.index(crlf.utf8.startIndex, offsetBy: cut)
            let prefix = String(crlf[..<idx])
            #expect(crlfParser.parse(prefix) == MarkdownParser.blocks(prefix))
        }
        #expect(crlfParser.parse(crlf) == MarkdownParser.blocks(crlf))

        // Divergent reset when text changes from an earlier prefix
        var resetParser = IncrementalMarkdownParser()
        _ = resetParser.parse("# Old\n\nParagraph\n\nMore")
        let replaced = resetParser.parse("## Replaced\n\nNew content")
        #expect(replaced == MarkdownParser.blocks("## Replaced\n\nNew content"))
    }

    @Test func incrementalParserAdversarialFuzzMatchesFullParse() {
        let adversarial = [
            "#",
            "##   ",
            "# ###",
            "### Title   ###   ",
            "####### Not a heading",
            "Setext-like title",
            "===",
            "Another line",
            "---",
            "    indented code-like paragraph",
            "    second indented line",
            "\u{00A0}\u{3000}",
            "Paragraph right before table",
            "| Col 1 | Col 2 |",
            "|:---|---:|",
            "| cell 🚀 | café \\| bar |",
            "",
            "- loose item one",
            "  indented continuation",
            "",
            "  - nested loose child",
            "",
            "- - -",
            "- new list after rule",
            "",
            "1. ordered item",
            "",
            "2) second ordered",
            "1234567890. ten digits is not list",
            "",
            "> Multi-paragraph quote 1",
            ">",
            "> > Nested quote",
            "> - quoted list",
            "Paragraph immediately after quote",
            "",
            "~~~ts",
            "const a = `hello`;",
            "```",
            "~~~",
            "",
            "`````swift",
            "````",
            "let emoji = \"👨‍👩‍👧‍👦\"",
            "````",
            "`````",
            "",
            "```python",
            "# unclosed fence at end of stream",
            "def f(): return 1",
        ].joined(separator: "\n")

        let scalarBoundaries = Array(adversarial.unicodeScalars.indices) + [adversarial.endIndex]

        // 1. Every single scalar boundary (1-scalar streaming)
        var oneByOne = IncrementalMarkdownParser()
        for end in scalarBoundaries {
            let prefix = String(adversarial[..<end])
            #expect(oneByOne.parse(prefix) == MarkdownParser.blocks(prefix))
        }

        // 2. Deterministic pseudo-random chunk sizes across 5 seeds
        for seed in UInt64(1)...5 {
            var state = seed &* 6364136223846793005 &+ 1
            var parser = IncrementalMarkdownParser()
            var pos = 0
            while pos < scalarBoundaries.count - 1 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let step = Int((state >> 33) % 23) + 1
                pos = min(scalarBoundaries.count - 1, pos + step)
                let prefix = String(adversarial[..<scalarBoundaries[pos]])
                #expect(parser.parse(prefix) == MarkdownParser.blocks(prefix), "seed=\(seed) pos=\(pos)")
            }
        }

        // 3. CRLF streaming cut directly between \r and \n at every single line break
        let crlf = adversarial.replacingOccurrences(of: "\n", with: "\r\n")
        var crlfParser = IncrementalMarkdownParser()
        let crlfUtf8 = crlf.utf8
        var idx = crlfUtf8.startIndex
        while idx < crlfUtf8.endIndex {
            let b = crlfUtf8[idx]
            idx = crlfUtf8.index(after: idx)
            if b == 0x0D || b == 0x0A {
                let prefix = String(crlf[..<idx])
                #expect(crlfParser.parse(prefix) == MarkdownParser.blocks(prefix))
            }
        }
        #expect(crlfParser.parse(crlf) == MarkdownParser.blocks(crlf))

        // 4. Shrinking and prefix mutation safely fall back to exact full parse
        var editParser = IncrementalMarkdownParser()
        let fullBlocks = editParser.parse(adversarial)
        #expect(fullBlocks == MarkdownParser.blocks(adversarial))
        let shrunk = String(adversarial.prefix(adversarial.count / 3))
        #expect(editParser.parse(shrunk) == MarkdownParser.blocks(shrunk))
        let mutated = "X" + String(adversarial.dropFirst())
        #expect(editParser.parse(mutated) == MarkdownParser.blocks(mutated))
    }
}
