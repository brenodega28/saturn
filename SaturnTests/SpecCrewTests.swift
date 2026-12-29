import SaturnCore
import Testing
@testable import Saturn

@MainActor
struct SpecCrewTests {
    static func row(role: String = "serving", model: String? = "sonnet", leadRole: String? = nil, leadModel: String? = nil) -> SpecCrewRow {
        SpecCrewRow(index: 0, role: role, name: role, kind: .builder, slot: "Builder A", model: model, leadRole: leadRole, leadModel: leadModel, reason: nil)
    }

    @Test func rowWithoutLeadFieldsIsUnchanged() {
        let row = Self.row()
        #expect(!row.isAgentChanged)
        #expect(!row.isModelChanged)
        #expect(!row.isChanged)
        #expect(row.leadPickRole == "serving")
        #expect(row.leadPickModel == "sonnet")
    }

    @Test func rowMatchingTheLeadIsUnchanged() {
        let row = Self.row(leadRole: "serving", leadModel: "sonnet")
        #expect(!row.isChanged)
    }

    @Test func roleOnlyChangeMarksTheAgent() {
        let row = Self.row(role: "data", leadRole: "serving", leadModel: nil)
        #expect(row.isAgentChanged)
        #expect(!row.isModelChanged)
        #expect(row.isChanged)
        #expect(row.leadPickRole == "serving")
    }

    @Test func modelOnlyChangeMarksTheModel() {
        let row = Self.row(model: "opus", leadRole: nil, leadModel: "sonnet")
        #expect(!row.isAgentChanged)
        #expect(row.isModelChanged)
        #expect(row.leadPickModel == "sonnet")
    }

    @Test func bothChangesCountOnceAsOneChangedRow() {
        let rows = [Self.row(role: "data", model: "opus", leadRole: "serving", leadModel: "sonnet"), Self.row()]
        #expect(SpecCrewSummary.changeCount(rows) == 1)
        #expect(SpecCrewSummary.changeNote(rows) == "1 change from the Lead’s picks")
    }

    @Test func changeNoteCoversNoneOneAndMany() {
        let unchanged = [Self.row(), Self.row()]
        #expect(SpecCrewSummary.changeNote(unchanged) == "These are the Lead’s picks")
        let two = [Self.row(model: "opus", leadModel: "sonnet"), Self.row(role: "data", leadRole: "serving"), Self.row()]
        #expect(SpecCrewSummary.changeNote(two) == "2 changes from the Lead’s picks")
    }

    @Test func estimateForSonnetOpusOpusSonnet() {
        let range = SpecCrewSummary.estimate(models: ["sonnet", "opus", "opus", "sonnet"])
        #expect(range == 7...11)
        #expect(SpecCrewSummary.footerEstimate([]) == "About $0–0")
        #expect(SpecCrewSummary.dollars(range) == "$7–11")
    }

    @Test func estimateForOpusOpusOpusSonnet() {
        let range = SpecCrewSummary.estimate(models: ["opus", "opus", "opus", "sonnet"])
        #expect(range == 9...14)
    }

    @Test func unknownAndNilModelsCountAsSonnet() {
        #expect(SpecCrewSummary.estimate(models: [nil, "mystery"]) == SpecCrewSummary.estimate(models: ["sonnet", "sonnet"]))
        #expect(ModelTier(model: "claude-opus-4-7") == .opus)
        #expect(ModelTier(model: "haiku") == .haiku)
    }

    @Test func haikuIsTheCheapest() {
        #expect(SpecCrewSummary.estimate(models: ["haiku", "haiku", "haiku", "haiku", "haiku", "haiku"]) == 2...3)
    }

    @Test func slotTitlesLetterRepeatedKinds() {
        #expect(SpecCrewSlots.slotTitles(kinds: [.builder, .builder, .checker]) == ["Builder A", "Builder B", "Checker"])
        #expect(SpecCrewSlots.slotTitles(kinds: [.builder]) == ["Builder"])
    }

    @Test func pickerOffersOnlyAgentsOfTheSameKind() {
        let agents = [
            AgentProfile(id: "serving", name: "Serving Dev", kind: .builder),
            AgentProfile(id: "qa", name: "QA", kind: .checker),
            AgentProfile(id: "data", name: "Data Dev", kind: .builder),
        ]
        let options = SpecCrewSlots.options(for: Self.row(), agents: agents)
        #expect(options.map(\.id) == ["serving", "data"])
    }

    @Test func phaseFollowsStatusAndStop() {
        #expect(CardPhase.spec(status: .open, stoppedAt: nil) == .waiting)
        #expect(CardPhase.spec(status: .open, stoppedAt: .now) == .stopped)
        #expect(CardPhase.spec(status: .started, stoppedAt: nil) == .started)
        #expect(CardPhase.spec(status: .started, stoppedAt: .now) == .stopped)
        #expect(CardPhase.spec(status: .denied, stoppedAt: nil) == .closed)
        #expect(CardPhase.spec(status: .dismissed, stoppedAt: .now) == .closed)
        #expect(CardPhase.waiting.isWaiting)
        #expect(!CardPhase.stopped.isWaiting)
    }

    @Test func adapterReadsTodaysWorkersWithoutLeadFields() {
        let workers = [SpecWorker(role: "serving", name: "Serving Dev", model: "sonnet"), SpecWorker(role: "reviewer", name: "ML Reviewer", model: "opus")]
        let agents = [AgentProfile(id: "serving", name: "Serving Dev Renamed", kind: .builder)]
        let rows = SpecCrewSlots.rows(workers: workers, agents: agents)
        #expect(rows.map(\.name) == ["Serving Dev Renamed", "ML Reviewer"])
        #expect(rows.allSatisfy { !$0.isChanged })
        #expect(rows.map(\.slot) == ["Builder", "Checker"])
    }

    @Test func changedHelpNamesTheLeadsPick() {
        let agents = [AgentProfile(id: "serving", name: "Serving Dev", kind: .builder)]
        let row = Self.row(role: "data", model: "opus", leadRole: "serving", leadModel: "sonnet")
        #expect(SpecCrewSummary.changedHelp(row, agents: agents) == "Changed by you · the Lead picked Serving Dev · Sonnet")
    }
}
