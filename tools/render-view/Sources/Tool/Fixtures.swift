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
        ViewFixture(view: "MachinesSection", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 320)) {
            MachinesSection(machines: MachineFixtures.all, expandedIDs: ["studio", "old"])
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
        ViewFixture(view: "ChatRowContent", name: "merge-queue", size: CGSize(width: Tokens.Size.sidebar, height: 470)) {
            SidebarFixtures.groups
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
        ViewFixture(view: "ApprovalCardContent", name: "preparing", size: CGSize(width: 640, height: 150)) {
            approvalCard(FinishProgress(runId: 7, phase: .preparingDelivery))
        },
        ViewFixture(view: "ApprovalCardContent", name: "queued", size: CGSize(width: 640, height: 150)) {
            approvalCard(FinishProgress(runId: 7, phase: .queued, position: 2))
        },
        ViewFixture(view: "ApprovalCardContent", name: "failed", size: CGSize(width: 640, height: 190)) {
            approvalCard(FinishProgress(runId: 7, phase: .failed, error: "Merge conflict in crew/builder-1/refunds: refunds.py"))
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

    static func approvalCard(_ progress: FinishProgress) -> some View {
        ApprovalCardContent(
            title: "Approve the work", detail: nil, baseBranch: "main", progress: progress,
            resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
        )
        .padding(16)
    }

    static func find(view: String, name: String?) -> ViewFixture? {
        all.first { $0.view == view && (name == nil || $0.name == name) }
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

enum SidebarFixtures {
    static let now = Date()
    static let daemon = DaemonID()
    static let saturn = Project(id: 1, name: "saturn", path: "/Users/dev/saturn", isOpen: true, createdAt: now, lastOpenedAt: now)
    static let api = Project(id: 2, name: "api", path: "/srv/api", host: "build-box", isOpen: true, createdAt: now, lastOpenedAt: now)

    static func summary(_ id: Int64, _ title: String, project: Project = saturn, stage: ChatStage, minutesAgo: Double, cost: Double = 0, queue: (MergeQueueState, Int)? = nil) -> ChatSummary {
        let chat = Chat(id: id, projectId: project.id!, title: title, body: "", source: .chat, status: .running, kind: .task, parentChatId: 1, createdAt: now, updatedAt: now)
        let entry = queue.map { state, position in
            MergeQueueEntry(id: id, projectId: project.id!, taskId: id, runId: id, ownerChatId: 1, title: title, state: state, position: position)
        }
        return ChatSummary(
            daemon: daemon, chat: chat, project: project, stage: stage, lastActivity: now.addingTimeInterval(-minutesAgo * 60), workers: [],
            isUnread: false, costUSD: cost, detail: entry?.state.title, queueEntry: entry
        )
    }

    static let rows = [
        summary(11, "Hidden merge agent per project", stage: .queuedToMerge, minutesAgo: 2, cost: 4.15, queue: (.merging, 1)),
        summary(12, "Healthz endpoint", project: api, stage: .queuedToMerge, minutesAgo: 6, cost: 1.2, queue: (.resolving, 1)),
        summary(13, "Machine health list in the sidebar", stage: .queuedToMerge, minutesAgo: 9, cost: 2.6, queue: (.queued, 2)),
        summary(14, "Show progress while an approved task merges", stage: .queuedToMerge, minutesAgo: 14, cost: 3.05, queue: (.held, 3)),
        summary(15, "Spend notices only in task chats", stage: .readyToMerge, minutesAgo: 20, cost: 1.9),
        summary(16, "Rename the agent tiers", stage: .needsYou, minutesAgo: 31, cost: 0.8),
        summary(17, "Provider-aware model picker", stage: .building, minutesAgo: 3, cost: 0.6),
    ]

    static var groups: some View {
        let grouped = ChatGroup.groupedTasks(rows, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(ChatGroup.sidebarGroups, id: \.self) { group in
                if let items = grouped[group] {
                    VStack(alignment: .leading, spacing: 1) {
                        GroupHeader(title: group.title, color: group.titleColor, count: items.count, isOpen: true) {}
                        ForEach(items) { summary in
                            ChatRowContent(summary: summary) {
                                ChatRowTitle(summary: summary)
                            } machine: {
                                Text(summary.project.host ?? "Local").lineLimit(1)
                            } workers: {
                                EmptyView()
                            }
                            .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 8))
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.side)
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
        MachineHealthEntry(id: "mini", name: "build-mini", systemImage: "server.rack", health: health(cpu: 88, load: 9.4, cores: 8, memory: 64, disk: 84, free: 81_000_000_000)),
        MachineHealthEntry(id: "studio", name: "studio", systemImage: "server.rack", health: health(cpu: 97, load: 31, memory: 93, pressure: .critical, disk: 92, free: 34_000_000_000, heldFor: 6)),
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
