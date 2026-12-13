import Foundation
import SaturnCore
import Testing
@testable import Saturn

@Suite struct TaskPaneModelTests {
    @Test func statusMarks() {
        #expect(RunCriterion.Status.pass.mark == "✓")
        #expect(RunCriterion.Status.fail.mark == "✕")
        #expect(RunCriterion.Status.notVerified.mark == "!")
        #expect(RunCriterion.Status.pending.mark == "○")
    }

    @Test func decodesCriteriaResponse() throws {
        let json = #"[{"criterion":"A","status":"notVerified","evidence":"why"},{"criterion":"B","status":"pass"}]"#
        let lines = try JSONDecoder().decode([RunCriterion].self, from: Data(json.utf8))
        #expect(lines.map(\.status) == [.notVerified, .pass])
        #expect(lines[0].evidence == "why")
        #expect(lines[1].evidence == nil)
    }
}
