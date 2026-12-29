import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct GateCardModelTests {
    static func row(_ tone: GateFindingRow.Tone = .decide, value: Double? = nil, limit: Double? = nil, agent: String? = nil) -> GateFindingRow {
        GateFindingRow(id: 0, tone: tone, title: "t", detail: "d", agentName: agent, value: value, limit: limit)
    }

    @Test func blockingFindingsAreDecisionsAndWarningsStayWarnings() {
        let findings = [
            GateFinding(kind: .size, severity: .blocking, title: "Large change", detail: "x", file: "a.py", line: 41, agentName: "Builder 14"),
            GateFinding(kind: .duplication, severity: .warning, title: "Dup", detail: "y"),
        ]
        let rows = GateFindingAdapter.rows(from: findings)
        #expect(rows.map(\.tone) == [.decide, .warning])
        #expect(rows[0].files == [GateFileRow(path: "a.py", note: ":41")])
        #expect(rows[1].files.isEmpty)
        #expect(rows.allSatisfy { $0.value == nil && $0.limit == nil })
    }

    @Test func barDerivesItsMaximumFromValueAndLimit() throws {
        let row = Self.row(value: 497, limit: 400)
        #expect(row.barMax == 745.5)
        let value = try #require(row.valueFraction)
        let limit = try #require(row.limitFraction)
        #expect(value > limit)
        #expect(limit == 400 / 745.5)
        #expect(row.barLabel?.value == "497")
        #expect(row.barLabel?.limit == "limit 400")
    }

    @Test func barWithValueBelowLimitScalesFromTheLimit() throws {
        let row = Self.row(value: 10, limit: 20)
        #expect(row.barMax == 30)
        let value = try #require(row.valueFraction)
        let limit = try #require(row.limitFraction)
        #expect(value < limit)
    }

    @Test func barIsAbsentWithoutBothNumbers() {
        #expect(Self.row(value: 5).valueFraction == nil)
        #expect(Self.row(limit: 5).limitFraction == nil)
        #expect(Self.row().barLabel == nil)
    }

    @Test func headingPluralises() {
        let one = [Self.row()]
        let two = [Self.row(), Self.row(.warning)]
        #expect(GateCardSummary.heading(one, fallback: "f") == "1 gate finding needs your decision")
        #expect(GateCardSummary.heading(two, fallback: "f") == "2 gate findings need your decision")
        #expect(GateCardSummary.heading([], fallback: "Gate findings need your decision") == "Gate findings need your decision")
    }

    @Test func detailsLabelCountsDecisionsAndWarnings() {
        let rows = [Self.row(), Self.row(.warning), Self.row(.warning)]
        #expect(GateCardSummary.detailsLabel(rows) == "3 findings · 1 decision, 2 warnings")
        #expect(GateCardSummary.detailsLabel([Self.row(.warning)]) == "1 finding · 1 warning")
    }

    @Test func chipsCarryTheNumbersWhenKnown() {
        let rows = [Self.row(value: 497, limit: 400), Self.row(.warning), Self.row(.warning)]
        #expect(GateCardSummary.decisionChip(rows) == "Decide · 497, limit 400")
        #expect(GateCardSummary.warningChip(rows) == "2 warnings")
        #expect(GateCardSummary.decisionChip([Self.row(.warning)]) == nil)
        #expect(GateCardSummary.warningChip([Self.row()]) == nil)
        #expect(GateCardSummary.decisionChip([Self.row(), Self.row()]) == "Decide · 2 findings")
    }

    @Test func afterChecksNamesTheFirstAgent() {
        #expect(GateCardSummary.afterChecksOf([Self.row(agent: nil), Self.row(agent: "Builder 14")]) == "after Builder 14’s checks")
        #expect(GateCardSummary.afterChecksOf([Self.row()]) == nil)
    }

    @Test func phaseFollowsHoldAndStop() {
        #expect(CardPhase.gate(isPending: true, stoppedAt: nil) == .waiting)
        #expect(CardPhase.gate(isPending: false, stoppedAt: nil) == .allowed)
        #expect(CardPhase.gate(isPending: true, stoppedAt: .now) == .stopped)
        #expect(CardPhase.gate(isPending: false, stoppedAt: .now) == .stopped)
    }

    @Test func footAndPillTextFollowThePhase() {
        #expect(GateCardSummary.footText(.waiting, stoppedAt: nil) == "Continue to accept them, or send the work back with these findings.")
        #expect(GateCardSummary.footText(.allowed, stoppedAt: nil) == "You accepted these findings. The Pilot moved on to review.")
        #expect(GateCardSummary.footText(.stopped, stoppedAt: nil).hasSuffix("All agents on this task are paused until you send a message."))
        #expect(GateCardSummary.pillText(.waiting, resolvedAt: nil) == "Needs your decision")
        #expect(GateCardSummary.pillText(.allowed, resolvedAt: nil) == "Allowed by you")
        #expect(GateCardSummary.pillText(.stopped, resolvedAt: nil) == "Stopped · waiting for your message")
    }
}
