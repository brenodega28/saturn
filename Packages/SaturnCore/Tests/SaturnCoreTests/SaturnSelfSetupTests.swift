import Foundation
import Testing
@testable import SaturnCore

@Suite struct SaturnSelfSetupTests {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func saturnsOwnSetupUsesOneDeveloperAndValidates() throws {
        let config = ProjectConfigLoader.load(repository: Self.repository)
        #expect(config.issues.isEmpty)
        #expect(ConfigValidator.validate(config).isEmpty)
        #expect(config.agents.map(\.id).sorted() == ["code-reviewer", "developer", "qa-tester"])
        #expect(config.agents.filter { $0.kind == .builder }.map(\.id) == ["developer"])
        let delivery = try #require(config.workflow("saturn-delivery"))
        #expect(delivery.steps.filter { $0.type == .spawn }.map(\.profile) == ["developer"])
        #expect(delivery.step("plan")?.instructions.contains("Assign every task to developer") == true)
    }

    @Test func everyAreaHasItsOwnAgentsFile() throws {
        for area in ["Packages/SaturnCore", "Saturn", "web"] {
            let text = try String(contentsOf: Self.repository.appending(path: "\(area)/AGENTS.md"), encoding: .utf8)
            #expect(text.contains("## Commands") && text.contains("## Rules"))
        }
        let root = try String(contentsOf: Self.repository.appending(path: "AGENTS.md"), encoding: .utf8)
        #expect(root.contains("`swift test --package-path Packages/SaturnCore`"))
        #expect(!root.contains("Add the exact commands"))
    }
}
