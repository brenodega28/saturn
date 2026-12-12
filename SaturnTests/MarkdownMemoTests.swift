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
}
