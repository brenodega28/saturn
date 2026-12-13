import Foundation
import Testing
@testable import Saturn

@Suite struct TaskPaneModelTests {
    @Test func statusMarks() {
        #expect(CriterionLine.Status.pass.mark == "✓")
        #expect(CriterionLine.Status.fail.mark == "✕")
        #expect(CriterionLine.Status.notVerified.mark == "!")
        #expect(CriterionLine.Status.pending.mark == "○")
    }

    @Test func decodesCriteriaResponse() throws {
        let json = #"[{"criterion":"A","status":"notVerified","evidence":"why"},{"criterion":"B","status":"pass"}]"#
        let lines = try JSONDecoder().decode([CriterionLine].self, from: Data(json.utf8))
        #expect(lines.map(\.status) == [.notVerified, .pass])
        #expect(lines[0].evidence == "why")
        #expect(lines[1].evidence == nil)
    }
}
