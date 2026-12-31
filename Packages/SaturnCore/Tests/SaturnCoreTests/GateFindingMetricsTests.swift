import Foundation
import Testing
@testable import SaturnCore

@Suite struct GateFindingMetricsTests {
    @Test func sizeNamesTheTwoLargestFilesAndCountsTheRest() throws {
        let changes = [
            SizedChange(path: "a.swift", lines: 40), SizedChange(path: "b.swift", lines: 500),
            SizedChange(path: "c.swift", lines: 120), SizedChange(path: "d.swift", lines: 5),
        ]
        let finding = try #require(SizeScanner.scan(changes, maxLines: 400, maxFiles: 25, agentName: "Dev 1"))
        #expect(finding.value == 665 && finding.limit == 400)
        #expect(finding.files == [
            GateFindingFile(path: "b.swift", note: "+500"),
            GateFindingFile(path: "c.swift", note: "+120"),
            GateFindingFile(path: "+2 more files"),
        ])
        #expect(finding.title == "Large change: 665 lines in 4 files")
    }

    @Test func sizeListsOnlyWhatThereIs() throws {
        let two = try #require(SizeScanner.scan([SizedChange(path: "a", lines: 300), SizedChange(path: "b", lines: 300)], maxLines: 400, maxFiles: 25, agentName: nil))
        #expect(two.files == [GateFindingFile(path: "a", note: "+300"), GateFindingFile(path: "b", note: "+300")])
        let three = try #require(SizeScanner.scan((1...3).map { SizedChange(path: "f\($0)", lines: 200) }, maxLines: 400, maxFiles: 25, agentName: nil))
        #expect(three.files?.last == GateFindingFile(path: "+1 more file"))
        #expect(SizeScanner.scan([SizedChange(path: "a", lines: 10)], maxLines: 400, maxFiles: 25, agentName: nil) == nil)
    }

    @Test func complexityCarriesItsMeasureLimitAndFirstBranchLine() throws {
        var diff = ScannedDiff()
        diff.added = [ScannedLine(file: "rules.py", line: 3, text: "x = 1")] + (7...36).map { ScannedLine(file: "rules.py", line: $0, text: "    if a && b: return x") }
        let finding = try #require(ComplexityScanner.scan(diff, limit: 20, agentName: "Dev 1").first)
        #expect(finding.value == 60 && finding.limit == 20)
        #expect(finding.files == [GateFindingFile(path: "rules.py", note: ":7")])
        #expect(finding.line == nil)
    }

    @Test func duplicationCarriesTheTotalLimitAndFirstDuplicatedLine() throws {
        let block = (1...8).map { "    let value\($0) = compute(\($0))" }
        var diff = ScannedDiff()
        diff.added = block.enumerated().map { ScannedLine(file: "new.swift", line: $0.offset + 10, text: $0.element) }
        let findings = DuplicationScanner.scan(
            diff, worktree: URL(fileURLWithPath: "/nonexistent"), trackedFiles: ["old.swift", "new.swift"], limit: 4, agentName: "Dev 1",
            contents: ["old.swift": block.joined(separator: "\n"), "new.swift": ([String](repeating: "", count: 9) + block).joined(separator: "\n")]
        )
        let finding = try #require(findings.first)
        #expect(finding.value == 8 && finding.limit == 4)
        #expect(finding.files == [GateFindingFile(path: "new.swift", note: ":10")])
    }

    @Test func duplicationFindsCopiesInFilesGitTreatsAsBinary() async throws {
        let block = (1...8).map { "    let value\($0) = compute(\($0))" }
        #expect(try await duplicatedFiles(adding: block, copiedFrom: block, attributes: "*.swift -diff\n") == ["new.swift"])
    }

    @Test func duplicationFindsCopiesSpelledWithDecomposedAccents() async throws {
        let composed = (1...8).map { "    let caf\u{E9}\($0) = pr\u{E9}parer\u{E9}(\($0))" }
        let decomposed = composed.map(\.decomposedStringWithCanonicalMapping)
        #expect(try await duplicatedFiles(adding: composed, copiedFrom: decomposed, attributes: "") == ["new.swift"])
    }

    private func duplicatedFiles(adding added: [String], copiedFrom original: [String], attributes: String) async throws -> [String?] {
        let repo = try await TestRepository.make()
        defer { repo.delete() }
        var files = [".gitattributes": attributes, "old.swift": original.joined(separator: "\n"), "new.swift": added.joined(separator: "\n")]
        for index in 1...20 { files["other\(index).swift"] = "struct Other\(index) {}\n" }
        for (path, text) in files { try Data(text.utf8).write(to: repo.root.appending(path: path)) }
        try await repo.git.run(["add", "."], in: repo.root)
        try await repo.git.run(["commit", "-m", "Files"], in: repo.root)
        var diff = ScannedDiff()
        diff.added = added.enumerated().map { ScannedLine(file: "new.swift", line: $0.offset + 1, text: $0.element) }
        return DuplicationScanner.scan(diff, worktree: repo.root, trackedFiles: files.keys.sorted(), limit: 4, agentName: "Dev 1").map(\.file)
    }

    @Test func metricsEncodeAsValueLimitAndFilesAndOlderFindingsDecode() throws {
        let finding = GateFinding(
            kind: .size, severity: .blocking, title: "Large change", detail: "Split it.", agentName: "Dev 1",
            value: 665, limit: 400, files: [GateFindingFile(path: "b.swift", note: "+500"), GateFindingFile(path: "+2 more files")]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(finding), as: UTF8.self)
        #expect(json == #"{"agentName":"Dev 1","detail":"Split it.","files":[{"note":"+500","path":"b.swift"},{"path":"+2 more files"}],"kind":"size","limit":400,"severity":"blocking","title":"Large change","value":665}"#)
        #expect(try JSONDecoder().decode(GateFinding.self, from: Data(json.utf8)) == finding)

        let old = try JSONDecoder().decode(GateFinding.self, from: Data(#"{"kind":"complexity","severity":"warning","title":"T","detail":"D","file":"a.py"}"#.utf8))
        #expect(old.value == nil && old.limit == nil && old.files == nil)
        let plain = String(decoding: try encoder.encode(old), as: UTF8.self)
        #expect(!plain.contains("value") && !plain.contains("limit") && !plain.contains("files"))
    }
}
