import Foundation
import Testing
@testable import SaturnCore

@Suite struct TestingExpectationsTests {
    func makeRepository(testing: String? = nil) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-testing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: ProjectConfig.directory(in: root), withIntermediateDirectories: true)
        if let testing {
            try testing.write(to: TestingExpectations.file(in: root), atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test func aMissingFileLoadsAsNil() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        #expect(TestingExpectations.load(repository: repository) == nil)
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.testing == nil)
        #expect(config.issues.isEmpty)
    }

    @Test func theFileLoadsIntoProjectConfig() throws {
        let repository = try makeRepository(testing: "expectations:\n- unit\n- e2e\n- screenshots\nnotes: Use Playwright.\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        let expected = TestingExpectations(expectations: [.unit, .e2e, .screenshots], notes: "Use Playwright.")
        #expect(TestingExpectations.load(repository: repository) == expected)
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.testing == expected)
        #expect(config.issues.isEmpty)
        #expect(config.testing?.isYolo == false)
    }

    @Test func anEmptyListIsYolo() throws {
        let repository = try makeRepository(testing: "expectations: []\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        let testing = try #require(ProjectConfigLoader.load(repository: repository).testing)
        #expect(testing.isYolo)
        #expect(testing.promptBlock == "## Testing expectations\nThis project is in yolo mode: nothing is required beyond the project’s checks.")
    }

    @Test func anUnknownValueIsAConfigIssueAndTheRestStillLoads() throws {
        let repository = try makeRepository(testing: "expectations: [unit, vibes]\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.testing?.expectations == [.unit])
        #expect(config.issues == [ConfigIssue(file: ".saturn/testing.yaml", message: "expectation “vibes” isn’t one of unit, integration, e2e, screenshots, use_app")])
    }

    @Test func malformedYAMLIsAConfigIssueNotACrash() throws {
        let repository = try makeRepository(testing: "expectations: unit: [\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        let config = ProjectConfigLoader.load(repository: repository)
        #expect(config.testing == nil)
        #expect(config.issues.map(\.file) == [".saturn/testing.yaml"])
    }

    @Test func thePromptBlockSpellsOutEachExpectation() {
        let testing = TestingExpectations(expectations: [.unit, .integration, .e2e, .screenshots, .useApp], notes: "Seed the database first.")
        let block = testing.promptBlock
        #expect(block.hasPrefix("## Testing expectations\nEvery change must satisfy:\n- \(TestingExpectations.Expectation.unit.requirement)"))
        #expect(block.contains("- Integration tests against real dependencies"))
        #expect(block.contains("- End-to-end tests of the user flow"))
        #expect(block.contains("screenshots attached with `mcp__saturn__attach_evidence`"))
        #expect(block.contains("- Run the app and use the changed feature yourself."))
        #expect(block.hasSuffix("Seed the database first."))
        #expect(testing.qaGuide.contains("Verify exactly these expectations"))
    }

    @Test func encodingWritesOnlyTheKnownFields() throws {
        let yaml = try ProjectConfigLoader.encodeYAML(TestingExpectations(expectations: [.useApp]))
        #expect(yaml == "expectations:\n- use_app\n")
    }
}
