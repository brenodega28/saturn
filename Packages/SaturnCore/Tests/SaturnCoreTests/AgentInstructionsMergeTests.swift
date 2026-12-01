import Foundation
import Testing
@testable import SaturnCore

@Suite struct AgentInstructionsMergeTests {
    let sections: [(heading: String, body: String)] = [("Stack", "React 18 and Vite."), ("Purpose", "A todo web app."), ("Testing", "Unit, e2e and screenshots.")]

    func makeRepository(agents: String? = nil, claude: String? = nil) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-merge-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let agents { try agents.write(to: root.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8) }
        if let claude { try claude.write(to: root.appending(path: "CLAUDE.md"), atomically: true, encoding: .utf8) }
        return root
    }

    @Test func anExistingFileKeepsEveryOtherByte() throws {
        let original = "# Team rules\r\n\nUse  tabs.\t\n\n## Stack\nOld stack.\nMore old.\n\n## Conventions\n- Keep it tidy.  \n\n```md\n## Purpose\n```\n\n## Testing\nOld testing.\n"
        let repository = try makeRepository(agents: original)
        defer { try? FileManager.default.removeItem(at: repository) }

        let merged = AgentInstructions.mergeSections(sections, repository: repository)
        #expect(merged == "# Team rules\r\n\nUse  tabs.\t\n\n## Stack\n\nReact 18 and Vite.\n\n## Conventions\n- Keep it tidy.  \n\n```md\n## Purpose\n```\n\n## Testing\n\nUnit, e2e and screenshots.\n\n## Purpose\n\nA todo web app.\n")
        #expect(try String(contentsOf: repository.appending(path: "AGENTS.md"), encoding: .utf8) == original)
    }

    @Test func partialSectionsReplaceOneAndAppendTwo() throws {
        let repository = try makeRepository(agents: "# Rules\n\n## Purpose\nOld purpose.\n\n## Gotchas\n- Dates are UTC.")
        defer { try? FileManager.default.removeItem(at: repository) }
        let merged = AgentInstructions.mergeSections(sections, repository: repository)
        #expect(merged == "# Rules\n\n## Purpose\n\nA todo web app.\n\n## Gotchas\n- Dates are UTC.\n\n## Stack\n\nReact 18 and Vite.\n\n## Testing\n\nUnit, e2e and screenshots.\n")
    }

    @Test func aMissingFileStartsFromTheTemplate() throws {
        let repository = try makeRepository()
        defer { try? FileManager.default.removeItem(at: repository) }
        let merged = AgentInstructions.mergeSections(sections, repository: repository)
        #expect(merged.hasPrefix(AgentInstructions.template(repository: repository)))
        #expect(merged.hasSuffix("## Gotchas\n\n## Stack\n\nReact 18 and Vite.\n\n## Purpose\n\nA todo web app.\n\n## Testing\n\nUnit, e2e and screenshots.\n"))
        #expect(AgentInstructions.claudeContents(repository: repository) == "@AGENTS.md\n")
    }

    @Test func aMissingFileImportsClaudeMd() throws {
        let repository = try makeRepository(claude: "# House rules\n\n- Never force push.\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        let merged = AgentInstructions.mergeSections(sections, repository: repository)
        #expect(merged.hasPrefix("# House rules\n\n- Never force push.\n\n## Stack\n"))
        #expect(AgentInstructions.claudeContents(repository: repository) == "@AGENTS.md\n")
    }

    @Test func claudeMdKeepsItsContentAndGetsThePointerOnce() throws {
        let repository = try makeRepository(agents: "# Rules\n", claude: "Be terse.\n")
        defer { try? FileManager.default.removeItem(at: repository) }
        #expect(AgentInstructions.claudeContents(repository: repository) == "@AGENTS.md\n\nBe terse.\n")
        try "Be terse.\n@AGENTS.md\n".write(to: repository.appending(path: "CLAUDE.md"), atomically: true, encoding: .utf8)
        #expect(AgentInstructions.claudeContents(repository: repository) == nil)
    }
}
