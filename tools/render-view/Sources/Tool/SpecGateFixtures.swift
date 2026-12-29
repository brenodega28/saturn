import SaturnCore
import SaturnUI
import SwiftUI

@MainActor
enum SpecGateFixtures {
    static let agents = [
        AgentProfile(id: "serving", name: "Serving Dev", kind: .builder, model: "sonnet", description: "FastAPI, model serving, inference code"),
        AgentProfile(id: "research", name: "Research Dev", kind: .builder, model: "opus", description: "Experiments, holdouts and model selection"),
        AgentProfile(id: "data", name: "Data Dev", kind: .builder, model: "sonnet", description: "Feature pipelines and datasets"),
        AgentProfile(id: "claude", name: "Claude Code", kind: .builder, model: "sonnet", description: "General coding agent"),
        AgentProfile(id: "mlrev", name: "ML Reviewer", kind: .checker, model: "opus", description: "Reviews ML and backtest logic"),
        AgentProfile(id: "qa", name: "QA", kind: .checker, model: "sonnet", description: "Runs the commands in the criteria"),
    ]

    static let reasons = [
        "Small, well-scoped change to one module against frozen wave 1 APIs.",
        "ML evaluation logic where a holdout or selection mistake ruins the result.",
        "Needs careful ML and backtest reasoning.",
        "Running commands and checking outputs.",
    ]

    static let criteria = [
        "The API serves a LightGBM model by artifact id",
        "The API serves an ensemble of two stored models",
        "The API serves a model trained on futures features",
        "The research command runs 10 logged experiments",
        "The holdout is used once, on the best experiment only",
        "A model is saved as servable only if it passes both gates",
        "Unit and integration tests for the API pass",
        "The research command’s tests pass",
    ]

    static func crew(_ picks: [(role: String, model: String, leadRole: String, leadModel: String)]) -> SpecCrewInput {
        let kinds = picks.map { pick in agents.first { $0.id == pick.role }?.kind ?? .builder }
        let slots = SpecCrewSlots.slotTitles(kinds: kinds)
        let rows = picks.enumerated().map { index, pick in
            let profile = agents.first { $0.id == pick.role }
            return SpecCrewRow(
                index: index, role: pick.role, name: profile?.name ?? pick.role, kind: kinds[index], slot: slots[index],
                model: pick.model, leadRole: pick.leadRole, leadModel: pick.leadModel, reason: reasons[index]
            )
        }
        return SpecCrewInput(rows: rows, agents: agents)
    }

    static let leadPicks = crew([
        ("serving", "sonnet", "serving", "sonnet"), ("research", "opus", "research", "opus"),
        ("mlrev", "opus", "mlrev", "opus"), ("qa", "sonnet", "qa", "sonnet"),
    ])

    static let changedPicks = crew([
        ("serving", "opus", "serving", "sonnet"), ("data", "opus", "research", "opus"),
        ("mlrev", "opus", "mlrev", "opus"), ("qa", "sonnet", "qa", "sonnet"),
    ])

    static func spec(
        status: ProposalStatus, crew: SpecCrewInput, picker: SpecCrewPicker? = nil, stoppedAt: Date? = nil, criteriaOpen: Bool = false
    ) -> some View {
        var info = SpecDraftInfo(version: 1, criteria: criteria.count, review: SpecReviewStatus(), draftId: "wave2", brief: "The API learns to serve LightGBM, ensemble and futures-feature models. A new research command runs 10 logged experiments, uses the holdout once on the best one, and saves it as servable only if it passes both gates.", criteriaText: criteria)
        info.workers = crew.rows.map { SpecWorker(role: $0.role, name: $0.name, model: $0.model) }
        let card = ChatMessage(
            id: 12, projectId: 1, taskId: 4, kind: .specDraft, text: info.json,
            title: "Predictor improvement wave 2: serve any candidate and run the research plan", status: status, createdAt: .now
        )
        let chat = Chat(id: 4, projectId: 1, title: "Predictor wave 2", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
        return SpecCard(
            card: card, task: chat, project: SidebarFixtures.projects[0].project, spec: nil, hasActiveRun: false,
            stoppedAt: stoppedAt, crewOverride: crew, initialPicker: picker, isCriteriaOpen: criteriaOpen
        )
        .padding(24)
        .environment(ProjectPaneFixtures.workspace)
    }

    static let stoppedAt = Date(timeIntervalSince1970: 1_797_000_000 + 12 * 60)

    static let findings: [GateFindingRow] = [
        GateFindingRow(
            id: 0, tone: .decide, title: "Large change: 497 lines in 5 files",
            detail: "More than the 400-line, 25-file limit for one reviewable unit. Send it back to be split into smaller tasks, or continue if it has to land together.",
            agentName: "Builder 14", value: 497, limit: 400,
            files: [
                GateFileRow(path: "apps/predictor/serving/predictor.py", note: "+212"),
                GateFileRow(path: "apps/predictor/tests/integration/test_api_any_artifact.py", note: "+141"),
            ]
        ),
        GateFindingRow(
            id: 1, tone: .warning, title: "28 duplicated lines",
            detail: "Added code in test_api_any_artifact.py repeats code that already exists. Reuse or extract the shared logic instead of copying it.",
            agentName: "Builder 14", value: 28, limit: 20,
            files: [GateFileRow(path: "apps/predictor/tests/integration/test_api_any_artifact.py", note: ":41")]
        ),
        GateFindingRow(
            id: 2, tone: .warning, title: "8 duplicated lines",
            detail: "Added code in test_api_predict.py repeats code that already exists. Together with the file above that’s 36 duplicated lines in this change.",
            agentName: "Builder 14", value: 36, limit: 20,
            files: [GateFileRow(path: "apps/predictor/tests/unit/test_api_predict.py", note: ":200")]
        ),
    ]

    static func gate(phase: CardPhase, open: Bool) -> some View {
        GateCard(
            rows: findings, phase: phase, fallbackTitle: "Gate findings need your decision",
            summary: GateReport(findings: [
                GateFinding(kind: .size, severity: .blocking, title: "Large change", detail: "", agentName: "Builder 14", value: 497, limit: 400),
                GateFinding(kind: .complexity, severity: .blocking, title: "Complexity grew by 60 branches", detail: "", file: "apps/predictor/serving/predictor.py"),
            ]).plainSummary,
            stoppedAt: stoppedAt, resolvedAt: stoppedAt, isOpen: open,
            actions: GateCardActions(allow: {}, sendBack: {}, stop: {}, allowKey: "a", sendBackKey: "b", stopKey: "c")
        )
        .padding(24)
    }

    static func glow(isActive: Bool, label: String) -> some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Tokens.card)
                .frame(width: 200, height: 110)
                .glowBorder(isActive: isActive, cornerRadius: 18)
            Text(label).font(.system(size: 12)).foregroundStyle(Tokens.text2)
        }
    }

    static let all: [ViewFixture] = [
        ViewFixture(view: "SpecCard", name: "waiting-agent-picker-open", size: CGSize(width: 800, height: 980)) {
            spec(status: .open, crew: leadPicks, picker: .agent(0))
        },
        ViewFixture(view: "SpecCard", name: "waiting-model-picker-open", size: CGSize(width: 800, height: 980)) {
            spec(status: .open, crew: changedPicks, picker: .model(0))
        },
        ViewFixture(view: "SpecCard", name: "started", size: CGSize(width: 800, height: 760)) {
            spec(status: .started, crew: changedPicks, criteriaOpen: true)
        },
        ViewFixture(view: "SpecCard", name: "stopped", size: CGSize(width: 800, height: 700)) {
            spec(status: .started, crew: changedPicks, stoppedAt: stoppedAt)
        },
        ViewFixture(view: "GateCard", name: "folded", size: CGSize(width: 800, height: 420)) {
            gate(phase: .waiting, open: false)
        },
        ViewFixture(view: "GateCard", name: "open", size: CGSize(width: 800, height: 900)) {
            gate(phase: .waiting, open: true)
        },
        ViewFixture(view: "GateCard", name: "allowed", size: CGSize(width: 800, height: 420)) {
            gate(phase: .allowed, open: false)
        },
        ViewFixture(view: "GateCard", name: "stopped", size: CGSize(width: 800, height: 420)) {
            gate(phase: .stopped, open: false)
        },
        ViewFixture(view: "GlowBorder", name: "states", size: CGSize(width: 560, height: 220)) {
            HStack(spacing: 40) {
                glow(isActive: true, label: "Active")
                glow(isActive: false, label: "Inactive")
            }
        },
    ]
}
