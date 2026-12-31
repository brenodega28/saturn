import Foundation
import Testing
@testable import SaturnCore

@Suite struct CodeSyntaxTests {
    func kinds(_ line: String, _ language: CodeLanguage) -> [String: CodeToken.Kind] {
        Dictionary(CodeTokenizer.tokens(line, language: language).map { ($0.text, $0.kind) }, uniquingKeysWith: { first, _ in first })
    }

    @Test func languagesComeFromTheFileName() {
        #expect(CodeLanguage(path: "orders/views.py") == .python)
        #expect(CodeLanguage(path: "frontend/src/RefundDrawer.tsx") == .typescript)
        #expect(CodeLanguage(path: "Sources/App.swift") == .swift)
        #expect(CodeLanguage(path: "Makefile") == .shell)
        #expect(CodeLanguage(path: "LICENSE") == .plain)
    }

    @Test func pythonLinesAreHighlighted() {
        let tokens = kinds("    def refunds(self, request, pk=None):  # money", .python)
        #expect(tokens["def"] == .keyword)
        #expect(tokens["refunds"] == .function)
        #expect(tokens["None"] == .keyword)
        #expect(tokens["# money"] == .comment)
        #expect(kinds("@action(detail=True)", .python)["@action"] == .decorator)
        #expect(kinds("x = \"it's \\\"quoted\\\"\" + 42", .python)["\"it's \\\"quoted\\\"\""] == .string)
        #expect(kinds("x = 42", .python)["42"] == .number)
        #expect(kinds("class Refund(models.Model):", .python)["Refund"] == .type)
    }

    @Test func tokensRebuildTheLineExactly() {
        for line in ["    return Response(RefundSerializer(refund).data, status=201)  # ok", "const max = order.total - 1; /* c */ x", "", "\t\tlet a = \"unterminated"] {
            #expect(CodeTokenizer.tokens(line, language: line.contains("return") ? .python : .typescript).map(\.text).joined() == line)
        }
    }

    @Test func markdownAndTomlHaveTheirOwnRules() {
        #expect(CodeTokenizer.tokens("## Run it", language: .markdown).map(\.kind) == [.heading])
        #expect(CodeTokenizer.tokens("- uv sync", language: .markdown).map(\.kind) == [.keyword, .plain])
        #expect(CodeTokenizer.tokens("[project]", language: .toml).map(\.kind) == [.type])
        #expect(CodeTokenizer.tokens("name = \"shop\"", language: .toml).map(\.kind) == [.function, .punctuation, .string])
    }

    @Test func outlinesListClassesFunctionsAndHeadings() {
        let python = ["class OrdersViewSet(viewsets.ModelViewSet):", "    def get_queryset(self):", "        pass", "async def main():"]
        #expect(CodeOutline.symbols(python, language: .python) == [
            CodeSymbol(name: "OrdersViewSet", line: 1, kind: .type, depth: 0),
            CodeSymbol(name: "get_queryset", line: 2, kind: .function, depth: 1),
            CodeSymbol(name: "main", line: 4, kind: .function, depth: 0),
        ])
        let tsx = ["type Props = { a: number };", "export function RefundDrawer({ order }: Props) {", "export const useThing = async () => 1"]
        #expect(CodeOutline.symbols(tsx, language: .typescript).map(\.name) == ["Props", "RefundDrawer", "useThing"])
        #expect(CodeOutline.symbols(["# shop", "## Run it"], language: .markdown).map(\.depth) == [0, 1])
        #expect(CodeOutline.symbols(["    public func load() async {", "private struct Row: View {"], language: .swift).map(\.name) == ["load", "Row"])
    }

    @Test func fuzzyMatchingSkipsLettersAndPrefersFileNames() throws {
        let match = try #require(FuzzyMatch.match("ordser", in: "orders/serializers.py"))
        #expect(match.positions == [0, 1, 2, 5, 8, 9])
        #expect(FuzzyMatch.match("xyz", in: "orders/views.py") == nil)
        let name = try #require(FuzzyMatch.match("views", in: "orders/views.py"))
        let scattered = try #require(FuzzyMatch.match("views", in: "very/important/emails/workers/settings.py"))
        #expect(name.score > scattered.score)
    }

    @Test func tokenizerCoversAllLanguagesAndEdgeCases() {
        let cases: [(CodeLanguage, String)] = [
            (.swift, "@MainActor public final class Foo: Bar { let x = 3.14; /* c */ // end"),
            (.typescript, "export const fn = async (x: number) => `hi ${x}` + 0.5 /* block */"),
            (.javascript, "function run() { return 'it\\'s ok' + \"\\n\" } // comment"),
            (.python, "@router.get\nasync def fetch(self, n=123.45): # note"),
            (.rust, "pub(crate) async fn handle_req(req: Request) -> Result<(), Error> { /* open"),
            (.go, "func (s *Server) Handle(w http.ResponseWriter) { return nil } // ok"),
            (.ruby, "def self.run(arg) # ruby comment"),
            (.shell, "export PATH=\"/usr/bin:$PATH\" # shell"),
            (.json, #"{"enabled": true, "count": 42, "empty": null}"#),
            (.yaml, "enabled: true # yaml comment"),
            (.markdown, "  12. numbered item"),
            (.toml, "version = 1.2"),
            (.html, "<div class=\"hero\">Hello</div>"),
            (.css, ".card { color: #fff; /* note */ }"),
            (.plain, "plain text line 123"),
        ]
        for (lang, line) in cases {
            let tokens = CodeTokenizer.tokens(line, language: lang)
            #expect(tokens.map(\.text).joined() == line, "reconstruction failed for \(lang): \(line)")
        }
        // Specific token kind checks
        #expect(kinds("public final class Foo:", .swift)["Foo"] == .type)
        #expect(kinds("public func bar()", .swift)["bar"] == .function)
        #expect(kinds("let x = 1.foo", .swift)["1"] == .number)
        #expect(kinds("let x = 1.5", .swift)["1.5"] == .number)
        #expect(kinds("@MainActor struct A {}", .swift)["@MainActor"] == .decorator)
        #expect(kinds("@ alone", .swift)["@"] == .punctuation)
        #expect(kinds("/* unterminated", .swift)["/* unterminated"] == .comment)
        #expect(kinds("let s = \"café\"", .swift)["\"café\""] == .string)
    }

    @Test func outlineExtractsSymbolsAcrossAllLanguages() {
        #expect(CodeOutline.symbols([
            "@MainActor public final class AppState {",
            "    nonisolated override func render() {}",
            "    extension Foo.Bar {}",
            "    let notASymbol = 1",
        ], language: .swift) == [
            CodeSymbol(name: "AppState", line: 1, kind: .type, depth: 0),
            CodeSymbol(name: "render", line: 2, kind: .function, depth: 1),
            CodeSymbol(name: "Foo.Bar", line: 3, kind: .type, depth: 1),
        ])
        #expect(CodeOutline.symbols([
            "func (s *Server) Start() error {",
            "type Config struct {",
            "    func indentedNotTopLevel() {}",
        ], language: .go) == [
            CodeSymbol(name: "Start", line: 1, kind: .function, depth: 0),
            CodeSymbol(name: "Config", line: 2, kind: .type, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "pub(crate) async fn serve() {}",
            "  pub struct State {}",
            "impl Service {}",
        ], language: .rust) == [
            CodeSymbol(name: "serve", line: 1, kind: .function, depth: 0),
            CodeSymbol(name: "State", line: 2, kind: .type, depth: 1),
            CodeSymbol(name: "Service", line: 3, kind: .type, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "module Billing",
            "  def self.charge",
        ], language: .ruby) == [
            CodeSymbol(name: "Billing", line: 1, kind: .type, depth: 0),
            CodeSymbol(name: "self.charge", line: 2, kind: .function, depth: 1),
        ])
        #expect(CodeOutline.symbols([
            "[package]",
            "[[bin]]",
            "name = \"app\"",
        ], language: .toml) == [
            CodeSymbol(name: "package", line: 1, kind: .section, depth: 0),
            CodeSymbol(name: "bin", line: 2, kind: .section, depth: 0),
        ])
    }

    @Test func adversarialUnicodeEscapesAndEdgeCasesAcrossAllLanguages() {
        let adversarialLines: [String] = [
            "",
            "   \t  ",
            "\u{00A0}# unicode-space-comment",
            #"let s = "hello \"world\" \\ end" + 'a\'b' + `tmpl ${x}`"#,
            #"let trail = "unterminated escape \"#,
            #"let triple = """hello café 🚀"""#,
            "let keycap = 1\u{FE0F}\u{20E3} + 2 + 0xFF + 1_000.5 + .5 + 1.foo",
            "let emoji = \"👨‍👩‍👧‍👦 café 函数 e\u{0301}\" // 注释 🎉",
            "/* outer /* inner */ tail */ let ok = /*/ still comment",
            "@MainActor @objc.name @ func café(x: Int) -> String { return \"\\(x)\" }",
            "let arabic = ١٢٣.٤٥ + 42",
            "const re = /[a-z]+\\d*/gi; // regex",
            "- ",
            "  123. list item with 🚀",
            "key-name.sub = 'single' # toml",
            "key = ",
            "\"quoted-toml-line\"",
            String(repeating: "let x = 1 + ", count: 200) + "\"end\"",
        ]
        for lang in CodeLanguage.allCases {
            for line in adversarialLines {
                let tokens = CodeTokenizer.tokens(line, language: lang)
                #expect(tokens.map(\.text).joined() == line, "reconstruction failed for \(lang): \(line)")
                for token in tokens {
                    #expect(token.text.utf8.count == String(token.text).utf8.count)
                }
            }
        }

        // Keycap emoji 1️⃣ must not be split into .number("1") + combining marks
        let keycapTokens = CodeTokenizer.tokens("1\u{FE0F}\u{20E3}", language: .swift)
        #expect(keycapTokens == [CodeToken("1\u{FE0F}\u{20E3}", .punctuation)])

        // Escaped backslash right before closing quote terminates string
        let escapedBackslash = CodeTokenizer.tokens(#"let a = "abc\\" + 42"#, language: .swift)
        #expect(escapedBackslash.contains(CodeToken(#""abc\\""#, .string)))
        #expect(escapedBackslash.contains(CodeToken("42", .number)))

        // `/*/` does not prematurely close on its own opening `*`
        let slashStarSlash = CodeTokenizer.tokens("/*/ still comment", language: .swift)
        #expect(slashStarSlash == [CodeToken("/*/ still comment", .comment)])

        // TOML recognizes Unicode horizontal whitespace before `#` and `[`
        #expect(CodeTokenizer.tokens("\u{00A0}# note", language: .toml) == [CodeToken("\u{00A0}# note", .comment)])
        #expect(CodeTokenizer.tokens("\u{3000}[section]", language: .toml) == [CodeToken("\u{3000}[section]", .type)])
    }

    @Test func adversarialOutlineParityAcrossAllLanguages() {
        #expect(CodeOutline.symbols([
            "def café():",
            "async def résumé():",
            "class 数据:",
            "async",
            "def ",
        ], language: .python) == [
            CodeSymbol(name: "café", line: 1, kind: .function, depth: 0),
            CodeSymbol(name: "résumé", line: 2, kind: .function, depth: 0),
            CodeSymbol(name: "数据", line: 3, kind: .type, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "export default const nope = () => 1",
            "export const ok=(a) => a",
            "const run = async(x) => x",
            "export default async function serve() {}",
            "const notFn = 42",
        ], language: .typescript) == [
            CodeSymbol(name: "ok", line: 2, kind: .function, depth: 0),
            CodeSymbol(name: "run", line: 3, kind: .function, depth: 0),
            CodeSymbol(name: "serve", line: 4, kind: .function, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "@MainActor public final actor Store {",
            "@ func bad()",
            "open class Base {}",
            "func résumé() {}",
        ], language: .swift) == [
            CodeSymbol(name: "Store", line: 1, kind: .type, depth: 0),
            CodeSymbol(name: "Base", line: 3, kind: .type, depth: 0),
            CodeSymbol(name: "résumé", line: 4, kind: .function, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "func (s *Srv)Handle() {}",
            "func (unterminated",
            "type 日本語 struct {}",
        ], language: .go) == [
            CodeSymbol(name: "Handle", line: 1, kind: .function, depth: 0),
            CodeSymbol(name: "日本語", line: 3, kind: .type, depth: 0),
        ])
        #expect(CodeOutline.symbols([
            "pub(in crate::net) async fn connect() {}",
            "pub(unterminated",
            "[[]",
            "[a[b]",
        ], language: .rust) == [
            CodeSymbol(name: "connect", line: 1, kind: .function, depth: 0),
        ])
        #expect(CodeOutline.symbols(["[[]", "[a[b]", "[[tool.uv]]"], language: .toml) == [
            CodeSymbol(name: "a[b", line: 2, kind: .section, depth: 0),
            CodeSymbol(name: "tool.uv", line: 3, kind: .section, depth: 0),
        ])
    }
}

@Suite struct CodeWorkspaceTests {
    func write(_ text: String, _ path: String, in repo: TestRepository) throws {
        let url = repo.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func aWorktreeSnapshotMarksChangesAgainstItsBaseBranch() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try write("a\nb\nc\nd\n", "orders/views.py", in: repo)
        try write("ignored\n", "build/out.txt", in: repo)
        try write("build/\n", ".gitignore", in: repo)
        try await repo.git.run(["add", "."], in: repo.root)
        try await repo.git.run(["commit", "-m", "Base"], in: repo.root)
        try await repo.git.run(["checkout", "-b", "crew/dev/task"], in: repo.root)
        try write("a\nB\nc\nd\ne\n", "orders/views.py", in: repo)
        try write("x\ny\n", "orders/tests/test_refunds.py", in: repo)
        try await repo.git.run(["add", "."], in: repo.root)
        try await repo.git.run(["commit", "-m", "Work"], in: repo.root)
        try write("draft\n", "notes.md", in: repo)

        let snapshot = try await CodeWorkspace(root: repo.root, baseBranch: "main", git: repo.git).snapshot()

        #expect(snapshot.files == [".gitignore", "README.md", "notes.md", "orders/tests/test_refunds.py", "orders/views.py"])
        #expect(snapshot.changes["orders/views.py"] == CodeFileChange(status: .modified, lines: [2...2, 5...5]))
        #expect(snapshot.changes["orders/tests/test_refunds.py"] == CodeFileChange(status: .added, lines: [1...2]))
        #expect(snapshot.changes["notes.md"] == CodeFileChange(status: .added, lines: [1...1]))
        #expect(snapshot.changes["README.md"] == nil)
        #expect(snapshot.changes["orders/views.py"]?.addedLineCount == 2)
    }

    @Test func theMainCheckoutShowsUncommittedChanges() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try write("hello\nworld\n", "README.md", in: repo)
        let snapshot = try await CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git).snapshot()
        #expect(snapshot.changes == ["README.md": CodeFileChange(status: .modified, lines: [2...2])])
    }

    @Test func documentsAreTextBinaryOrTooLarge() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "code-docs-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "one\r\ntwo\n".write(to: folder.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try Data([0x89, 0x50, 0x00, 0x01]).write(to: folder.appending(path: "b.png"))
        try Data(count: CodeWorkspace.maxDocumentBytes + 1).write(to: folder.appending(path: "c.bin"))

        #expect(CodeWorkspace.document(at: folder.appending(path: "a.txt")) == .text(lines: ["one", "two"]))
        #expect(CodeWorkspace.document(at: folder.appending(path: "b.png")) == .binary)
        #expect(CodeWorkspace.document(at: folder.appending(path: "c.bin")) == .tooLarge(bytes: CodeWorkspace.maxDocumentBytes + 1))
        #expect(CodeWorkspace.document(at: folder.appending(path: "nope")) == .missing)
    }

    @Test func textSearchFindsLinesCaseInsensitively() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try write("x = 1\n    gateway.refund(order)\n", "views.py", in: repo)
        let hits = await CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git).search("REFUND", in: ["README.md", "views.py"])
        #expect(hits == [CodeSearchHit(path: "views.py", line: 2, text: "gateway.refund(order)", matchStart: 8, matchLength: 6)])

        // Respects file filter list even when git grep finds matches in other files
        let filtered = await CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git).search("REFUND", in: ["README.md"])
        #expect(filtered.isEmpty)
        #expect(await CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git).search("REFUND", in: []).isEmpty)
    }

    @Test func textSearchFindsEveryLineOfAFileWithWindowsLineEndings() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        try write("refund one\r\nother\r\nrefund two\r\n", "windows.py", in: repo)
        try write("refund three\n", "zebra.py", in: repo)
        let hits = await CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git).search("refund", in: ["windows.py", "zebra.py"])
        #expect(hits.map { "\($0.path):\($0.line):\($0.text)" } == ["windows.py:1:refund one", "windows.py:3:refund two", "zebra.py:1:refund three"])
    }

    @Test func searchHandlesLeadingDashMetacharactersUnicodeFilenamesAndNonGitFallback() async throws {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        let trickyFile = "sp ace:café.txt"
        try write(
            "  --flag-value=1\n  regex .*+?[]()^$ match\n  CAFÉ latte\n  repeat hit 1\n  repeat hit 2\n  repeat hit 3\n",
            trickyFile,
            in: repo
        )
        let workspace = CodeWorkspace(root: repo.root, baseBranch: nil, git: repo.git)

        // Leading '-' query must not be treated as a git grep flag
        let dashHits = await workspace.search("--flag-value", in: [trickyFile])
        #expect(dashHits == [CodeSearchHit(path: trickyFile, line: 1, text: "--flag-value=1", matchStart: 0, matchLength: 12)])

        // Regex metacharacters searched literally (-F)
        let metaHits = await workspace.search(".*+?[]()^$", in: [trickyFile])
        #expect(metaHits.map(\.line) == [2])

        // Non-ASCII case-insensitive search (locale-independent)
        let unicodeHits = await workspace.search("café", in: [trickyFile])
        #expect(unicodeHits == [CodeSearchHit(path: trickyFile, line: 3, text: "CAFÉ latte", matchStart: 0, matchLength: 4)])

        // Empty, whitespace, newline, and zero-limit queries
        #expect(await workspace.search("", in: [trickyFile]).isEmpty)
        #expect(await workspace.search("   \t ", in: [trickyFile]).isEmpty)
        #expect(await workspace.search("repeat\nhit", in: [trickyFile]).isEmpty)
        #expect(await workspace.search("repeat", in: [trickyFile], limit: 0).isEmpty)

        // Result cap
        let capped = await workspace.search("repeat hit", in: [trickyFile], limit: 2)
        #expect(capped.count == 2)

        // Non-git directory fallback
        let nonGit = FileManager.default.temporaryDirectory.appending(path: "non-git-search-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nonGit, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nonGit) }
        try "line one\n  --dash-token\n  CAFÉ\n".write(to: nonGit.appending(path: "note.txt"), atomically: true, encoding: .utf8)
        let nonGitWorkspace = CodeWorkspace(root: nonGit, baseBranch: nil, git: repo.git)
        let fallbackDash = await nonGitWorkspace.search("--dash-token", in: ["note.txt"])
        #expect(fallbackDash.map(\.line) == [2])
        let fallbackUnicode = await nonGitWorkspace.search("café", in: ["note.txt"])
        #expect(fallbackUnicode.map(\.line) == [3])
    }

    @Test func textLineCountMatchesDocumentLineCount() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "line-count-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        for (index, content) in ["", "one", "one\n", "one\ntwo", "one\ntwo\n", "\n", "\n\n", "a\r\nb\r\n", "café\nnaïve\n"].enumerated() {
            let url = dir.appending(path: "f\(index).txt")
            try content.write(to: url, atomically: true, encoding: .utf8)
            guard case .text(let lines) = CodeWorkspace.document(at: url) else {
                Issue.record("expected text for case \(index)")
                continue
            }
            #expect(CodeWorkspace.textLineCount(at: url) == lines.count, "mismatch for case \(index)")
        }
        let binURL = dir.appending(path: "bin.dat")
        try Data([0x01, 0x00, 0x02]).write(to: binURL)
        #expect(CodeWorkspace.textLineCount(at: binURL) == nil)
    }

    @Test func unifiedDiffHunksBecomeAddedLineRanges() {
        let diff = """
        diff --git a/a.py b/a.py
        --- a/a.py
        +++ b/a.py
        @@ -3 +3,2 @@ def x():
        @@ -10,2 +11,0 @@
        @@ -20 +20 @@
        diff --git a/gone.py b/gone.py
        --- a/gone.py
        +++ /dev/null
        @@ -1,3 +0,0 @@
        """
        #expect(CodeWorkspace.addedLines(inUnifiedDiff: diff) == ["a.py": [3...4, 20...20]])
    }
}

@Suite struct CodeTreeTests {
    @Test func rowsShowFoldersFirstAndOnlyInsideExpandedFolders() {
        let tree = CodeTree(files: ["b.py", "orders/views.py", "orders/tests/test_a.py", "a.md", "payments/gateway.py", "orders/__init__.py"])

        #expect(tree.rows(expanded: []).map(\.id) == ["d:orders", "d:payments", "f:a.md", "f:b.py"])
        #expect(tree.rows(expanded: ["orders", "orders/tests"]).map(\.id) == [
            "d:orders", "d:orders/tests", "f:orders/tests/test_a.py", "f:orders/__init__.py", "f:orders/views.py",
            "d:payments", "f:a.md", "f:b.py",
        ])
        #expect(tree.rows(expanded: ["orders/tests"]).map(\.id) == ["d:orders", "d:payments", "f:a.md", "f:b.py"])
        #expect(tree.rows(expanded: ["orders"]).first { $0.path == "orders/views.py" }?.depth == 1)
    }
}

