import SaturnCore
import SaturnUI
import SwiftUI

// To add a fixture, append a ViewFixture: the view's type name, a fixture name, a default size and the view built from sample data.
// App views (Saturn/) and SaturnUI views are both in scope; app views that read AppModel or DaemonWorkspace from the environment need those injected.
@MainActor
enum FixtureCatalog {
    static let all: [ViewFixture] = [
        ViewFixture(view: "EmptyState", name: "default", size: CGSize(width: 520, height: 360)) {
            EmptyState("No tasks yet", message: "Describe what you want built and the Commander plans it.")
        },
        ViewFixture(view: "StatusDot", name: "default", size: CGSize(width: 120, height: 40)) {
            HStack(spacing: 12) {
                StatusDot(Theme.success, size: 12)
                StatusDot(Theme.warning, size: 12)
                StatusDot(Theme.danger, size: 12)
            }
        },
        ViewFixture(view: "TodoChecklist", name: "default", size: CGSize(width: 460, height: 200)) {
            TodoChecklist(todos: [
                TodoItem(content: "Read the AGENTS.md files", status: .completed),
                TodoItem(content: "Write the warm-worktree script", activeForm: "Writing the warm-worktree script", status: .inProgress),
                TodoItem(content: "Measure cold and warm builds", status: .pending),
            ])
            .padding(16)
        },
        ViewFixture(view: "SpecTargetLabel", name: "remote", size: CGSize(width: 420, height: 150)) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Healthz endpoint").font(.system(size: 14, weight: .semibold))
                SpecTargetLabel(project: SpecDraftInfo(version: 1, criteria: 2, review: SpecReviewStatus(), target: Project(
                    id: 4, name: "api", path: "/srv/api", host: "build-box", isOpen: true, createdAt: .now, lastOpenedAt: .now
                )).targetLabel ?? "")
                SpecTargetLabel(project: "saturn")
                Text("Task “Healthz endpoint” in api · SSH · build-box is ready to merge")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
            }
            .padding(16)
        },
        ViewFixture(view: "TodoChecklist", name: "all-done", size: CGSize(width: 460, height: 160)) {
            TodoChecklist(todos: [
                TodoItem(content: "Plan", status: .completed),
                TodoItem(content: "Build", status: .completed),
            ])
            .padding(16)
        },
        ViewFixture(view: "MachinesSection", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 370)) {
            MachinesSection(machines: MachineFixtures.all)
                .padding(10)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Tokens.side)
        },
        ViewFixture(view: "SpendLimitsCard", name: "every-mac", size: CGSize(width: 360, height: 440)) {
            SpendLimitsCard(macs: SpendFixtures.macs, limits: SpendFixtures.limits)
        },
        ViewFixture(view: "SpendLimitsCard", name: "not-signed-in", size: CGSize(width: 360, height: 300)) {
            SpendLimitsCard(
                macs: [SpendFixtures.macs[0]],
                limits: PlanLimits(claude: .signedOut, antigravity: .notInstalledLimits)
            )
        },
        ViewFixture(view: "SpendLimitsCard", name: "keychain-locked", size: CGSize(width: 360, height: 360)) {
            SpendLimitsCard(
                macs: [SpendFixtures.macs[0]],
                limits: PlanLimits(claude: .keychainLocked, antigravity: SpendFixtures.limits.antigravity)
            )
        },
        ViewFixture(view: "CommanderRowLabel", name: "sidebar", size: CGSize(width: 300, height: 190)) {
            VStack(alignment: .leading, spacing: 4) {
                CommanderRowLabel(title: GeneralRow.title, subtitle: GeneralRow.subtitle, badge: .needsYou)
                Divider()
                CommanderRowLabel(title: "saturn", subtitle: "\(AgentKind.commander.name) · Local", badge: .readyToMerge)
                CommanderRowLabel(title: "monorepo", subtitle: "\(AgentKind.commander.name) · Local", badge: .none)
                CommanderRowLabel(title: "perigee", subtitle: "\(AgentKind.commander.name) · SSH · build-box", badge: .unread)
            }
            .padding(12)
        },
        ViewFixture(view: "TaskHeading", name: "pilot", size: CGSize(width: 420, height: 150)) {
            TaskHeading(
                chat: Chat(projectId: 1, title: "Hamburger menu for mobile", body: "A 3-bar menu that folds into an X, with a focus trap.", source: .chat, status: .running, kind: .task, createdAt: .now.addingTimeInterval(-3600), updatedAt: .now),
                stage: .building, owner: AgentKind.pilot.name
            )
            .padding(16)
        },
        ViewFixture(view: "LegacyAgentNamesHint", name: "default", size: CGSize(width: 460, height: 90)) {
            LegacyAgentNamesHint(files: ["workflows/feature-delivery.yaml", "agents/lead.md"]) {}
                .padding(16)
        },
        ViewFixture(view: "PlanCrewModels", name: "default", size: CGSize(width: 640, height: 250)) {
            PlanCrewModels(plan: .constant(Plan(
                summary: "Add model tiers",
                tasks: [
                    PlanTask(id: "engine", title: "Plan models in SaturnCore and the daemon", model: "opus", modelReason: "Engine and protocol work across many files"),
                    PlanTask(id: "card", title: "Plan card model picker", model: "sonnet", modelReason: "UI tweak in two views"),
                ],
                checkers: [PlanChecker(step: "review", model: "sonnet", modelReason: "Reads a small diff"), PlanChecker(step: "qa", model: "opus", modelReason: "Runs the full app flow")]
            )))
            .background(Theme.fill, in: .rect(cornerRadius: 18, style: .continuous))
            .padding(16)
        },
        ViewFixture(view: "ProviderIcon", name: "sizes", size: CGSize(width: 240, height: 120)) {
            Grid(horizontalSpacing: 20, verticalSpacing: 16) {
                ForEach([ModelCatalog.claudeProviderID, ModelCatalog.antigravityProviderID], id: \.self) { providerID in
                    GridRow {
                        ForEach([14, 15, 18, 48] as [CGFloat], id: \.self) { size in
                            ProviderIcon(providerID: providerID, size: size)
                        }
                    }
                }
            }
        },
        ViewFixture(view: "ApprovalCardContent", name: "waiting", size: CGSize(width: 640, height: 130)) {
            approvalCard(nil)
        },
        ViewFixture(view: "TaskApprovalCard", name: "waiting", size: CGSize(width: 640, height: 160)) {
            TaskApprovalFrame(taskTitle: "Refunds via Stripe", openTask: {}) {
                ApprovalCardContent(
                    title: "Approve “Refunds via Stripe”", detail: "All checks passed. Ready to merge into main.", baseBranch: "main", progress: nil,
                    resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
                )
            }
            .padding(16)
        },
        ViewFixture(view: "TaskApprovalCard", name: "failed", size: CGSize(width: 640, height: 200)) {
            TaskApprovalFrame(taskTitle: "Refunds via Stripe", openTask: {}) {
                ApprovalCardContent(
                    title: "Approve “Refunds via Stripe”", detail: nil, baseBranch: "main",
                    progress: FinishProgress(runId: 7, phase: .failed, error: "Merge conflict in refunds.py"),
                    resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
                )
            }
            .padding(16)
        },
        ViewFixture(view: "ApprovalCardContent", name: "preparing", size: CGSize(width: 640, height: 150)) {
            approvalCard(FinishProgress(runId: 7, phase: .preparingDelivery))
        },
        ViewFixture(view: "ApprovalCardContent", name: "queued", size: CGSize(width: 640, height: 150)) {
            approvalCard(FinishProgress(runId: 7, phase: .queued, position: 2))
        },
        ViewFixture(view: "ApprovalCardContent", name: "failed", size: CGSize(width: 640, height: 190)) {
            approvalCard(FinishProgress(runId: 7, phase: .failed, error: "Merge conflict in crew/builder-1/refunds: refunds.py"))
        },
        ViewFixture(view: "ApprovalCardContent", name: "pending", size: CGSize(width: 640, height: 150)) {
            approvalCard(nil).actionTracker(FixedActionTracker(pending: ["approval:7:approve"]))
        },
        ViewFixture(view: "QuestionCardContent", name: "pending", size: CGSize(width: 640, height: 190)) {
            QuestionCardContent(item: PendingFixtures.question, recipient: "Builder 2", send: { _ in }) { EmptyView() }
                .padding(16)
                .actionTracker(FixedActionTracker(pending: ["answer:3:Postgres"]))
        },
        ViewFixture(view: "ProposalActions", name: "pending", size: CGSize(width: 640, height: 150)) {
            PendingFixtures.proposalCard
                .actionTracker(FixedActionTracker(pending: ["proposal:11:start"]))
        },
        ViewFixture(view: "ModelPicker", name: "default", size: CGSize(width: 260, height: 60)) {
            ModelPicker(selection: "opus", onSelect: { _ in }, providers: ModelCatalog.providers)
        },
        ViewFixture(view: "ModelPickerPopover", name: "default", size: CGSize(width: 368, height: 348)) {
            ModelPickerPopover(
                selection: "opus",
                providers: ModelCatalog.providers,
                onSelect: { _ in },
                effort: nil,
                defaultOptionTitle: nil,
                onDismiss: {}
            )
        },
    ]

    static func approvalCard(_ progress: FinishProgress?) -> some View {
        ApprovalCardContent(
            title: "Approve the work", detail: nil, baseBranch: "main", progress: progress,
            keyGroup: "approval:7:", resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
        )
        .padding(16)
    }

    static func find(view: String, name: String?) -> ViewFixture? {
        all.first { $0.view == view && (name == nil || $0.name == name) }
    }
}

@MainActor
enum PendingFixtures {
    static let question = ChatRequest(
        id: 3, projectId: 1, kind: .question, title: "Which database should the queue use?",
        questions: [HumanQuestion(question: "Which database should the queue use?", options: ["Postgres", "SQLite", "Redis"])],
        createdAt: .now
    )

    static let proposal = ChatMessage(
        id: 11, projectId: 1, taskId: 4, kind: .proposal, text: "Add a refunds endpoint with tests.",
        workflow: "feature-delivery", title: "Refunds endpoint", status: .open, createdAt: .now
    )

    static var proposalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Proposed run").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                Text("Feature delivery").font(.system(size: 12)).foregroundStyle(Tokens.link)
            }
            Text(proposal.title ?? "").font(.system(size: 14, weight: .semibold))
            ProposalActions(proposal: proposal, canStart: true, startHelp: "", dismiss: {}, start: {})
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tokens.hair2))
        .padding(16)
    }
}

struct ViewFixture {
    let view: String
    let name: String
    let size: CGSize
    let make: @MainActor () -> AnyView

    init<Content: View>(view: String, name: String, size: CGSize, @ViewBuilder make: @escaping @MainActor () -> Content) {
        self.view = view
        self.name = name
        self.size = size
        self.make = { AnyView(make()) }
    }
}

enum MachineFixtures {
    static let now = Date()

    static func health(cpu: Double, load: Double, cores: Int = 10, memory: Double, pressure: MemoryPressure = .normal, disk: Double, free: Int64, heldFor minutes: Int = 0) -> HostHealth {
        func sample(at date: Date) -> HostHealthSample {
            HostHealthSample(
                cpuPercent: cpu, load1: load, load5: load, cores: cores, memoryPercent: memory,
                memoryPressure: pressure, diskPercent: disk, diskFreeBytes: free, sampledAt: date
            )
        }
        let history = stride(from: Double(minutes * 60), to: 0, by: -10).map { sample(at: now.addingTimeInterval(-$0)) }
        return HostHealth(sample: sample(at: now), history: history)
    }

    static let all = [
        MachineHealthEntry(id: "mac", name: "dev-mbp", systemImage: "laptopcomputer", health: health(cpu: 34, load: 3.2, memory: 71, disk: 66, free: 310_000_000_000)),
        MachineHealthEntry(id: "server", name: "build-server", systemImage: "server.rack", health: health(cpu: 77, load: 14, memory: 21, disk: 54, free: 420_000_000_000, heldFor: 6)),
        MachineHealthEntry(id: "air", name: "travel-air", systemImage: "laptopcomputer", health: health(cpu: 13, load: 2.1, cores: 8, memory: 60, pressure: .warn, disk: 48, free: 250_000_000_000)),
        MachineHealthEntry(id: "studio", name: "studio", systemImage: "server.rack", health: health(cpu: 41, load: 6.3, memory: 93, pressure: .critical, disk: 70, free: 300_000_000_000)),
        MachineHealthEntry(id: "mini", name: "build-mini", systemImage: "server.rack", health: health(cpu: 22, load: 1.8, cores: 8, memory: 44, disk: 96, free: 9_000_000_000)),
        MachineHealthEntry(id: "old", name: "old-imac", systemImage: "server.rack", health: .offline(since: now.addingTimeInterval(-600))),
    ]
}

enum SpendFixtures {
    static let macs = [
        MacSpend(id: "local", name: "This Mac", spend: SpendSummary(weekUSD: 0, monthUSD: 12)),
        MacSpend(id: "studio", name: "SSH · studio.local", spend: SpendSummary(weekUSD: 257, monthUSD: 642)),
        MacSpend(id: "mini", name: "SSH · mini", spend: SpendSummary(weekUSD: 18, monthUSD: 75), isOffline: true),
    ]

    static let limits = PlanLimits(
        claude: PlanLimits.Claude(
            session: PlanLimits.Window(utilization: 27, resetsAt: date("2026-12-10T22:00:00Z")),
            week: PlanLimits.Window(utilization: 41, resetsAt: date("2026-12-14T01:00:00Z"))
        ),
        antigravity: AntigravityLimits(quotas: AntigravityUsage.parse("""
            Gemini Models\tWeekly Limit Remaining\t74%\t2026-12-17T19:40:07Z
            Gemini Models\tFive Hour Limit Remaining\t1%\t2026-12-11T00:40:07Z
            Claude and GPT models\tWeekly Limit Remaining\t100%\t
            Claude and GPT models\tFive Hour Limit Remaining\t100%\t
            """))
    )

    static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }
}
