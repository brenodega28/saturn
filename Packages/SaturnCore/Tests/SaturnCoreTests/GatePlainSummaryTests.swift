import Foundation
import Testing

@testable import SaturnCore

struct GatePlainSummaryTests {
    static func finding(_ kind: GateFinding.Kind, _ severity: GateFinding.Severity = .blocking, file: String? = nil, agent: String? = nil, value: Int? = nil, limit: Int? = nil) -> GateFinding {
        GateFinding(kind: kind, severity: severity, title: "Title", detail: "Detail", file: file, agentName: agent, value: value, limit: limit)
    }

    static func sentences(_ text: String) -> Int {
        text.split(whereSeparator: { ".!?".contains($0) }).count
    }

    @Test func sizeAndComplexityReadAsSignalsNotBugs() {
        let report = GateReport(findings: [
            Self.finding(.size, agent: "Builder 36", value: 453, limit: 400),
            Self.finding(.complexity, .warning, file: "Sources/SaturnCore/Review/OversightScheduler.swift"),
        ])
        #expect(report.plainSummary == "Builder 36’s change is big (453 lines, limit 400). It isn’t a bug: continue if the work belongs together, or send it back to split it up.")
    }

    @Test func twoBlockingSignalsAreNamedTogether() {
        let report = GateReport(findings: [
            Self.finding(.size, agent: "Builder 36", value: 453, limit: 400),
            Self.finding(.complexity, file: "a/OversightScheduler.swift"),
        ])
        #expect(report.plainSummary == "Builder 36’s change is big (453 lines, limit 400) and OversightScheduler.swift got a lot of new branching. Neither is a bug: continue if the work belongs together, or send it back to split it up.")
    }

    @Test func secretReadsAsARiskToCheck() {
        let report = GateReport(findings: [Self.finding(.secret, file: "config/.env")])
        #expect(report.plainSummary == "What looks like a secret or key was committed in .env. Check this before continuing: send it back to fix it unless you’re sure it’s safe.")
    }

    @Test func failingCriteriaReadAsARisk() {
        let report = GateReport(findings: [Self.finding(.criteria), Self.finding(.size, .warning)])
        #expect(report.plainSummary.hasPrefix("Some acceptance criteria aren’t met"))
        #expect(report.plainSummary.contains("Check this before continuing"))
    }

    @Test func warningSecretIsStillMentionedBesideBlockingSize() {
        let report = GateReport(findings: [Self.finding(.size), Self.finding(.secret, .warning)])
        #expect(report.plainSummary.contains("secret"))
        #expect(report.plainSummary.contains("Check this before continuing"))
    }

    @Test(arguments: GateFinding.Kind.allCases) func everyKindHasItsOwnPhrase(kind: GateFinding.Kind) {
        let phrase = Self.finding(kind).plainPhrase
        let others = GateFinding.Kind.allCases.filter { $0 != kind }.map { Self.finding($0).plainPhrase }
        #expect(!phrase.isEmpty)
        #expect(!others.contains(phrase))
        let summary = GateReport(findings: [Self.finding(kind)]).plainSummary
        #expect(!summary.contains("•"))
        #expect(!summary.contains("\n"))
        #expect(Self.sentences(summary) <= 2)
    }

    @Test func missingValuesFallBackToGenericWording() {
        #expect(Self.finding(.size).plainPhrase == "the change is big")
        #expect(Self.finding(.complexity).plainPhrase == "some code got a lot of new branching")
        #expect(Self.finding(.secret).plainPhrase == "what looks like a secret or key was committed")
    }

    @Test func manyFindingsStayWithinTwoSentences() {
        let report = GateReport(findings: GateFinding.Kind.allCases.map { Self.finding($0) })
        #expect(Self.sentences(report.plainSummary) == 2)
        #expect(!report.plainSummary.contains("•"))
    }

    @Test func detailsStayTheFullBulletText() {
        let report = GateReport(findings: [Self.finding(.size, agent: "Builder 36", value: 453, limit: 400)])
        #expect(report.details == "• Decide: Title (Builder 36)\n  Detail")
    }
}
