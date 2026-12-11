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
        ViewFixture(view: "ActivityLineRow", name: "running-with-failure", size: CGSize(width: 420, height: 300)) {
            ActivityFixtures.chat
        },
        ViewFixture(view: "TodoChecklist", name: "all-done", size: CGSize(width: 460, height: 160)) {
            TodoChecklist(todos: [
                TodoItem(content: "Plan", status: .completed),
                TodoItem(content: "Build", status: .completed),
            ])
            .padding(16)
        },
        ViewFixture(view: "MachinesStrip", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 220)) {
            MachinesStrip(machines: MachineFixtures.all)
                .padding(10)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Tokens.side)
        },
        ViewFixture(view: "ChatSidebar", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            SidebarFixtures.sidebar(needsYouOnly: false)
        },
        ViewFixture(view: "ChatSidebar", name: "needs-you", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            SidebarFixtures.sidebar(needsYouOnly: true)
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
        ViewFixture(view: "TaskChatRowLabel", name: "merge-queue", size: CGSize(width: Tokens.Size.sidebar, height: 470)) {
            MergeQueueFixtures.groups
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
        ViewFixture(view: "SpecWorkerTable", name: "default", size: CGSize(width: 560, height: 230)) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Footer links from the engine").font(.system(size: 14, weight: .semibold))
                SpecWorkerTable(workers: [
                    SpecWorker(role: "builder", name: "Engine Dev", model: "opus", modelReason: "Changes the daemon protocol"),
                    SpecWorker(role: "builder", name: "Front-end Dev", model: "sonnet", modelReason: "UI tweak in two files"),
                    SpecWorker(role: "code-reviewer", name: "Reviewer", model: "sonnet", modelReason: "Reads a small diff"),
                    SpecWorker(role: "qa-tester", name: "QA", model: "opus", modelReason: "Runs the full app flow end to end"),
                ])
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
            .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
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
                    keyGroup: "approval:7:", resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
                )
            }
            .padding(16)
        },
        ViewFixture(view: "TaskApprovalCard", name: "failed", size: CGSize(width: 640, height: 200)) {
            TaskApprovalFrame(taskTitle: "Refunds via Stripe", openTask: {}) {
                ApprovalCardContent(
                    title: "Approve “Refunds via Stripe”", detail: nil, baseBranch: "main",
                    progress: FinishProgress(runId: 7, phase: .failed, error: "Merge conflict in refunds.py"),
                    keyGroup: "approval:7:", resolve: { _, _ in }, openChanges: {}, openMergeQueue: {}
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

enum ActivityFixtures {
    static func tool(_ id: String, _ name: String, _ target: String, error: Bool = false, finished: Bool = true, _ actions: [ActivityAction]) -> ActivityToolCall {
        ActivityToolCall(id: id, name: name, target: target, isError: error, isFinished: finished, actionKeys: actions.map(\.key))
    }

    static func line(_ id: String, running: Bool, actions: [ActivityAction], tools: [ActivityToolCall]) -> TaskActivityLine {
        TaskActivityLine(
            id: id, agentId: 1, agentName: "Builder 79", role: "builder", startedAt: .now, updatedAt: .now,
            isRunning: running, failureCount: tools.filter(\.isError).count, actions: actions, tools: tools
        )
    }

    @MainActor static var chat: some View {
        let edited = ActivityAction.edited(files: ["ActivityRows.swift", "RequestChat.swift", "Fixtures.swift"])
        let tests = ActivityAction.ranTests
        let build = ActivityAction.builtApp
        let running = line("a", running: true, actions: [edited, tests, build], tools: [
            tool("1", "Edit", "Saturn/Views/Chat/ActivityRows.swift", [edited]),
            tool("2", "Edit", "Saturn/Views/Chat/RequestChat.swift", [edited]),
            tool("3", "Edit", "tools/render-view/Sources/Tool/Fixtures.swift", [edited]),
            tool("4", "Bash", "swift test --package-path Packages/SaturnUI", error: true, [tests]),
            tool("5", "Bash", "xcodebuild -scheme Saturn build", finished: false, [build]),
        ])
        let read = ActivityAction.read(files: ["AGENTS.md", "web/AGENTS.md"])
        let done = line("b", running: false, actions: [read], tools: [
            tool("6", "Read", "AGENTS.md", [read]),
            tool("7", "Read", "web/AGENTS.md", [read]),
        ])
        return VStack(alignment: .leading, spacing: 14) {
            ActivityLineRow(line: running, appearance: RoleAppearance(palette: .claude, symbol: "macwindow", face: .frontend), initiallyExpanded: [edited.key]) {}
            ActivityLineRow(line: done) {}
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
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

enum MergeQueueFixtures {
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
                            TaskChatRowLabel(summary: summary, host: summary.project.host ?? "Local", isRemote: summary.project.host != nil, crew: nil)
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
        MachineHealthEntry(id: "server", name: "build-server", systemImage: "server.rack", health: health(cpu: 77, load: 14, memory: 21, disk: 54, free: 420_000_000_000, heldFor: 6)),
        MachineHealthEntry(id: "air", name: "travel-air", systemImage: "laptopcomputer", health: health(cpu: 13, load: 2.1, cores: 8, memory: 60, pressure: .warn, disk: 48, free: 250_000_000_000)),
        MachineHealthEntry(id: "studio", name: "studio", systemImage: "server.rack", health: health(cpu: 41, load: 6.3, memory: 93, pressure: .critical, disk: 70, free: 300_000_000_000)),
        MachineHealthEntry(id: "mini", name: "build-mini", systemImage: "server.rack", health: health(cpu: 22, load: 1.8, cores: 8, memory: 44, disk: 96, free: 9_000_000_000)),
        MachineHealthEntry(id: "old", name: "old-imac", systemImage: "server.rack", health: .offline(since: now.addingTimeInterval(-600))),
    ]
}

@MainActor
enum SidebarFixtures {
    static let local = UUID(uuidString: "00000000-0000-0000-0000-00000000F1C5")!
    static let server = UUID(uuidString: "00000000-0000-0000-0000-00000000F1C6")!
    static let now = Date()

    struct Fixture {
        let daemon: DaemonID
        let project: Project
    }

    static let projects = [
        Fixture(daemon: local, project: project(1, "saturn")),
        Fixture(daemon: server, project: project(2, "perigee", host: "bgomes@macserver")),
        Fixture(daemon: local, project: project(3, "monorepo")),
        Fixture(daemon: local, project: project(4, "lavish")),
    ]

    static func project(_ id: Int64, _ name: String, host: String? = nil) -> Project {
        Project(id: id, name: name, path: "/Users/me/code/\(name)", host: host, isOpen: true, createdAt: now, lastOpenedAt: now)
    }

    static let builder = Agent(id: 9, projectId: 1, role: "builder", name: "Builder 70", status: .working, task: "Your task: ProjectSidebar helper and macOS sidebar", taskId: 11, createdAt: now, updatedAt: now)

    static let chats = [
        summary(11, projects[0], "Left bar v6", .building, minutes: 2, cost: 3.42, workers: [builder]),
        summary(12, projects[0], "Fix flaky merge queue test", .needsYou, minutes: 14, cost: 0.81),
        summary(13, projects[0], "Usage page copy", .idle, minutes: 300),
        summary(21, projects[1], "Healthz endpoint", .stuck, minutes: 6, cost: 1.95),
        summary(22, projects[1], "Pool SSH sessions", .inReview, minutes: 40, cost: 7.10),
        summary(30, projects[2], "Commander", .idle, minutes: 900, kind: .chat),
    ]

    static func summary(_ id: Int64, _ fixture: Fixture, _ title: String, _ stage: ChatStage, minutes: Double, cost: Double = 0, workers: [Agent] = [], kind: RequestKind = .task) -> ChatSummary {
        let date = now.addingTimeInterval(-minutes * 60)
        let chat = Chat(id: id, projectId: fixture.project.id ?? 0, title: title, body: "", source: .chat, status: .running, kind: kind, createdAt: date, updatedAt: date)
        return ChatSummary(daemon: fixture.daemon, chat: chat, project: fixture.project, stage: stage, lastActivity: date, workers: workers, isUnread: false, costUSD: cost)
    }

    static func key(_ daemon: DaemonID, _ project: Project) -> String {
        ProjectFilterKey.make(daemon: daemon, projectID: project.id)
    }

    static func rows(needsYouOnly: Bool) -> (projects: [SidebarProject], total: Int) {
        let result = ProjectSidebar.sections(
            projects: projects, chats: chats, needsYouOnly: needsYouOnly,
            projectId: { key($0.daemon, $0.project) }, name: \.project.name, chatProject: { key($0.daemon, $0.project) },
            chat: \.chat, stage: \.stage, lastActivity: \.lastActivity
        )
        let rows = result.projects.compactMap { entry in
            projects.first { key($0.daemon, $0.project) == entry.projectId }.map { fixture in
                SidebarProject(
                    daemon: fixture.daemon, project: fixture.project, remoteHost: fixture.daemon == server ? "macserver" : nil,
                    badge: .none, isSelected: false, entry: entry
                )
            }
        }
        return (rows, result.needsYouTotal)
    }

    static func sidebar(needsYouOnly: Bool) -> some View {
        let (rows, total) = rows(needsYouOnly: needsYouOnly)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Spacer()
                SidebarIconLabel(symbol: "folder.badge.plus")
                SidebarIconLabel(symbol: "square.and.pencil")
            }
            .frame(height: 30)
            .padding(EdgeInsets(top: 4, leading: 6, bottom: 10, trailing: 0))
            HStack(spacing: 6) {
                SearchFieldLabel()
                NeedsYouToggle(count: total, isOn: .constant(needsYouOnly))
            }
            .padding(.bottom, 8)
            CommanderRowLabel(title: GeneralRow.title, subtitle: GeneralRow.subtitle, badge: .none)
            ProjectsHead(needsYouOnly: needsYouOnly, count: rows.count)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { project in
                    ProjectSectionView(project: project, forceOpen: needsYouOnly || project.project.name == "monorepo", openCommander: {}, newChat: {}) {
                        ForEach(project.entry.chats) { chat in
                            TaskChatRowLabel(
                                summary: chat, host: chat.daemon == server ? "bgomes@macserver" : "This Mac", isRemote: chat.daemon == server,
                                crew: chat.workers.isEmpty ? nil : .claude
                            )
                            if !chat.workers.isEmpty {
                                SubtaskToggle(subtasks: chat.workers.map { Subtask(agent: $0, status: .running) }, isOpen: .constant(false))
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            FinishedRow(finished: 55, closed: 14) {}
            MachinesStrip(machines: Array(MachineFixtures.all.prefix(2)))
            SidebarFooterBar(weeklySpend: 403, usage: {}, settings: {}, spend: {})
        }
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 10, trailing: 10))
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.side)
    }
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
