import SaturnCore
import SaturnUI
import SwiftUI

@MainActor
enum RenderingFixtures {
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    static let all: [ViewFixture] = [
        ViewFixture(view: "DiffBodyView", name: "unified", size: CGSize(width: 900, height: 420)) {
            diffBody(.unified)
        },
        ViewFixture(view: "DiffBodyView", name: "split", size: CGSize(width: 1200, height: 420)) {
            diffBody(.split)
        },
        ViewFixture(view: "FileChips", name: "default", size: CGSize(width: 760, height: 44)) {
            FileChips(paths: changedPaths, current: "Sources/Refund.swift", select: { _ in })
        },
        ViewFixture(view: "CodeStyle", name: "swift", size: CGSize(width: 760, height: 300)) {
            highlightedCode
        },
        ViewFixture(view: "MarkdownText", name: "settled", size: CGSize(width: 760, height: 780)) {
            MarkdownText(text: markdown).padding(20).frame(maxHeight: .infinity, alignment: .top)
        },
        ViewFixture(view: "MarkdownText", name: "streaming", size: CGSize(width: 760, height: 620)) {
            MarkdownText(text: partialMarkdown, isStreaming: true).padding(20).frame(maxHeight: .infinity, alignment: .top)
        },
        ViewFixture(view: "TranscriptItemView", name: "conversation", size: CGSize(width: 760, height: 760)) {
            transcript
        },
    ]

    static func diffBody(_ layout: DiffLayout) -> some View {
        DiffBodyView(
            rows: DiffRows(diff: files[1], pins: [], lineLimit: nil),
            layout: layout,
            language: CodeLanguage(path: files[1].path),
            selection: nil,
            onSelectLine: { _, _ in },
            pinContent: { _ in EmptyView() },
            composer: { EmptyView() }
        )
        .frame(maxHeight: .infinity, alignment: .top)
    }

    static var highlightedCode: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(code.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Text(CodeStyle.highlighted(line, language: .swift)).font(Tokens.mono(12.5)).frame(height: 18)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static var transcript: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(TranscriptLayout.items(entries)) { item in
                TranscriptItemView(item: item, root: "/repo")
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    static let changedPaths = RunChangeSet(
        runId: 1,
        branches: [BranchChanges(
            agent: Agent(id: 9, projectId: 1, role: "builder", name: "Builder 1", status: .working, task: "Refunds", taskId: 11, createdAt: now, updatedAt: now),
            branch: "crew/builder-1/refunds", base: "main", files: files
        )]
    ).paths

    static let entries: [TranscriptEntry] = [
        TranscriptEntry(id: 100, content: .user("Round refunds to whole cents and add a test.")),
        TranscriptEntry(id: 101, content: .thinking(ThinkingBlock(text: "The amount is a Double, so rounding belongs in one place.", isFinished: true, startedAt: now, finishedAt: now.addingTimeInterval(4)))),
    ] + toolEntries + [
        TranscriptEntry(id: 102, content: .assistant("Refunds now round to **whole cents** in `Refund.total`.\n\n- Added two tests\n- Kept the public API unchanged")),
        TranscriptEntry(id: 103, content: .interrupted),
    ]

    static let toolEntries = Transcript(lines: [
        #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/repo/Sources/Refund.swift"}},{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/repo/Tests/RefundTests.swift"}},{"type":"tool_use","id":"t3","name":"Edit","input":{"file_path":"/repo/Sources/Refund.swift","old_string":"amount * rate","new_string":"(amount * rate).rounded()"}},{"type":"tool_use","id":"t4","name":"Bash","input":{"command":"swift test --filter RefundTests","description":"Run the refund tests"}}]}}"#,
        #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"struct Refund {}"},{"type":"tool_result","tool_use_id":"t2","content":"import Testing"},{"type":"tool_result","tool_use_id":"t3","content":"ok"},{"type":"tool_result","tool_use_id":"t4","content":"2 tests passed"}]}}"#,
    ]).entries

    static let files = UnifiedDiffParser.parse("""
    diff --git a/README.md b/README.md
    --- a/README.md
    +++ b/README.md
    @@ -1,2 +1,3 @@
     # Refunds
    -Rounds down.
    +Rounds to whole cents.
    +See `Refund.total`.
    diff --git a/Sources/Refund.swift b/Sources/Refund.swift
    --- a/Sources/Refund.swift
    +++ b/Sources/Refund.swift
    @@ -1,9 +1,12 @@ struct Refund
     import Foundation
     
     struct Refund {
    -    let amount: Double
    -    let rate = 0.5
    +    let cents: Int
    +    let rate: Double
    +    static let limit = 10_000
     
    -    func total() -> Double { amount * rate }
    +    // Rounds to the nearest cent.
    +    func total() -> Int {
    +        Int((Double(cents) * rate).rounded())
    +    }
     }
    @@ -40,4 +43,4 @@ enum RefundError
     enum RefundError: Error {
    -    case tooLarge
    +    case tooLarge(limit: Int, reason: String)
         case closed
     }

    """)

    static let code = """
    import Foundation

    // Rounds a refund to whole cents.
    @MainActor
    final class RefundStore: Sendable {
        private let limit = 10_000
        func total(_ amount: Double, name: String = "refund") async throws -> Int {
            guard amount > 0 else { throw RefundError.closed }
            return Int((amount * 0.5).rounded()) /* cents */
        }
    }
    """

    static let markdown = """
    # Refund rounding

    Amounts are **rounded once**, in `Refund.total`, and *never* in the [views](https://example.com).

    ## What changed

    1. Store cents as an integer
    2. Round after multiplying
       - Half a cent rounds up
       - Zero stays zero

    - [x] Tests added
    - [ ] Changelog

    > Existing records keep their value.

    | Case | Before | After |
    | --- | ---: | ---: |
    | Half | 0.5 | 1 |
    | Large | 9999.99 | 10000 |

    ```swift
    func total() -> Int {
        // Whole cents
        Int((Double(cents) * rate).rounded())
    }
    ```

    ---

    Done.
    """

    static let partialMarkdown = markdown.components(separatedBy: "    // Whole cents")[0] + "    // Whole"
}
