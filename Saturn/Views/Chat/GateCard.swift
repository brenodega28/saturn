import SaturnCore
import SaturnUI
import SwiftUI

struct GateCardActions {
    var allow: () -> Void
    var sendBack: () -> Void
    var stop: () -> Void
    var allowKey: String
    var sendBackKey: String
    var stopKey: String
}

struct GateCard: View {
    let rows: [GateFindingRow]
    let phase: CardPhase
    let fallbackTitle: String
    let summary: String?
    let stoppedAt: Date?
    let resolvedAt: Date?
    let actions: GateCardActions
    @State private var isOpen: Bool

    init(
        rows: [GateFindingRow], phase: CardPhase, fallbackTitle: String, summary: String?, stoppedAt: Date? = nil, resolvedAt: Date? = nil,
        isOpen: Bool = false, actions: GateCardActions
    ) {
        self.rows = rows
        self.phase = phase
        self.fallbackTitle = fallbackTitle
        self.summary = summary
        self.stoppedAt = stoppedAt
        self.resolvedAt = resolvedAt
        self.actions = actions
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 10) {
                Text(GateCardSummary.heading(rows, fallback: fallbackTitle))
                    .font(.system(size: 18.5, weight: .semibold)).tracking(-0.2)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary, !summary.isEmpty {
                    Text(summary).font(.system(size: 14)).foregroundStyle(Tokens.text).fixedSize(horizontal: false, vertical: true)
                }
                chips
            }
            .padding(EdgeInsets(top: 10, leading: 18, bottom: 14, trailing: 18))
            if !rows.isEmpty { details }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.card, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            if !phase.isWaiting {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Tokens.hair2)
            }
        }
        .glowBorder(isActive: phase.isWaiting, cornerRadius: 18)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield").font(.system(size: 14)).foregroundStyle(Tokens.accent)
            Text("Gate").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text2)
            if let after = GateCardSummary.afterChecksOf(rows) {
                Text("· \(after)").font(.system(size: 12.5)).foregroundStyle(Tokens.text3)
            }
            Spacer(minLength: 0)
            switch phase {
            case .allowed: StatusPill(text: GateCardSummary.pillText(phase, resolvedAt: resolvedAt), color: Tokens.done, background: Tokens.doneBackground)
            case .stopped: StatusPill(text: GateCardSummary.pillText(phase, resolvedAt: nil), color: Tokens.idle, background: Tokens.fill)
            default: StatusPill(text: GateCardSummary.pillText(phase, resolvedAt: nil), color: Tokens.accent, background: Tokens.selection)
            }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 0, trailing: 18))
    }

    private var chips: some View {
        HStack(spacing: 8) {
            if let text = GateCardSummary.decisionChip(rows) {
                chip(text, symbol: "questionmark.circle", color: Tokens.accent, background: Tokens.selection)
            }
            if let text = GateCardSummary.warningChip(rows) {
                chip(text, symbol: "exclamationmark.triangle", color: Tokens.review, background: Tokens.reviewBackground)
            }
        }
    }

    private func chip(_ text: String, symbol: String, color: Color, background: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(background, in: Capsule())
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                Text("Details").font(.system(size: 13, weight: .semibold))
                Text(GateCardSummary.detailsLabel(rows)).font(.system(size: 12)).foregroundStyle(Tokens.text3)
                Spacer(minLength: 0)
                Text(isOpen ? "Hide" : "Show").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.link)
            }
            .foregroundStyle(Tokens.text2)
            .contentShape(.rect)
            .onTapGesture { withAnimation(.snappy(duration: 0.15)) { isOpen.toggle() } }
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
                        GateFindingView(row: row).overlay(alignment: .top) { if offset > 0 { Tokens.hair.frame(height: 1) } }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(GateCardSummary.footText(phase, stoppedAt: stoppedAt)).font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
            if phase == .stopped { Text("Reply below ↓").font(.system(size: 12.5)).foregroundStyle(Tokens.link) }
            Spacer(minLength: 0)
            if phase.isWaiting {
                ActionButton(key: actions.stopKey, action: actions.stop) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(Tokens.stuck).frame(width: 9, height: 9)
                        Text("Stop")
                    }
                }
                .buttonStyle(SecondaryPillStyle())
                .help("Stop everything on this task until you send a message")
                ActionButton("Ask for an alternative", key: actions.sendBackKey, blockedBy: [actions.allowKey], action: actions.sendBack)
                    .buttonStyle(SecondaryPillStyle())
                    .help("Send the findings back to the authors to fix")
                ActionButton("Allow and continue", key: actions.allowKey, blockedBy: [actions.sendBackKey], action: actions.allow)
                    .buttonStyle(PrimaryPillStyle())
                    .help("Accept these findings, including any new dependencies, and carry on")
            }
        }
        .padding(EdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18))
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }
}

struct GateFindingView: View {
    let row: GateFindingRow

    private var color: Color { row.tone == .decide ? Tokens.accent : Tokens.review }
    private var background: Color { row.tone == .decide ? Tokens.selection : Tokens.reviewBackground }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: row.tone == .decide ? "questionmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 13)).foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(background, in: .rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(row.tone.tag).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                        .padding(.horizontal, 7).frame(height: 19).background(background, in: Capsule())
                    Text(row.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text)
                    Spacer(minLength: 0)
                    if let agent = row.agentName {
                        HStack(spacing: 5) {
                            RobotFace(kind: SpecCrewFace.kind(role: agent, agentKind: .builder), size: 16)
                            Text(agent).font(.system(size: 12)).foregroundStyle(Tokens.text2)
                        }
                    }
                }
                Text(row.detail).font(.system(size: 13)).foregroundStyle(Tokens.text2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if row.valueFraction != nil { GateBar(row: row, color: color) }
                if !row.files.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(row.files.enumerated()), id: \.offset) { _, file in fileChip(file) }
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }

    private func fileChip(_ file: GateFileRow) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "doc").font(.system(size: 10)).foregroundStyle(Tokens.text3)
            Text(file.path).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text).lineLimit(1).truncationMode(.middle)
            if let note = file.note { Text(note).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text3) }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Tokens.fill, in: .rect(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Tokens.hair))
    }
}

struct GateBar: View {
    let row: GateFindingRow
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let limitX = width * (row.limitFraction ?? 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(Tokens.fill)
                    Capsule().fill(Tokens.fill2).frame(width: limitX)
                    Capsule().fill(color.opacity(0.85)).frame(width: width * (row.valueFraction ?? 0))
                    Rectangle().fill(Tokens.text).frame(width: 2, height: 10).offset(x: limitX - 1)
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: 320)
            .frame(height: 14)
            if let label = row.barLabel {
                (Text(label.value).foregroundStyle(color) + Text(" / \(label.limit)").foregroundStyle(Tokens.text2))
                    .font(Tokens.mono(11.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.barLabel.map { "\($0.value) of \($0.limit)" } ?? "")
    }
}

struct LiveGateCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let run: Run
    let hold: RunHold
    let detail: String?
    let reload: () -> Void

    var body: some View {
        let report = workspace.latestGateReport(in: run)
        let task = workspace.chat(withID: run.taskId)
        let stoppedAt: Date? = nil
        GateCard(
            rows: GateFindingAdapter.rows(from: report?.findings ?? []),
            phase: .gate(isPending: true, stoppedAt: stoppedAt),
            fallbackTitle: hold.message,
            summary: detail,
            stoppedAt: stoppedAt,
            actions: GateCardActions(
                allow: { workspace.resolveGates(run, proceed: true); reload() },
                sendBack: { workspace.resolveGates(run, proceed: false); reload() },
                stop: { if let task { workspace.stopTask(task) } },
                allowKey: ActionKey.gates(run, proceed: true),
                sendBackKey: ActionKey.gates(run, proceed: false),
                stopKey: task.map(ActionKey.stopTask) ?? "stopTask:none"
            )
        )
    }
}
