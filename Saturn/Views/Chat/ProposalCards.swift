import SaturnCore
import SaturnUI
import SwiftUI

struct ProposalActions: View {
    let proposal: ChatMessage
    let canStart: Bool
    let startHelp: String
    let dismiss: () -> Void
    let start: () -> Void

    var body: some View {
        let group = [ActionKey.proposalGroup(proposal)]
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            ActionButton("Dismiss", key: ActionKey.dismissProposal(proposal), blockedBy: group, action: dismiss)
                .buttonStyle(SecondaryPillStyle())
                .help("Don’t run this; keep talking to the Commander")
            ActionButton("Start run", key: ActionKey.startProposal(proposal), blockedBy: group, action: start)
                .buttonStyle(PrimaryPillStyle())
                .disabled(!canStart)
                .help(startHelp)
        }
    }
}

struct ProposalCard: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let proposal: ChatMessage
    let project: Project
    var spec: SpecFile? = nil
    var document: SpecDocument? = nil
    let hasActiveRun: Bool
    let isRequestClosed: Bool
    @State private var showsBrief = false

    static func attachedSpec(_ spec: SpecFile, to proposal: ChatMessage) -> SpecDocument? {
        guard let document = spec.document else { return nil }
        if proposal.status == .open { return document.status == .done ? nil : document }
        return proposal.runId.map(document.linkedRuns.contains) == true ? document : nil
    }

    static func startHelp(hasActiveRun: Bool, isRequestClosed: Bool) -> String {
        if isRequestClosed { return "This request is closed. Send a message to reopen it first." }
        return hasActiveRun ? "Wait for the current run to end" : "Start the run; the Pilot plans it first"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Proposed run").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
                statusLabel
            }
            Text(proposal.title ?? "Run").font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let workers = document?.workers, !workers.isEmpty {
                ProposalAgents(workers: workers, project: project)
            }
            if showsBrief {
                ChatText(proposal.text)
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 14) {
                if let spec {
                    Button("Spec attached") { workspace.openSpec(spec, in: project) }
                        .help("Open the spec in its review tab")
                }
                Button(showsBrief ? "Show less" : "Show more") {
                    withAnimation(.snappy(duration: 0.2)) { showsBrief.toggle() }
                }
                .help(showsBrief ? "Hide the full brief" : "Show the full brief the run will start from")
            }
            .buttonStyle(.plain)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Tokens.link)
            if proposal.status == .open {
                ClearingNotice(agents: workspace.previousRunAgents(of: proposal, in: project))
                ProposalActions(
                    proposal: proposal,
                    canStart: !hasActiveRun && !isRequestClosed,
                    startHelp: Self.startHelp(hasActiveRun: hasActiveRun, isRequestClosed: isRequestClosed),
                    dismiss: { workspace.dismissProposal(proposal) },
                    start: { workspace.startProposal(proposal) }
                )
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(proposal.status == .open ? Tokens.hair2 : Tokens.hair))
        .opacity(document?.status == .rejected ? 0.6 : 1)
        .contextMenu {
            if let spec { Button("Open Spec") { workspace.openSpec(spec, in: project) } }
            if proposal.status == .open, spec != nil {
                ActionButton("Reject Spec", key: ActionKey.rejectProposal(proposal), blockedBy: [ActionKey.proposalGroup(proposal)]) { workspace.rejectProposal(proposal) }
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if document?.status == .rejected {
            Text("Spec rejected").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
        } else {
            switch proposal.status {
            case .started: Text("Started").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.done)
            case .dismissed: Text("Dismissed").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
            default: EmptyView()
            }
        }
    }
}

struct ProposalAgents: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let workers: [SpecWorker]
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(workers.count) agent\(workers.count == 1 ? "" : "s")")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Tokens.text2)
            ForEach(Array(workers.enumerated()), id: \.offset) { _, worker in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    RobotFace(kind: RobotFace.Kind(icon: workspace.config(for: project).role(worker.role)?.icon ?? worker.role), size: 14)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    Text(line(for: worker))
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(line(for: worker))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func line(for worker: SpecWorker) -> String {
        let who = worker.role.isEmpty || worker.role.caseInsensitiveCompare(worker.name) == .orderedSame ? worker.name : "\(worker.name) (\(worker.role))"
        return worker.reason.map { "\(who) — \($0)" } ?? who
    }
}
