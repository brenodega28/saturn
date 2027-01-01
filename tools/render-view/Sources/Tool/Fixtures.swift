import SaturnCore
import SaturnUI
import SwiftUI

// To add a fixture, append a ViewFixture: the view's type name, a fixture name, a default size and the view built from sample data.
// App views (Saturn/) and SaturnUI views are both in scope; app views that read AppModel or DaemonWorkspace from the environment need those injected.
@MainActor
enum FixtureCatalog {
    static let all: [ViewFixture] = [
        ViewFixture(view: "AppGeneralSettings", name: "default", size: CGSize(width: 720, height: 420)) {
            AppGeneralSettings(clearAllData: {})
        },
        ViewFixture(view: "ClearAllDataConfirmCard", name: "default", size: CGSize(width: 340, height: 420)) {
            ClearAllDataConfirmCard()
        },
        ViewFixture(view: "NotificationSettings", name: "default", size: CGSize(width: 560, height: 620)) {
            NotificationSettings()
        },
        ViewFixture(view: "AccountsSettingsContent", name: "verified", size: CGSize(width: 640, height: 520)) {
            SettingsPage("Accounts", subtitle: "Applies to every project. A change takes effect on each agent’s next turn.") {
                AccountsSettingsContent(
                    provider: .claudeSignIn(account: "dev@example.com", isSignedIn: true),
                    antigravityStatus: .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 12, problem: nil),
                    agyCheck: .found(path: URL(fileURLWithPath: "/Users/me/.local/bin/agy"), version: "1.5.28"),
                    antigravityAuth: AntigravityAuth(lastVerifiedAt: Date(timeIntervalSince1970: 1_765_702_800))
                )
            }
            .padding(24)
            .background(Theme.windowBackground)
        },
        ViewFixture(view: "AccountsSettingsContent", name: "signed-out", size: CGSize(width: 640, height: 560)) {
            SettingsPage("Accounts", subtitle: "Applies to every project. A change takes effect on each agent’s next turn.") {
                AccountsSettingsContent(
                    provider: .apiKey(isStored: true),
                    antigravityStatus: .signedOut(problem: "Antigravity isn’t signed in. Sign in with Google or run `agy login` in Terminal."),
                    agyCheck: .found(path: URL(fileURLWithPath: "/Users/me/.local/bin/agy"), version: "1.5.28"),
                    antigravityAuth: AntigravityAuth(action: .signingIn)
                )
            }
            .padding(24)
            .background(Theme.windowBackground)
        },
        ViewFixture(view: "FirstRunAntigravityRow", name: "states", size: CGSize(width: 620, height: 520)) {
            VStack(spacing: 0) {
                FirstRunAntigravityRow(
                    agy: .found(path: URL(fileURLWithPath: "/Users/me/.local/bin/agy"), version: "1.5.28"),
                    status: .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 12, problem: nil),
                    isReady: true
                )
                Divider().overlay(Theme.hairline)
                FirstRunAntigravityRow(
                    agy: .found(path: URL(fileURLWithPath: "/Users/me/.local/bin/agy"), version: "1.5.28"),
                    status: .signedOut(problem: nil),
                    isReady: false
                )
                Divider().overlay(Theme.hairline)
                FirstRunAntigravityRow(
                    agy: .found(path: URL(fileURLWithPath: "/Users/me/.local/bin/agy"), version: "1.5.28"),
                    status: .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: false, modelCount: 0, problem: "Credentials expired."),
                    isReady: false,
                    auth: AntigravityAuth(error: "Antigravity sign-in timed out. Try again and complete sign-in in your browser.")
                )
            }
            .card(cornerRadius: 16)
            .padding(20)
            .background(Theme.windowBackground)
        },
        ViewFixture(view: "ConnectingView", name: "splash", size: CGSize(width: 520, height: 300)) {
            ConnectingView()
        },
        ViewFixture(view: "LaunchFailureView", name: "unreachable", size: CGSize(width: 520, height: 300)) {
            LaunchFailureView(message: "Orbit didn’t start. It exited right after launch.", retry: {})
        },
        ViewFixture(view: "ConnectingView", name: "checking", size: CGSize(width: 520, height: 520)) {
            ConnectingView(phase: .checking)
        },
        ViewFixture(view: "LaunchFailureView", name: "checks", size: CGSize(width: 640, height: 640)) {
            LaunchFailureView(message: "Orbit keeps exiting right after it starts, so Saturn stopped restarting it.", report: OrbitFixtures.failedReport, retry: {})
                .background(Theme.windowBackground)
        },
        ViewFixture(view: "OrbitRepairNote", name: "fixes", size: CGSize(width: 440, height: 240)) {
            OrbitRepairNote(report: OrbitFixtures.repairedReport, dismiss: {})
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
        },
        ViewFixture(view: "RemoteAccessSettingsView", name: "tailnet", size: CGSize(width: 760, height: 560)) {
            RemoteAccessSettingsView(previewStatus: try? JSONDecoder().decode(RemoteAccessStatus.self, from: Data("""
            {"enabled": true, "port": 7878, "addresses": ["127.0.0.1", "192.168.1.24", "100.101.102.103"], "pairedDevices": []}
            """.utf8)))
        },
        ViewFixture(view: "WorkspacesSettingsView", name: "default", size: CGSize(width: 760, height: 640)) {
            ProjectPaneFixtures.injected(WorkspacesSettingsView(project: SidebarFixtures.projects[0].project))
                .background(Theme.windowBackground)
        },
        ViewFixture(view: "DemoStopButton", name: "default", size: CGSize(width: 360, height: 70)) {
            DemoStopButton(startedAt: Date().addingTimeInterval(-754)) {}
        },
        ViewFixture(view: "EmptyState", name: "default", size: CGSize(width: 520, height: 360)) {
            EmptyState("No tasks yet", message: "Describe what you want built and the Commander plans it.")
        },
        ViewFixture(view: "PageTabStrip", name: "default", size: CGSize(width: 560, height: 120)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 4) {
                    PageTabBar(title: "Healthz", helpText: "", accessibilityTitle: "", isActive: true, focus: {}, close: {}) { Image(systemName: "bubble.left").font(.system(size: 12.5)).frame(width: 16) }
                    PageTabBar(title: "Terminal", helpText: "", accessibilityTitle: "", isActive: false, focus: {}, close: {}) { Image(systemName: "terminal").font(.system(size: 12.5)).frame(width: 16) }
                }
                HStack(alignment: .bottom, spacing: 4) {
                    PageTabBar(title: "Pin the tab close button to the trailing edge of the tab", helpText: "", accessibilityTitle: "", isActive: true, focus: {}, close: {}) { Image(systemName: "bubble.left").font(.system(size: 12.5)).frame(width: 16) }
                    PageTabBar(title: "Merge queue and Ready to merge inside each project", helpText: "", accessibilityTitle: "", isActive: false, focus: {}, close: {}) { Image(systemName: "bubble.left").font(.system(size: 12.5)).frame(width: 16) }
                }
            }
            .padding(10)
            .background(Tokens.side)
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
        ViewFixture(view: "ActivityLineRow", name: "running-thinking", size: CGSize(width: 420, height: 90)) {
            ActivityFixtures.thinking
        },
        ViewFixture(view: "CommanderActivity", name: "running-command-last", size: CGSize(width: 640, height: 520)) {
            ActivityFixtures.commanderChat()
        },
        ViewFixture(view: "CommanderActivity", name: "single-command-no-thinking-row", size: CGSize(width: 640, height: 360)) {
            ActivityFixtures.singleCommandChat()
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
            ProjectPaneFixtures.injected(SidebarFixtures.sidebar(needsYouOnly: false))
        },
        ViewFixture(view: "ChatSidebar", name: "needs-you", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            SidebarFixtures.sidebar(needsYouOnly: true)
        },
        ViewFixture(view: "ChatSidebar", name: "merge-queue-expanded", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            SidebarFixtures.sidebar(needsYouOnly: false, chats: SidebarFixtures.mergeChats, openProjects: ["saturn", "perigee"])
        },
        ViewFixture(view: "ChatSidebar", name: "merge-queue-collapsed", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            SidebarFixtures.sidebar(needsYouOnly: false, chats: SidebarFixtures.mergeChats, openProjects: [])
        },
        ViewFixture(view: "ChatSidebar", name: "empty-project-expanded", size: CGSize(width: Tokens.Size.sidebar, height: 420)) {
            SidebarFixtures.sidebar(needsYouOnly: false, chats: [], openProjects: ["monorepo"])
        },
        ViewFixture(view: "ProjectPane", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 520)) {
            ProjectPaneFixtures.pane()
        },
        ViewFixture(view: "SpendSection", name: "default", size: CGSize(width: Tokens.Size.sidebar, height: 220)) {
            SpendSection(spend: CommanderSpend(today: 3.42, week: 24.15), limits: CommanderFixtures.limits, refresh: {})
                .padding(16).background(Tokens.side)
        },
        ViewFixture(view: "SpendSection", name: "refreshing", size: CGSize(width: Tokens.Size.sidebar, height: 220)) {
            SpendSection(spend: CommanderSpend(today: 3.42, week: 24.15), limits: CommanderFixtures.limits, refresh: {}, isRefreshing: true)
                .padding(16).background(Tokens.side)
        },
        ViewFixture(view: "CommanderPane", name: "commander", size: CGSize(width: Tokens.Size.sidebar, height: 1180)) {
            CommanderFixtures.pane(isGeneral: false)
        },
        ViewFixture(view: "CommanderPane", name: "running-and-finished", size: CGSize(width: Tokens.Size.sidebar, height: 360)) {
            CommanderFixtures.tasksOnly(CommanderFixtures.runningAndFinished)
        },
        ViewFixture(view: "CommanderPane", name: "only-finished", size: CGSize(width: Tokens.Size.sidebar, height: 200)) {
            CommanderFixtures.tasksOnly(CommanderFixtures.onlyFinished)
        },
        ViewFixture(view: "CommanderPane", name: "general", size: CGSize(width: Tokens.Size.sidebar, height: 900)) {
            CommanderFixtures.pane(isGeneral: true)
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
                CommanderRowLabel(title: "saturn", subtitle: "Local", badge: .readyToMerge, openTitle: {})
                CommanderRowLabel(title: "monorepo", subtitle: "Local", badge: .none)
                CommanderRowLabel(title: "perigee", subtitle: CommanderRow.location(remoteHost: SSHDestination.displayName("bgomes@macserver.local")), badge: .unread)
            }
            .padding(12)
        },
        ViewFixture(view: "CommanderRowLabel", name: "states", size: CGSize(width: 300, height: 230)) {
            VStack(alignment: .leading, spacing: 4) {
                CommanderRowLabel(title: "saturn", subtitle: "Local", badge: .none, openTitle: {})
                CommanderRowLabel(title: "monorepo", subtitle: "Local", badge: .none, openTitle: {}, appsRunning: true)
                CommanderRowLabel(title: "perigee", subtitle: "Local", badge: .needsYou, openTitle: {}, needsYou: 3, appsRunning: true)
                CommanderRowLabel(title: "docs", subtitle: "Local", badge: .none, openTitle: {}, running: 2)
            }
            .padding(12)
        },
        ViewFixture(view: "ProjectRow", name: "counts",size: CGSize(width: Tokens.Size.sidebar, height: 250)) {
            ProjectPaneFixtures.injected(VStack(alignment: .leading, spacing: 4) {
                ProjectRow(project: ProjectRowFixtures.row("saturn", needsYou: 3, running: 2, badge: .needsYou, tasks: true), isOpen: true, open: {}, toggle: {})
                ProjectRow(project: ProjectRowFixtures.row("monorepo", needsYou: 12, running: 1, badge: .needsYou, tasks: true), isOpen: true, open: {}, toggle: {})
                ProjectRow(project: ProjectRowFixtures.row("perigee", running: 4, host: "build-box", tasks: true), isOpen: false, open: {}, toggle: {})
                ProjectRow(project: ProjectRowFixtures.row("docs", badge: .readyToMerge, tasks: true), isOpen: false, open: {}, toggle: {})
                ProjectRow(project: ProjectRowFixtures.row("notes"), isOpen: false, open: {}, toggle: {})
            }
            .padding(12))
        },
        ViewFixture(view: "MergeQueueCard", name: "default", size: CGSize(width: 560, height: 230)) {
            MergeQueueCard(entries: MergeQueueFixtures.card, remove: { _ in })
                .padding(16)
        },
        ViewFixture(view: "TaskChatRowLabel", name: "merge-queue", size: CGSize(width: Tokens.Size.sidebar, height: 540)) {
            MergeQueueFixtures.groups
        },
        ViewFixture(view: "TaskHeading", name: "pilot", size: CGSize(width: 420, height: 150)) {
            TaskHeading(
                chat: Chat(projectId: 1, title: "Hamburger menu for mobile", body: "A 3-bar menu that folds into an X, with a focus trap.", source: .chat, status: .running, kind: .task, createdAt: .now.addingTimeInterval(-3600), updatedAt: .now),
                stage: .building, owner: AgentKind.pilot.name
            )
            .padding(16)
        },
        ViewFixture(view: "AddMachineSheet", name: "this-mac", size: CGSize(width: 600, height: 300)) {
            AddMachineFixtures.sheet(error: nil)
        },
        ViewFixture(view: "AddMachineSheet", name: "different-history", size: CGSize(width: 600, height: 380)) {
            AddMachineFixtures.sheet(error: "That folder has a different history. Saturn root commit 3f9c2ab71d04e8c5a6b0f1d2e3a4b5c6d7e8f901, build-box root commit 9a1b2c3d4e5f60718293a4b5c6d7e8f9012a3b4c. Nothing was linked.")
        },
        ViewFixture(view: "EnvironmentVariablesView", name: "populated", size: CGSize(width: 600, height: 560)) {
            EnvironmentVariablesFixtures.view(rows: EnvironmentVariablesFixtures.populated)
        },
        ViewFixture(view: "EnvironmentVariablesView", name: "empty", size: CGSize(width: 600, height: 340)) {
            EnvironmentVariablesFixtures.view(rows: [])
        },
        ViewFixture(view: "ChatComposerToolbar", name: "machine-picker", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions(mode: .spec, grill: .standard), machines: AddMachineFixtures.machines, machine: AddMachineFixtures.machines[1])
        },
        ViewFixture(view: "CommanderGlyph", name: "idle", size: CGSize(width: 190, height: 70)) {
            HStack(spacing: 18) {
                CommanderGlyph(badge: .none)
                CommanderGlyph(badge: .needsYou, needsYou: 2)
                CommanderGlyph(badge: .none, running: 3)
            }
            .padding(18)
        },
        ViewFixture(view: "CommanderGlyph", name: "running", size: CGSize(width: 190, height: 70)) {
            HStack(spacing: 18) {
                CommanderGlyph(badge: .none, appsRunning: true)
                CommanderGlyph(badge: .needsYou, needsYou: 2, appsRunning: true)
                CommanderGlyph(badge: .none, running: 3, appsRunning: true)
            }
            .padding(18)
        },
        ViewFixture(view: "RunCard", name: "one", size: CGSize(width: 760, height: 220)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.running)])
        },
        ViewFixture(view: "RunCard", name: "many", size: CGSize(width: 760, height: 470)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.running), RunCardFixtures.api(.starting), RunCardFixtures.storybook(.running)])
        },
        ViewFixture(view: "RunCard", name: "crashed", size: CGSize(width: 760, height: 330)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.running), RunCardFixtures.api(.failed)])
        },
        ViewFixture(view: "RunCard", name: "stopped", size: CGSize(width: 760, height: 220)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.stopped)])
        },
        ViewFixture(view: "RunCard", name: "folded", size: CGSize(width: 760, height: 100)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.running), RunCardFixtures.api(.running), RunCardFixtures.storybook(.starting)], isFolded: true)
        },
        ViewFixture(view: "RunCard", name: "folded-overflow", size: CGSize(width: 520, height: 100)) {
            RunCardFixtures.card(RunCardFixtures.crowd, isFolded: true)
        },
        ViewFixture(view: "RunCard", name: "remote", size: CGSize(width: 760, height: 220)) {
            RunCardFixtures.card([RunCardFixtures.dashboard(.running)], host: "studio")
        },
        ViewFixture(view: "BackgroundJobsRow", name: "collapsed", size: CGSize(width: 520, height: 70)) {
            BackgroundJobsRow(jobs: BackgroundJobFixtures.three, fixedNow: BackgroundJobFixtures.now).padding(16)
        },
        ViewFixture(view: "BackgroundJobsRow", name: "expanded-one-job", size: CGSize(width: 520, height: 130)) {
            BackgroundJobsRow(jobs: [BackgroundJobFixtures.three[0]], isExpanded: true, fixedNow: BackgroundJobFixtures.now).padding(16)
        },
        ViewFixture(view: "BackgroundJobsRow", name: "expanded-three-jobs", size: CGSize(width: 520, height: 230)) {
            BackgroundJobsRow(jobs: BackgroundJobFixtures.three, isExpanded: true, fixedNow: BackgroundJobFixtures.now).padding(16)
        },
        ViewFixture(view: "BackgroundJobsBadge", name: "sidebar-rows", size: CGSize(width: Tokens.Size.sidebar, height: 250)) {
            VStack(alignment: .leading, spacing: 4) {
                CommanderRowLabel(title: GeneralRow.title, subtitle: GeneralRow.subtitle, badge: .none, backgroundJobs: 2)
                CommanderRowLabel(title: "saturn", subtitle: "Local", badge: .none, openTitle: {}, backgroundJobs: 1)
                TaskChatRowLabel(summary: MergeQueueFixtures.summary(31, "Queue backend", stage: .building, minutesAgo: 12, cost: 0.84), crew: nil, backgroundJobs: 3)
                TaskChatRowLabel(summary: MergeQueueFixtures.summary(32, "Refunds via Stripe", stage: .building, minutesAgo: 30, cost: 1.2), crew: nil)
            }
            .padding(10)
            .background(Tokens.side)
        },
        ViewFixture(view: "CommanderMachineCaption", name: "away", size: CGSize(width: 420, height: 64)) {
            CommanderMachineCaption(machineName: "build-box").padding(16)
        },
        ViewFixture(view: "TaskChatRowLabel", name: "machine", size: CGSize(width: Tokens.Size.sidebar, height: 130)) {
            VStack(spacing: 1) {
                TaskChatRowLabel(summary: MergeQueueFixtures.summary(31, "Queue backend", stage: .building, minutesAgo: 12, cost: 0.84), crew: nil, machineName: "build-box")
                TaskChatRowLabel(summary: MergeQueueFixtures.summary(32, "Refunds via Stripe", stage: .building, minutesAgo: 30, cost: 1.2), crew: nil)
            }
            .padding(10)
            .background(Tokens.side)
        },
        ViewFixture(view: "TaskHeading", name: "machine", size: CGSize(width: 420, height: 170)) {
            TaskHeading(
                chat: Chat(projectId: 1, title: "Hamburger menu for mobile", body: "A 3-bar menu that folds into an X, with a focus trap.", source: .chat, status: .running, kind: .task, createdAt: .now.addingTimeInterval(-3600), updatedAt: .now),
                stage: .building, owner: AgentKind.pilot.name, machineName: "build-box"
            )
            .padding(16)
        },
        ViewFixture(view: "ProviderBadges", name: "claude-only", size: CGSize(width: 260, height: 50)) {
            ProviderBadges([.claude]).padding(16)
        },
        ViewFixture(view: "ProviderBadges", name: "both", size: CGSize(width: 260, height: 50)) {
            ProviderBadges([.claude, .antigravity]).padding(16)
        },
        ViewFixture(view: "TaskHeading", name: "both-providers", size: CGSize(width: 420, height: 175)) {
            TaskHeading(
                chat: Chat(projectId: 1, title: "Hamburger menu for mobile", body: "A 3-bar menu that folds into an X, with a focus trap.", source: .chat, status: .running, kind: .task, createdAt: .now.addingTimeInterval(-3600), updatedAt: .now),
                stage: .building, owner: AgentKind.pilot.name, providers: [.claude, .antigravity]
            )
            .padding(16)
        },
        ViewFixture(view: "PlanLimitHoldContent", name: "paused", size: CGSize(width: 560, height: 140)) {
            PlanLimitHoldContent(
                title: PlanLimitNotice.paused(PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: Date(timeIntervalSince1970: 1_765_702_800)), timeZone: .gmt),
                detail: nil, resume: {}, fail: {}
            )
            .padding(16)
        },
        ViewFixture(view: "PlanLimitBannerContent", name: "commander", size: CGSize(width: 640, height: 80)) {
            PlanLimitBannerContent(limits: [PlanLimitGuard(provider: .claude, window: "week", utilization: 0.91, resetsAt: Date(timeIntervalSince1970: 1_765_702_800))])
                .padding(16)
        },
        ViewFixture(view: "PlanLimitThresholdControl", name: "default", size: CGSize(width: 520, height: 120)) {
            PlanLimitThresholdControl(value: .constant(0.9)).padding(16)
        },
        ViewFixture(view: "LegacyAgentNamesHint", name: "default", size: CGSize(width: 460, height: 90)) {
            LegacyAgentNamesHint(files: ["agents/lead.md"]) {}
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
        ViewFixture(view: "MirroredTaskCards", name: "commander", size: CGSize(width: 720, height: 860)) {
            MirroredTaskCardsFixtures.chat()
        },
        ViewFixture(view: "PermissionCard", name: "manage-projects", size: CGSize(width: 680, height: 380)) {
            MirroredTaskCardsFixtures.manageProjects()
        },
        ViewFixture(view: "PermissionCard", name: "run-apps", size: CGSize(width: 640, height: 150)) {
            MirroredTaskCardsFixtures.runAppsCard()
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
        ViewFixture(view: "ChatRequestCard", name: "gate", size: CGSize(width: 640, height: 150)) {
            ProjectPaneFixtures.requestCard(.gate, "Gate: deploy to production", "Builder 2 wants to run the deploy script.")
        },
        ViewFixture(view: "ChatRequestCard", name: "budget", size: CGSize(width: 640, height: 150)) {
            ProjectPaneFixtures.requestCard(.budget, "Budget reached: $20.00", "This run hit its spend limit and is on hold.")
        },
        ViewFixture(view: "ChatRequestCard", name: "failure", size: CGSize(width: 640, height: 150)) {
            ProjectPaneFixtures.requestCard(.failure, "Run failed", "The build step exited with code 1.")
        },
        ViewFixture(view: "SpecCard", name: "open", size: CGSize(width: 640, height: 230)) {
            PendingFixtures.specCard(.open)
        },
        ViewFixture(view: "SpecCard", name: "denied", size: CGSize(width: 640, height: 190)) {
            PendingFixtures.specCard(.denied)
        },
        ViewFixture(view: "ProposalActions", name: "pending", size: CGSize(width: 640, height: 150)) {
            PendingFixtures.proposalCard
                .actionTracker(FixedActionTracker(pending: ["proposal:11:start"]))
        },
        ViewFixture(view: "ClearedHistoryButton", name: "cleared-chat", size: CGSize(width: 720, height: 220)) {
            ClearedFixtures.clearedChat
        },
        ViewFixture(view: "ClearedHistoryView", name: "two-clears", size: CGSize(width: 640, height: 560)) {
            ClearedHistoryView(sections: ClearedFixtures.sections, ownerName: AgentKind.commander.name) {}
        },
        ViewFixture(view: "ModelPicker", name: "default", size: CGSize(width: 260, height: 60)) {
            ModelPicker(selection: "opus", onSelect: { _ in }, providers: ModelCatalog.providers)
        },
        ViewFixture(view: "ModelPicker", name: "observed-opus-5-6", size: CGSize(width: 260, height: 60)) {
            ModelPicker(selection: "opus", onSelect: { _ in }, providers: ModelPickerFixtures.observed)
        },
        ViewFixture(view: "ChatComposerToolbar", name: "commander", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions(mode: .spec, grill: .high))
        },
        ViewFixture(view: "ChatComposerToolbar", name: "general-vibe", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions(mode: .vibe, grill: .low))
        },
        ViewFixture(view: "ChatComposerToolbar", name: "auto", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions(mode: .auto, grill: .high))
        },
        ViewFixture(view: "ChatComposerToolbar", name: "pending", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions(mode: .vibe, grill: .high), busy: [.grill, .model])
        },
        ViewFixture(view: "ChatComposerToolbar", name: "pilot", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: nil)
        },
        ViewFixture(view: "ChatComposerToolbar", name: "new-chat-draft", size: ComposerToolbarFixtures.size) {
            ComposerToolbarFixtures.toolbar(plan: PlanOptions())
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
        ViewFixture(view: "ModelPickerPopover", name: "pinned-expanded", size: CGSize(width: 368, height: 356)) {
            ModelPickerPopover(
                selection: "claude-opus-5-5",
                providers: ModelCatalog.providers,
                onSelect: { _ in },
                effort: nil,
                defaultOptionTitle: nil,
                onDismiss: {}
            )
        },
        ViewFixture(view: "ModelPickerPopover", name: "observed-opus-5-6", size: CGSize(width: 368, height: 348)) {
            ModelPickerPopover(
                selection: "opus",
                providers: ModelPickerFixtures.observed,
                onSelect: { _ in },
                effort: nil,
                defaultOptionTitle: nil,
                onDismiss: {}
            )
        },
        ViewFixture(view: "MachinePageView", name: "idle", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.idle)
        },
        ViewFixture(view: "MachinePageView", name: "up-to-date", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.upToDate)
        },
        ViewFixture(view: "MachinePageView", name: "update-available", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.updateAvailable)
        },
        ViewFixture(view: "MachinePageView", name: "confirming-update", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.confirmingUpdate)
        },
        ViewFixture(view: "MachinePageView", name: "update-failed", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.updateFailed)
        },
        ViewFixture(view: "MachinePageView", name: "running", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.running)
        },
        ViewFixture(view: "MachinePageView", name: "agents-up-to-date", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.upToDate))
        },
        ViewFixture(view: "MachinePageView", name: "agents-update-available", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.updateAvailable))
        },
        ViewFixture(view: "MachinePageView", name: "agents-updating", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.updating))
        },
        ViewFixture(view: "MachinePageView", name: "agents-failed", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.failed))
        },
        ViewFixture(view: "MachinePageView", name: "agents-latest-unknown", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.latestUnknown))
        },
        ViewFixture(view: "MachinePageView", name: "agents-empty", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.agents(.empty))
        },
        ViewFixture(view: "MachinePageView", name: "done-with-warnings", size: MachinePageFixtures.size) {
            MachinePageView(state: MachinePageFixtures.doneWithWarnings)
        },
        ViewFixture(view: "RunGraphCard", name: "rework-round", size: CGSize(width: 960, height: 260)) {
            RunGraphCard(graph: PipelineFixtures.reworkGraph, roles: [], isLegacy: false).padding(16)
        },
        ViewFixture(view: "RunGraphCard", name: "older-workflow", size: CGSize(width: 960, height: 240)) {
            RunGraphCard(graph: PipelineFixtures.legacyGraph, roles: [], isLegacy: true).padding(16)
        },
        ViewFixture(view: "TaskPane", name: "mixed-criteria", size: CGSize(width: 340, height: 1180)) {
            TaskPaneFixtures.pane(data: TaskPaneFixtures.data, openCriterion: 1)
        },
        ViewFixture(view: "TaskPane", name: "before-planning", size: CGSize(width: 340, height: 520)) {
            TaskPaneFixtures.pane(data: TaskPaneFixtures.empty, openCriterion: nil)
        },
        ViewFixture(view: "TaskPane", name: "waiting", size: CGSize(width: 340, height: 520)) {
            TaskPaneFixtures.pane(data: TaskPaneFixtures.empty, openCriterion: nil, waitingOn: ["Add the refunds table", "Ship the API"])
        },
        ViewFixture(view: "SpecCard", name: "roadmap", size: CGSize(width: 640, height: 640)) {
            PendingFixtures.specCard(.open, tasks: RoadmapFixtures.tasks)
        },
        ViewFixture(view: "SpecCard", name: "roadmap-live", size: CGSize(width: 640, height: 760)) {
            PendingFixtures.specCard(.open, tasks: RoadmapFixtures.liveTasks, majorTaskId: 100)
        },
        ViewFixture(view: "ChatSidebar", name: "major-task", size: CGSize(width: Tokens.Size.sidebar, height: 520)) {
            SidebarFixtures.sidebar(needsYouOnly: false, chats: SidebarFixtures.majorChats, openProjects: ["saturn"])
        },
        ViewFixture(view: "TaskChatRowLabel", name: "waiting", size: CGSize(width: Tokens.Size.sidebar, height: 160)) {
            RoadmapFixtures.waitingRows
        },
        ViewFixture(view: "WaitingBanner", name: "default", size: CGSize(width: 640, height: 90)) {
            WaitingBanner(waitingOn: ["Add the refunds table", "Ship the API"]).padding(16)
        },
        ViewFixture(view: "DependentsConfirmationCard", name: "close", size: CGSize(width: 460, height: 230)) {
            DependentsConfirmationCard(prompt: RoadmapFixtures.prompt).padding(20)
        },
        ViewFixture(view: "LaunchSplash", name: "default", size: CGSize(width: 1280, height: 800)) {
            LaunchSplash(status: "Checking your setup…")
        },
        ViewFixture(view: "LaunchSplash", name: "syncing", size: CGSize(width: 1280, height: 800)) {
            LaunchSplash(status: ProjectSync.copying(0.42).status)
        },
    ] + EvalFixtures.all + SpecGateFixtures.all + ExplorerFixtures.all + RenderingFixtures.all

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
enum ProjectRowFixtures {
    static func row(_ name: String, needsYou: Int = 0, running: Int = 0, badge: CommanderBadge = .none, host: String? = nil, tasks: Bool = false) -> SidebarProject {
        let now = Date()
        let project = Project(id: Int64(abs(name.hashValue % 1000)), name: name, path: "/Users/me/code/\(name)", host: host, isOpen: true, createdAt: now, lastOpenedAt: now)
        let entry = ProjectSidebar.ProjectEntry<String, ChatSummary>(
            projectId: name, needsYouCount: needsYou, runningCount: running, rank: needsYou > 0 ? 0 : 1, lastActivity: now, chats: tasks ? [SidebarFixtures.chats[0]] : []
        )
        return SidebarProject(daemon: UUID(), project: project, remoteHost: host, badge: badge, isSelected: false, entry: entry)
    }
}

@MainActor
enum AddMachineFixtures {
    static let machines = [
        ProjectMachine(daemonID: "home", name: "This Mac", path: "/Users/me/code/saturn", memberProjectID: 1, isHome: true, isReachable: true),
        ProjectMachine(daemonID: "box", name: "build-box", path: "/home/me/saturn", memberProjectID: 4, isHome: false, isReachable: true),
    ]

    static func sheet(error: String?) -> some View {
        AddMachineSheetContent(projectName: "Saturn", kind: .constant(.thisMac), error: error, onAdd: {}, onCancel: {}) {
            ThisMacFolderSection(path: "/Users/me/code/saturn-clone", choose: {})
        }
        .background(Tokens.raised)
    }
}

enum ModelPickerFixtures {
    static let observed = ModelCatalog.providers(antigravityModels: nil, claudeAliasVersions: ["opus": "claude-opus-5-6"])
}

enum ComposerToolbarFixtures {
    static let size = CGSize(width: 560, height: 96)

    static func toolbar(plan: PlanOptions?, busy: Set<ChatSetting> = [], machines: [ProjectMachine] = [], machine: ProjectMachine? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(Tokens.text2).frame(width: 30, height: 30)
            Spacer()
            if let plan { PlanPickers(options: plan, busy: busy, machines: machines, machine: machine, onChange: { _ in }) }
            ModelPicker(selection: "opus", onSelect: { _ in }, providers: ModelCatalog.providers, isBusy: busy.contains(.model))
            Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(Tokens.primaryForeground)
                .frame(width: 32, height: 32).background(Tokens.primaryBackground, in: Circle())
        }
        .font(.system(size: 13))
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 10, trailing: 14))
        .background(Tokens.raised, in: .rect(cornerRadius: Tokens.Radius.composer, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.composer, style: .continuous).strokeBorder(Tokens.hair2))
        .padding(16)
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
        title: "Refunds endpoint", status: .open, createdAt: .now
    )

    static func specCard(_ status: ProposalStatus, tasks: [SpecDraftTask] = [], majorTaskId: Int64? = nil) -> some View {
        let info = SpecDraftInfo(version: 2, criteria: 4, review: SpecReviewStatus(), draftId: "refunds")
        var json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(info)) as! [String: Any]
        if let majorTaskId { json["majorTaskId"] = majorTaskId }
        if !tasks.isEmpty { json["tasks"] = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(tasks)) }
        let card = ChatMessage(
            id: 12, projectId: 1, taskId: 4, kind: .specDraft, text: String(decoding: try! JSONSerialization.data(withJSONObject: json), as: UTF8.self),
            title: "Refunds endpoint", status: status, createdAt: .now
        )
        let chat = Chat(id: 4, projectId: 1, title: "Refunds", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now)
        return SpecCard(card: card, task: chat, project: SidebarFixtures.projects[0].project, spec: nil, hasActiveRun: false)
            .padding(16)
            .environment(ProjectPaneFixtures.workspace)
    }

    static var proposalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Proposed run").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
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

@MainActor
enum ClearedFixtures {
    static let clearedAt = Date(timeIntervalSince1970: 1_797_000_000)

    static func message(_ id: Int64, _ kind: ChatMessageKind, _ text: String, minutes: Double, cleared: Date) -> ChatMessage {
        ChatMessage(id: id, projectId: 1, taskId: 1, kind: kind, text: text, createdAt: cleared.addingTimeInterval(-minutes * 60), clearedAt: cleared)
    }

    static let sections: [ClearedSection] = {
        let latest = clearedAt
        let earlier = clearedAt.addingTimeInterval(-26 * 3600)
        return [
            ClearedSection(clearedAt: latest, messages: [
                message(5, .note, ChatSession.clearedNote, minutes: 90, cleared: latest),
                message(6, .user, "Plan the refunds endpoint and split it into tasks.", minutes: 80, cleared: latest),
                message(7, .agent, "I made two tasks: **Refunds API** and **Refunds UI**. Both are building now.", minutes: 79, cleared: latest),
            ]),
            ClearedSection(clearedAt: earlier, messages: [
                message(1, .user, "What changed in the merge queue this week?", minutes: 30, cleared: earlier),
                message(2, .agent, "Three tasks merged and one is waiting on a conflict in `refunds.py`.", minutes: 29, cleared: earlier),
            ]),
        ]
    }()

    static var clearedChat: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                ClearedHistoryButton {}
            }
            ChatNote(text: ChatSession.clearedNote)
            Spacer()
        }
        .padding(EdgeInsets(top: 12, leading: 28, bottom: 16, trailing: 28))
    }
}

enum ActivityFixtures {
    static func tool(_ id: String, _ name: String, _ target: String, error: Bool = false, finished: Bool = true, _ actions: [ActivityAction]) -> ActivityToolCall {
        ActivityToolCall(id: id, name: name, target: target, isError: error, isFinished: finished, actionKeys: actions.map(\.key))
    }

    static func line(_ id: String, agent: String = "Builder 79", running: Bool, actions: [ActivityAction], tools: [ActivityToolCall]) -> TaskActivityLine {
        TaskActivityLine(
            id: id, agentId: 1, agentName: agent, role: "builder", startedAt: .now, updatedAt: .now,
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
            tool("5", "Bash", "xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/DerivedData COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH=\"$HOME/Library/Developer/Xcode/DerivedData/CompilationCache.noindex\"", finished: false, [build]),
        ])
        let read = ActivityAction.read(files: ["AGENTS.md", "web/AGENTS.md"])
        let done = line("b", running: false, actions: [read], tools: [
            tool("6", "Read", "AGENTS.md", [read]),
            tool("7", "Read", "web/AGENTS.md", [read]),
        ])
        return VStack(alignment: .leading, spacing: 14) {
            ActivityLineRow(line: running, appearance: RoleAppearance(palette: .claude, symbol: "macwindow", face: .frontend), initiallyExpanded: [edited.key])
            ActivityLineRow(line: done)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor static func commanderChat() -> some View {
        let read = ActivityAction.read(files: ["spec/activity.md", "AGENTS.md"])
        let commands = ActivityAction.ranCommands(count: 1)
        let tests = ActivityAction.ranTests
        let earlier = line("d", agent: "Commander", running: false, actions: [read], tools: [
            tool("1", "Read", "spec/activity.md", [read]),
            tool("2", "Read", "AGENTS.md", [read]),
        ])
        let running = line("e", agent: "Commander", running: true, actions: TaskActivity.merged([commands, tests], running: [commands.key]), tools: [
            tool("3", "Bash", "swift test --package-path Packages/SaturnCore --filter TaskActivity", [tests]),
            tool("4", "Bash", "git log --oneline -5", finished: false, [commands]),
        ])
        return ProjectPaneFixtures.injected(
            VStack(alignment: .leading, spacing: 18) {
                RequestBubble(text: "Check the activity work landed on main.", date: .now, attachments: [])
                ActivityLineRow(line: earlier)
                AgentBubble(role: nil, name: "Commander", date: .now) {
                    ChatText("The spec is merged. I’ll run the tests and look at the log.")
                }
                ActivityLineRow(line: running, initiallyExpanded: [tests.key])
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Tokens.window)
        )
    }

    @MainActor static func singleCommandChat() -> some View {
        let commands = ActivityAction.ranCommands(count: 1)
        let running = line("f", agent: "Commander", running: true, actions: [commands], tools: [
            tool("1", "Bash", "git log --oneline -5", finished: false, [commands]),
        ])
        return ProjectPaneFixtures.injected(
            VStack(alignment: .leading, spacing: 18) {
                RequestBubble(text: "Show me the latest commits.", date: .now, attachments: [])
                ActivityLineRow(line: running)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Tokens.window)
        )
    }

    @MainActor static var thinking: some View {
        let read = ActivityAction.read(files: ["AGENTS.md"])
        let running = line("c", running: true, actions: [read], tools: [
            tool("1", "Read", "AGENTS.md", [read]),
        ])
        return ActivityLineRow(line: running)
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
        var chat = Chat(id: id, projectId: project.id!, title: title, body: "", source: .chat, status: .running, kind: .task, parentChatId: 1, createdAt: now.addingTimeInterval(-4320), updatedAt: now)
        if stage == .finished {
            chat.createdAt = now.addingTimeInterval(-183_600 - 7200)
            chat.finishedAt = now.addingTimeInterval(-7200)
        }
        let entry = queue.map { state, position in
            MergeQueueEntry(id: id, projectId: project.id!, taskId: id, runId: id, ownerChatId: 1, title: title, state: state, position: position)
        }
        return ChatSummary(
            daemon: daemon, chat: chat, project: project, stage: stage, lastActivity: now.addingTimeInterval(-minutesAgo * 60), workers: [],
            isUnread: false, costUSD: cost, detail: entry?.state.title, queueEntry: entry
        )
    }

    static let card = [
        MergeQueueEntry(id: 1, projectId: 1, taskId: 11, runId: 11, ownerChatId: 1, title: "Hidden merge agent per project", state: .merging, position: 1),
        MergeQueueEntry(id: 2, projectId: 1, taskId: 12, runId: 12, ownerChatId: 1, title: "Rename the cart", state: .resolving, position: 2, conflictFiles: ["src/cart.ts"]),
        MergeQueueEntry(id: 3, projectId: 1, taskId: 13, runId: 13, ownerChatId: 1, title: "Add refunds", state: .held, position: 3, holdUntilTaskId: 11, holdUntilTitle: "Hidden merge agent per project"),
        MergeQueueEntry(id: 4, projectId: 1, taskId: 14, runId: 14, ownerChatId: 1, title: "Fix VAT", state: .queued, position: 4),
        MergeQueueEntry(id: 5, projectId: 1, taskId: 160, runId: 15, ownerChatId: 1, title: "Ship docs", state: .failed, position: 5, error: "Blocked: the main checkout has uncommitted changes."),
    ]

    static let rows = [
        summary(11, "Hidden merge agent per project", stage: .queuedToMerge, minutesAgo: 2, cost: 4.15, queue: (.merging, 1)),
        summary(12, "Healthz endpoint", project: api, stage: .queuedToMerge, minutesAgo: 6, cost: 1.2, queue: (.resolving, 1)),
        summary(13, "Machine health list in the sidebar", stage: .queuedToMerge, minutesAgo: 9, cost: 2.6, queue: (.queued, 2)),
        summary(14, "Show progress while an approved task merges", stage: .queuedToMerge, minutesAgo: 14, cost: 3.05, queue: (.held, 3)),
        summary(15, "Spend notices only in task chats", stage: .readyToMerge, minutesAgo: 20, cost: 1.9),
        summary(16, "Rename the agent tiers", stage: .needsYou, minutesAgo: 31, cost: 0.8),
        summary(17, "Provider-aware model picker", stage: .building, minutesAgo: 3, cost: 0.6),
        summary(18, "Usage page copy", stage: .finished, minutesAgo: 120, cost: 2.2),
    ]

    static var groups: some View {
        let grouped = ChatGroup.groupedTasks(rows, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(ChatGroup.allCases, id: \.self) { group in
                if let items = grouped[group] {
                    VStack(alignment: .leading, spacing: 1) {
                        GroupHeader(title: group.title, color: group.titleColor, count: items.count, isOpen: true) {}
                        ForEach(items) { summary in
                            TaskChatRowLabel(summary: summary, crew: nil)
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
        Fixture(daemon: server, project: project(2, "perigee", host: "bgomes@macserver", openedMinutesAgo: 6)),
        Fixture(daemon: local, project: project(3, "monorepo", openedMinutesAgo: 900)),
        Fixture(daemon: local, project: project(4, "lavish", openedMinutesAgo: 1500)),
        Fixture(daemon: server, project: project(5, "ledger", host: "bgomes@macserver", openedMinutesAgo: 1200)),
    ]

    static func project(_ id: Int64, _ name: String, host: String? = nil, openedMinutesAgo: Double = 0) -> Project {
        Project(id: id, name: name, path: "/Users/me/code/\(name)", host: host, isOpen: true, createdAt: now, lastOpenedAt: now.addingTimeInterval(-openedMinutesAgo * 60))
    }

    static let builder = Agent(id: 9, projectId: 1, role: "builder", name: "Builder 70", status: .working, task: "Your task: ProjectSidebar helper and macOS sidebar", taskId: 11, createdAt: now, updatedAt: now)

    static let chats = [
        summary(11, projects[0], "Left bar v6", .building, minutes: 2, cost: 3.42, workers: [builder]),
        summary(12, projects[0], "Fix flaky merge queue test", .needsYou, minutes: 14, cost: 0.81),
        summary(13, projects[0], "Usage page copy", .finished, minutes: 300),
        summary(21, projects[1], "Healthz endpoint", .stuck, minutes: 6, cost: 1.95),
        summary(22, projects[1], "Pool SSH sessions", .inReview, minutes: 40, cost: 7.10),
        summary(30, projects[2], "Commander", .idle, minutes: 900, kind: .chat),
    ]

    static func summary(_ id: Int64, _ fixture: Fixture, _ title: String, _ stage: ChatStage, minutes: Double, cost: Double = 0, workers: [Agent] = [], kind: RequestKind = .task) -> ChatSummary {
        let date = now.addingTimeInterval(-minutes * 60)
        var chat = Chat(id: id, projectId: fixture.project.id ?? 0, title: title, body: "", source: .chat, status: .running, kind: kind, createdAt: date.addingTimeInterval(-4320), updatedAt: date)
        if stage == .finished || stage == .done {
            chat.createdAt = date.addingTimeInterval(-183_600)
            chat.finishedAt = date
        }
        return ChatSummary(daemon: fixture.daemon, chat: chat, project: fixture.project, stage: stage, lastActivity: date, workers: workers, isUnread: false, costUSD: cost)
    }

    static func key(_ daemon: DaemonID, _ project: Project) -> String {
        ProjectFilterKey.make(daemon: daemon, projectID: project.id)
    }

    static let mergeChats = [
        queued(41, projects[0], "Hidden merge agent per project", .merging, 1, minutes: 3),
        queued(42, projects[0], "Machine health list in the sidebar", .queued, 2, minutes: 9),
        summary(43, projects[0], "Spend notices only in task chats", .readyToMerge, minutes: 20, cost: 1.9),
        summary(44, projects[0], "Left bar v6", .building, minutes: 2, cost: 3.42, workers: [builder]),
        queued(51, projects[1], "Pool SSH sessions", .conflict, 1, minutes: 12),
        summary(52, projects[1], "Healthz endpoint", .idle, minutes: 60),
    ]

    static func edited(_ item: ChatSummary, _ change: (inout Chat) -> Void) -> ChatSummary {
        var chat = item.chat
        change(&chat)
        return ChatSummary(daemon: item.daemon, chat: chat, project: item.project, stage: item.stage, lastActivity: item.lastActivity, workers: item.workers, isUnread: false, costUSD: item.costUSD)
    }

    static var majorChats: [ChatSummary] {
        func member(_ id: Int64, _ title: String, _ status: ChatStatus, _ stage: ChatStage, cost: Double, minutes: Double) -> ChatSummary {
            edited(summary(id, projects[0], title, stage, minutes: minutes, cost: cost, workers: stage == .building ? [builder] : [])) {
                $0.status = status
                $0.majorTaskId = 100
            }
        }
        let major = edited(summary(100, projects[0], "Refunds roadmap", .building, minutes: 1, cost: 0.62)) { $0.isMajorTask = true }
        return [
            major,
            member(101, "Add the refunds table", .done, .done, cost: 1.4, minutes: 90),
            member(102, "Ship the API", .running, .building, cost: 2.35, minutes: 3),
            member(103, "Document refunds", .waitingOnYou, .needsYou, cost: 0.4, minutes: 12),
        ]
    }

    static func queued(_ id: Int64, _ fixture: Fixture, _ title: String, _ state: MergeQueueState, _ position: Int, minutes: Double) -> ChatSummary {
        var item = summary(id, fixture, title, .queuedToMerge, minutes: minutes, cost: 1.4)
        item.queueEntry = MergeQueueEntry(id: id, projectId: fixture.project.id ?? 0, taskId: id, runId: id, ownerChatId: nil, title: title, state: state, position: position)
        return item
    }

    static func rows(needsYouOnly: Bool, chats: [ChatSummary] = chats) -> (projects: [SidebarProject], total: Int) {
        let split = ProjectMerge.split(chats) { key($0.daemon, $0.project) }
        let result = ProjectSidebar.sections(
            projects: projects, chats: split.rest, needsYouOnly: needsYouOnly, projectLastActivity: \.project.lastOpenedAt,
            projectId: { key($0.daemon, $0.project) }, name: \.project.name, chatProject: { key($0.daemon, $0.project) },
            chat: \.chat, stage: \.stage, lastActivity: \.lastActivity
        )
        let rows = result.projects.compactMap { entry in
            projects.first { key($0.daemon, $0.project) == entry.projectId }.map { fixture in
                SidebarProject(
                    daemon: fixture.daemon, project: fixture.project, remoteHost: fixture.daemon == server ? "macserver" : nil,
                    badge: .none, isSelected: false, entry: entry, merge: split.byProject[entry.projectId] ?? ProjectMerge()
                )
            }
        }
        let ordered = ProjectSidebar.ordered(rows, attention: { $0.needsAttention }, lastActivity: { $0.entry.lastActivity }, name: { $0.project.name })
        return (ordered, result.needsYouTotal)
    }

    static func sidebar(needsYouOnly: Bool, chats: [ChatSummary] = chats, openProjects: Set<String> = ["monorepo"]) -> some View {
        let (rows, total) = rows(needsYouOnly: needsYouOnly, chats: chats)
        let groups = MajorTaskGroups(open: chats, closed: [])
        if chats != SidebarFixtures.chats {
            for row in rows { AppDefaults.store.set(openProjects.contains(row.project.name), forKey: row.openKey) }
        }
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
                    ProjectSectionView(project: project, forceOpen: needsYouOnly || openProjects.contains(project.project.name), openCommander: {}) {
                        ProjectMergeGroups(merge: project.merge) { chat in
                            TaskChatRowLabel(summary: chat, crew: nil)
                        }
                        ForEach(groups.topLevel(project.entry.chats)) { chat in
                            if let group = groups.group(for: chat) {
                                MajorTaskNest(group: group, isSelected: false, isOpen: .constant(true), open: {}) { member in
                                    TaskChatRowLabel(summary: member, crew: member.workers.isEmpty ? nil : .claude)
                                    if !member.workers.isEmpty {
                                        SubtaskToggle(subtasks: member.workers.map { Subtask(agent: $0, status: .running) }, isOpen: .constant(false))
                                    }
                                }
                            } else {
                                TaskChatRowLabel(summary: chat, crew: chat.workers.isEmpty ? nil : .claude)
                                if !chat.workers.isEmpty {
                                    SubtaskToggle(subtasks: chat.workers.map { Subtask(agent: $0, status: .running) }, isOpen: .constant(false))
                                }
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

@MainActor
enum ProjectPaneFixtures {
    static let workspace: DaemonWorkspace = {
        let root = FileManager.default.temporaryDirectory.appending(path: "render-view-project-pane", directoryHint: .isDirectory)
        let replica = try! ReplicaDatabase(url: root.appending(path: "replica.sqlite"), stateURL: root.appending(path: "state.json"), daemonID: SidebarFixtures.local)
        let client = DaemonClient(transport: .socket(root.appending(path: "none.sock")), replicasDirectory: root)
        let paths = AppPaths(root: root)
        let model = AppModel(connection: DaemonConnection(client: client, replica: replica), clientPaths: paths, daemonPaths: paths)
        model.local.configs[1] = ProjectConfig(agents: [
            AgentProfile(id: "reviewer", name: "Reviewer", kind: .checker),
            AgentProfile(id: "docs", name: "Docs writer", kind: .builder),
        ])
        projectModel = model
        return model.local
    }()
    nonisolated(unsafe) private static var projectModel: AppModel?

    static func requestCard(_ kind: ChatRequestKind, _ title: String, _ body: String) -> some View {
        let item = ChatRequest(id: 20, projectId: 1, kind: kind, title: title, body: body, createdAt: .now)
        return ChatRequestCard(item: item)
            .padding(16)
            .environment(workspace)
            .environment(projectModel!)
    }

    static func injected(_ view: some View) -> some View {
        view.environment(workspace).environment(projectModel!)
    }

    static func pane() -> some View {
        ProjectPane(project: SidebarFixtures.projects[0].project)
            .environment(workspace)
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

enum MachinePageFixtures {
    static let size = CGSize(width: 1240, height: 980)
    static let now = Date()

    static func history(cpu: Double, memory: Double, disk: Double, net: Double) -> [HealthPoint] {
        (0..<120).map { index in
            let step = Double(index)
            return HealthPoint(
                at: now.addingTimeInterval(-30 * Double(119 - index)),
                cpu: max(2, cpu + cpu * 0.4 * sin(step * 0.21)), memory: memory + 4 * sin(step * 0.09), disk: disk,
                netBytesPerSec: max(50_000, net + net * 0.6 * sin(step * 0.33 + 1))
            )
        }
    }

    static func checks(_ states: [DiagnosticCheck.State], results: [String], notes: [String: (String, MachineFixID?)] = [:]) -> [DiagnosticCheck] {
        MachineDiagnostics.checks.enumerated().map { index, check in
            let state = states[index]
            let note = state == .warn ? notes[check.id] : nil
            return DiagnosticCheck(
                id: check.id, name: check.name, state: state, result: state.isFinished ? results[index] : nil,
                note: note?.0, fix: note?.1.map(DiagnosticFix.init)
            )
        }
    }

    static let serverResults = [
        "SSH handshake 38 ms", "ada@example.com", "Ada Lovelace <ada@example.com>", ".crew/ in 2 projects", "480 GB",
        "25.6 GB free", "3000–3029 free", "off by 0.2 s", "27.4.0",
    ]

    static let tools = [
        MachineTool(name: "Claude CLI", version: "2.4.1", state: .ok), MachineTool(name: "git", version: "2.47.1", state: .ok),
        MachineTool(name: "Node", version: "22.11.0", state: .ok), MachineTool(name: "Python", version: "3.12.7", state: .ok),
        MachineTool(name: "uv", version: "0.5.11", state: .ok), MachineTool(name: "pnpm", version: "9.15.0", state: .ok),
    ]

    static let server: MachineDetail = {
        let health = HostHealth(sample: HostHealthSample(
            cpuPercent: 10, load1: 0.9, load5: 0.8, cores: 10, memoryPercent: 20, diskPercent: 52, diskFreeBytes: 480_000_000_000, sampledAt: now
        ))
        let passed = DiagnosticsReport(
            state: .done, startedAt: now.addingTimeInterval(-2 * 86400 - 600), durationMs: 17_800,
            checks: checks(Array(repeating: .ok, count: 9), results: serverResults)
        )
        return MachineDetail(
            name: "ada@macserver.local", kind: .server, status: MachineDetail.Status(level: .green, text: "Online"),
            connection: MachineDetail.Connection(kind: .ssh, text: "SSH · key ~/.ssh/id_ed25519"), model: "Mac mini · M2 Pro · 32 GB",
            os: "macOS 15.1", uptimeSeconds: 21 * 86400, saturnVersion: "0.1.1", daemonVersion: "0.1.1 (a1b2c3d)", daemonUpdateAvailable: false, latencyMs: 4, health: health,
            network: MachineNetwork(interface: "Ethernet", inBytesPerSec: 800_000, outBytesPerSec: 200_000),
            memoryTopApp: MachineApp(name: "Docker", bytes: 2_400_000_000),
            history: history(cpu: 10, memory: 20, disk: 52, net: 1_000_000),
            projects: [
                MachineProject(id: 1, name: "saturn", path: "/Users/ada/code/saturn", branch: "saturn/merge-agent", chats: [.init(stage: "building")], workers: [.init(role: "builder")], diskBytes: 3_400_000_000),
                MachineProject(id: 2, name: "monorepo", path: "/Users/ada/code/monorepo", branch: "main", diskBytes: 5_800_000_000),
            ],
            agents: [
                MachineAgent(id: 11, name: "Builder 1", role: "builder", project: "saturn", activity: "Hidden per-project merge agent · in .crew/builder-1", cpuPercent: 3.1, memoryBytes: 410_000_000, startedAt: now.addingTimeInterval(-840)),
                MachineAgent(id: 12, name: "Commander", role: "commander", project: "saturn", activity: "Watching the merge agent", cpuPercent: 0.4, memoryBytes: 220_000_000, startedAt: now.addingTimeInterval(-840)),
            ],
            tools: tools + [MachineTool(name: "Docker", version: "27.4.0", state: .ok)], diagnostics: passed
        )
    }()

    static var idle: MachinePageState {
        MachinePageState(detail: server, canRunDiagnostics: true, diagnosticsButtonTitle: "Run diagnostics", isConnected: true, now: now)
    }

    static var upToDate: MachinePageState { idle }

    enum AgentsCase { case upToDate, updateAvailable, updating, failed, latestUnknown, empty }

    static func agents(_ kind: AgentsCase) -> MachinePageState {
        var state = idle
        state.tab = .agents
        let checked = now.addingTimeInterval(-300)
        let claude = AgentCLI(provider: .claude, installedVersion: "2.1.4", latestVersion: "2.1.4", checkedAt: checked)
        let agy = AgentCLI(provider: .antigravity, installedVersion: "1.0.3", latestVersion: "1.0.3", checkedAt: checked)
        switch kind {
        case .upToDate:
            state.agents = [claude, agy]
        case .updateAvailable:
            state.agents = [
                AgentCLI(provider: .claude, installedVersion: "2.1.2", latestVersion: "2.1.4", updateAvailable: true, checkedAt: checked), agy,
            ]
        case .updating:
            state.agents = [
                AgentCLI(provider: .claude, installedVersion: "2.1.2", latestVersion: "2.1.4", updateAvailable: true, state: .updating, checkedAt: checked),
                AgentCLI(provider: .antigravity, state: .checking),
            ]
        case .failed:
            state.agents = [
                AgentCLI(provider: .claude, installedVersion: "2.1.2", latestVersion: "2.1.4", updateAvailable: true, state: .failed, error: "npm install exited with status 1: EACCES permission denied", checkedAt: checked),
                AgentCLI(provider: .antigravity),
            ]
            state.agentsProblem = "Couldn’t reach the daemon: the connection timed out."
        case .latestUnknown:
            state.agents = [claude, AgentCLI(provider: .antigravity, installedVersion: "1.0.3", checkedAt: checked)]
        case .empty:
            state.agents = []
        }
        return state
    }

    static var updateAvailable: MachinePageState {
        var state = idle
        state.detail.daemonVersion = "0.1.0 (9f8e7d6)"
        state.detail.daemonUpdateAvailable = true
        return state
    }

    static var confirmingUpdate: MachinePageState {
        var state = updateAvailable
        state.daemonUpdate = DaemonUpdateState(isConfirming: true, runningTasks: 2)
        return state
    }

    static var updateFailed: MachinePageState {
        var state = updateAvailable
        state.daemonUpdate = DaemonUpdateState(problem: "Orbit on macserver didn’t start.")
        return state
    }

    static var running: MachinePageState {
        var detail = server
        let states: [DiagnosticCheck.State] = [.ok, .ok, .ok, .ok, .ok, .running, .waiting, .waiting, .waiting]
        detail.diagnostics = DiagnosticsReport(state: .running, startedAt: now.addingTimeInterval(-9), checks: checks(states, results: serverResults))
        return MachinePageState(detail: detail, canRunDiagnostics: false, diagnosticsButtonTitle: "Running diagnostics…", isConnected: true, now: now)
    }

    static var doneWithWarnings: MachinePageState {
        let health = HostHealth(sample: HostHealthSample(
            cpuPercent: 12, load1: 1.4, load5: 1.2, cores: 12, memoryPercent: 84, memoryPressure: .warn, diskPercent: 55, diskFreeBytes: 450_000_000_000, sampledAt: now
        ))
        let results = [
            "Local · no SSH needed", "ada@example.com", "Ada Lovelace <ada@example.com>", ".crew/ in 2 projects", "450 GB",
            "5.8 GB free", "3000–3029 free", "off by 0.2 s", "not running",
        ]
        let notes: [String: (String, MachineFixID?)] = [
            "memory": ("Workers may slow down when memory goes past 80%. Xcode is using 6.1 GB.", .showTopApps),
            "docker": ("2 projects list Docker in their setup command. Start Docker Desktop or remove it from setup.", .openDocker),
        ]
        let states: [DiagnosticCheck.State] = [.ok, .ok, .ok, .ok, .ok, .warn, .ok, .ok, .warn]
        let detail = MachineDetail(
            name: "adas-macbook-pro", kind: .laptop, status: MachineDetail.Status(level: .amber, text: "Online · RAM high"),
            model: "MacBook Pro · M3 Max · 36 GB", os: "macOS 15.2", uptimeSeconds: 3 * 86400, saturnVersion: "0.1.1", daemonVersion: "0.1.1 (a1b2c3d)", daemonUpdateAvailable: false, health: health,
            network: MachineNetwork(interface: "Wi-Fi", inBytesPerSec: 3_100_000, outBytesPerSec: 400_000),
            memoryTopApp: MachineApp(name: "Xcode", bytes: 6_100_000_000),
            history: history(cpu: 12, memory: 78, disk: 55, net: 2_500_000),
            projects: [
                MachineProject(id: 3, name: "perigee", path: "/Users/ada/code/perigee", branch: "saturn/phase-1", chats: [.init(stage: "stuck")], diskBytes: 2_100_000_000),
                MachineProject(id: 4, name: "listo", path: "/Users/ada/code/listo", branch: "main", diskBytes: 640_000_000),
            ],
            tools: tools + [MachineTool(name: "Docker", version: "27.4.0", state: .notRunning)],
            diagnostics: DiagnosticsReport(state: .done, startedAt: now.addingTimeInterval(-20), durationMs: 18_200, checks: checks(states, results: results, notes: notes))
        )
        return MachinePageState(
            detail: detail, topApps: [MachineApp(name: "Xcode", bytes: 6_100_000_000), MachineApp(name: "Safari", bytes: 2_300_000_000), MachineApp(name: "Slack", bytes: 900_000_000)],
            canRunDiagnostics: true, diagnosticsButtonTitle: "Run again", isConnected: true, now: now
        )
    }
}

@MainActor
enum PipelineFixtures {
    static let crew = PipelineCrew(checkers: [
        PipelineChecker(name: "Code Reviewer", role: "code-reviewer"),
        PipelineChecker(name: "QA", role: "qa-tester"),
    ])
    static let review = DeliveryPipeline.checkID("Code Reviewer")
    static let qa = DeliveryPipeline.checkID("QA")

    static func step(_ id: Int64, _ stepId: String, _ outcome: String?, running: Bool = false) -> RunStep {
        RunStep(
            id: id, runId: 7, stepId: stepId, status: running ? .running : .succeeded, outcome: outcome,
            startedAt: .now.addingTimeInterval(Double(id) * 60), endedAt: running ? nil : .now.addingTimeInterval(Double(id) * 60 + 50)
        )
    }

    static var reworkGraph: RunGraph {
        let run = Run(id: 7, projectId: 1, taskId: 4, currentStep: "build", status: .running, startedAt: .now, title: "Refunds endpoint")
        let steps = [
            step(1, DeliveryPipeline.planID, StepOutcome.done),
            step(2, DeliveryPipeline.buildID, StepOutcome.done),
            step(3, review, StepOutcome.changesRequested),
            step(4, DeliveryPipeline.buildID, nil, running: true),
        ]
        return RunGraph(pipeline: DeliveryPipeline(crew: crew), run: run, steps: steps, hold: nil)
    }

    static let legacySnapshot = """
    name: Feature delivery
    steps:
    - id: plan
      type: agent
      agent: pilot
    - id: build
      type: spawn
      agent: builder
    - id: review
      type: agent
      agent: pilot
      routes: {approved: qa, changes_requested: build}
    - id: qa
      type: agent
      agent: checker
      routes: {passed: approve, failed: build}
    - id: approve
      type: approval
    """

    static var legacyGraph: RunGraph {
        let run = Run(
            id: 3, projectId: 1, taskId: 2, workflow: "feature-delivery", currentStep: "end", status: .succeeded,
            startedAt: .now, title: "Old run", workflowSnapshot: legacySnapshot
        )
        let pipeline = DeliveryPipeline.legacy(snapshot: legacySnapshot) ?? DeliveryPipeline()
        let steps = ["plan", "build", "review", "qa", "approve", "end"].enumerated().map { step(Int64($0.offset + 1), $0.element, StepOutcome.done) }
        return RunGraph(pipeline: pipeline, run: run, steps: steps, hold: nil)
    }
}

@MainActor
enum MirroredTaskCardsFixtures {
    static let project = SidebarFixtures.projects[0].project

    static func task(_ id: Int64, _ title: String) -> Chat {
        Chat(id: id, projectId: 1, title: title, body: "", source: .chat, status: .running, kind: .task, parentChatId: 1, createdAt: .now, updatedAt: .now)
    }

    static let gateRun = Run(id: 7, projectId: 1, taskId: 5, workflow: "delivery", status: .waitingOnYou, startedAt: .now, title: "Refunds via Stripe", baseBranch: "main")
    static let gateHold = RunHold(reason: .gates, stepId: "gates", requestId: 30, message: "Gate findings need your decision")
    static let gateRequest = ChatRequest(
        id: 30, projectId: 1, taskId: 5, runId: 7, kind: .gate, title: "Gate findings need your decision",
        body: "New dependency: stripe@14.2.0 (npm). Not on the allowlist.", createdAt: .now
    )
    static let permission = ChatMessage(
        id: 12, projectId: 1, taskId: 6, kind: .permission, text: "npm install --save-dev vitest", title: "Builder 3", createdAt: .now,
        permissionStatus: .pending
    )

    static let forgetProject = ChatMessage(
        id: 13, projectId: 1, taskId: 1, kind: .permission,
        text: ProjectAction.forget(project: nil).cardText(project: Project(name: "api", path: "/Users/me/code/api", isOpen: true, createdAt: .now, lastOpenedAt: .now)),
        title: "General", createdAt: .now, permissionStatus: .pending, capability: .manageProjects
    )

    static let createProject = ChatMessage(
        id: 14, projectId: 1, taskId: 1, kind: .permission,
        text: ProjectAction.create(name: "notes", parentDirectory: "/Users/me/code").cardText(project: nil),
        title: "General", createdAt: .now, permissionStatus: .allowedOnce, capability: .manageProjects
    )

    static func manageProjects() -> some View {
        ProjectPaneFixtures.injected(
            VStack(alignment: .leading, spacing: 18) {
                PermissionCard(card: forgetProject, project: project)
                PermissionCard(card: createProject, project: project)
            }
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Tokens.window)
        )
    }

    static let runAppsPermission = ChatMessage(
        id: 15, projectId: 1, taskId: 1, kind: .permission, text: "Start the app “web” for checkout: `npm run dev` on port 5173.",
        title: "Commander", createdAt: .now, permissionStatus: .pending, capability: .runApps
    )

    static func runAppsCard() -> some View {
        ProjectPaneFixtures.injected(
            PermissionCard(card: runAppsPermission, project: project)
                .padding(24)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Tokens.window)
        )
    }

    static func chat() -> some View {
        let timeline = RunTimeline(run: gateRun, pipeline: DeliveryPipeline(), steps: [], hold: gateHold, inbox: [gateRequest])
        return ProjectPaneFixtures.injected(
            VStack(alignment: .leading, spacing: 18) {
                RequestBubble(text: "Ship refunds and add a test runner.", date: .now, attachments: [])
                AgentBubble(role: nil, name: "Commander", date: .now) {
                    ChatText("I started two tasks: **Refunds via Stripe** and **Add Vitest**. Their cards show up here as they need you.")
                }
                ChatNote(text: "Task “Refunds via Stripe” needs your decision on gate findings — saturn://chat/5")
                TaskCardRow(task: task(4, "Queue backend"), openTask: {}) {
                    QuestionCardContent(item: PendingFixtures.question, recipient: "Pilot", send: { _ in }) { EmptyView() }
                }
                TaskCardRow(task: task(5, "Refunds via Stripe"), openTask: {}) {
                    Text("The gates found things you need to decide on: continue, or send the work back.").font(.system(size: 14))
                    HoldCard(run: gateRun, project: project, hold: gateHold, timeline: timeline, reload: {})
                }
                TaskCardRow(task: task(6, "Add Vitest"), openTask: {}) {
                    PermissionCard(card: permission, project: project)
                }
            }
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Tokens.window)
        )
    }
}

@MainActor
enum TaskPaneFixtures {
    static let project = SidebarFixtures.projects[0].project
    static let now = Date()

    static let chat = Chat(
        id: 61, projectId: 1, title: "Mac: TaskPane with criteria checklist",
        body: "Show every acceptance criterion, live workers, changes and checks in the task side bar.",
        source: .chat, status: .running, kind: .task, createdAt: now.addingTimeInterval(-2700), updatedAt: now
    )

    static let criteria = [
        RunCriterion(criterion: "The side bar shows every acceptance criterion with its status", status: .pass, evidence: "TaskPaneContent renders CriteriaSection first; see ChatSideBarTaskPane.swift:60."),
        RunCriterion(criterion: "Clicking a criterion reveals its evidence", status: .pass, evidence: "CriterionRow toggles an expanded evidence block; covered by the render-view fixture."),
        RunCriterion(criterion: "Changes list files with +/− counts and each opens its diff", status: .fail, evidence: "Clicking a file opens the Changes tab but doesn’t scroll to the file yet."),
        RunCriterion(criterion: "Screenshots open full size", status: .notVerified, evidence: "No display on the build host, so the click couldn’t be exercised."),
        RunCriterion(criterion: "Light and dark screenshots are attached", status: .pending, evidence: nil),
    ]

    static let worker = WorkerLine(
        id: 9, name: "Builder 136", model: "Sonnet 5.5", command: "Bash xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO",
        startedAt: now.addingTimeInterval(-754), costUSD: 2.31, state: .working
    )

    static let pins = [
        Pin(id: 1, runId: 1, agentId: 9, file: "Saturn/Views/MainWindow/Sidebar/ChatSideBarTaskModel.swift", startLine: 14, endLine: 18, title: "Command sends both runId and runID", tags: [], explanation: "", createdAt: now, updatedAt: now),
        Pin(id: 2, runId: 1, agentId: 9, file: "Saturn/Views/MainWindow/Sidebar/ChatSideBarTaskPane.swift", startLine: 22, endLine: 22, title: "Reload key reads every worker", tags: [], explanation: "", createdAt: now, updatedAt: now),
    ]

    static let screenshots: [Evidence] = (1...3).map { index in
        let url = FileManager.default.temporaryDirectory.appending(path: "render-view-task-shot-\(index).png")
        let image = NSImage(size: NSSize(width: 192, height: 128), flipped: false) { rect in
            [NSColor.systemTeal, .systemIndigo, .systemOrange][index - 1].setFill()
            rect.fill()
            return true
        }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
        return Evidence(id: Int64(index), runId: 1, agentId: 9, kind: .screenshot, title: "Task pane \(index)", file: url.path, createdAt: now)
    }

    static var checks: ChatChecks {
        let step = RunStep(id: 1, runId: 1, stepId: "checks", status: .succeeded, startedAt: now)
        return ChatChecks.make(run: nil, steps: [step], hasWorkers: true)
    }

    static let data = TaskPaneData(
        criteria: criteria, workers: [worker], hasPlanned: true,
        changes: [
            FileChange(path: "Saturn/Views/MainWindow/Sidebar/ChatSideBarTaskPane.swift", added: 74, deleted: 312),
            FileChange(path: "Saturn/Views/MainWindow/Sidebar/ChatSideBarTaskSections.swift", added: 288, deleted: 0),
            FileChange(path: "tools/render-view/Sources/Tool/Fixtures.swift", added: 96, deleted: 2),
        ],
        openPins: pins, checks: checks, screenshots: screenshots
    )

    static let empty = TaskPaneData(checks: ChatChecks.make(run: nil, steps: [], hasWorkers: false))

    static func pane(data: TaskPaneData, openCriterion: Int?, waitingOn: [String] = []) -> some View {
        ProjectPaneFixtures.injected(
            TaskPaneContent(
                project: project, chat: chat, stage: waitingOn.isEmpty ? .building : .idle, waitingOn: waitingOn, owner: "Builder", hasRun: data.hasPlanned, data: data,
                openChanges: {}, openRun: nil,
                expandedCriteria: openCriterion.map { [criteria[$0].id] } ?? []
            )
            .background(Tokens.side)
        )
    }
}

@MainActor
enum RoadmapFixtures {
    static let builder = SpecWorker(role: "builder", name: "Builder", model: "claude-sonnet-5-5")
    static let checker = SpecWorker(role: "checker", name: "Checker", model: "claude-opus-5-5")

    static let tasks = [
        SpecDraftTask(key: "schema", title: "Add the refunds table", brief: "Migration and record type for refunds.", dependsOn: [], workers: [builder]),
        SpecDraftTask(key: "api", title: "Ship the API", brief: "POST /refunds with validation and tests.", dependsOn: ["schema"], workers: [builder, checker]),
        SpecDraftTask(key: "docs", title: "Document refunds", brief: "Add the refunds page to the docs site.", dependsOn: [], workers: [builder]),
    ]

    static var liveTasks: [SpecDraftTask] {
        var schema = tasks[0]
        schema.taskId = 101
        schema.status = .done
        schema.stage = "Merged"
        var api = tasks[1]
        api.taskId = 102
        api.status = .running
        api.stage = "Building"
        var docs = tasks[2]
        docs.taskId = 103
        docs.status = .waitingOnYou
        docs.stage = "Needs your call"
        return [schema, api, docs]
    }

    static var waitingRows: some View {
        var waiting = MergeQueueFixtures.summary(41, "Ship the API", stage: .idle, minutesAgo: 1)
        var several = MergeQueueFixtures.summary(42, "Refund emails", stage: .idle, minutesAgo: 1)
        waiting.waitingOn = ["Add the refunds table"]
        several.waitingOn = ["Add the refunds table", "Ship the API"]
        return VStack(alignment: .leading, spacing: 1) {
            TaskChatRowLabel(summary: waiting, crew: nil)
            TaskChatRowLabel(summary: several, crew: nil)
        }
        .padding(8)
    }

    static let prompt = DependentsPrompt(
        daemon: MergeQueueFixtures.daemon,
        chat: Chat(id: 41, projectId: 1, title: "Add the refunds table", body: "", source: .chat, status: .running, kind: .task, createdAt: .now, updatedAt: .now),
        action: .close(.dropped, MergeQueueFixtures.saturn),
        dependents: [DependentTask(id: 42, title: "Ship the API"), DependentTask(id: 43, title: "Refund emails")]
    )
}

@MainActor
enum CommanderFixtures {
    static let saturn = MergeQueueFixtures.saturn
    static let api = MergeQueueFixtures.api

    static let summaries = [
        MergeQueueFixtures.summary(21, "Rename the agent tiers", stage: .needsYou, minutesAgo: 31),
        MergeQueueFixtures.summary(22, "Provider-aware model picker", stage: .building, minutesAgo: 3),
        MergeQueueFixtures.summary(23, "Spend notices only in task chats", stage: .readyToMerge, minutesAgo: 20),
        MergeQueueFixtures.summary(24, "Machine health list in the sidebar", stage: .queuedToMerge, minutesAgo: 9, queue: (.conflict, 1)),
        MergeQueueFixtures.summary(25, "Usage page copy", stage: .finished, minutesAgo: 120),
    ]

    static let generalSummaries = summaries + [
        MergeQueueFixtures.summary(31, "Healthz endpoint", project: api, stage: .building, minutesAgo: 5),
        MergeQueueFixtures.summary(32, "Add refunds", project: api, stage: .needsYou, minutesAgo: 14),
    ]

    static let queue = [
        MergeQueueEntry(id: 1, projectId: 1, taskId: 24, runId: 24, ownerChatId: 1, title: "Machine health list in the sidebar", state: .conflict, position: 1, conflictFiles: ["src/cart.ts", "src/refund.ts"]),
        MergeQueueEntry(id: 2, projectId: 1, taskId: 23, runId: 23, ownerChatId: 1, title: "Spend notices only in task chats", state: .queued, position: 2),
        MergeQueueEntry(id: 3, projectId: 1, taskId: 26, runId: 26, ownerChatId: 1, title: "Fix VAT", state: .held, position: 3, holdUntilTaskId: 24, holdUntilTitle: "Machine health list in the sidebar"),
    ]

    static let origin = CommanderOriginState(status: OriginStatus(
        branch: "main", upstream: "origin/main", ahead: 3, behind: 1,
        recent: [
            OriginCommit(sha: "ee77230a1", subject: "Merge daemon version and update daemon", date: .now),
            OriginCommit(sha: "5c69662b2", subject: "Update spec: Daemon version", date: .now),
            OriginCommit(sha: "e7cab02c3", subject: "Show daemon version and update available", date: .now),
            OriginCommit(sha: "ab4d298d4", subject: "Hash-based SSH upgrade", date: .now),
            OriginCommit(sha: "7356ff6e5", subject: "Wrap machine page facts", date: .now),
        ],
        checkedAt: .now
    ))

    static let limits = CommanderLimits(bars: [
        LimitBar(title: "Claude 5-hour", percent: 42, caption: "resets 4:10 PM"),
        LimitBar(title: "Claude weekly", percent: 86, caption: "resets Fri 9:00 AM"),
    ])

    static let runningAndFinished = [
        MergeQueueFixtures.summary(22, "Provider-aware model picker", stage: .building, minutesAgo: 3),
        MergeQueueFixtures.summary(25, "Usage page copy", stage: .finished, minutesAgo: 120),
        MergeQueueFixtures.summary(26, "Fix VAT", stage: .finished, minutesAgo: 300),
    ]

    static let onlyFinished = Array(runningAndFinished.suffix(2))

    static func tasksOnly(_ rows: [ChatSummary]) -> some View {
        ProjectPaneFixtures.injected(
            ScrollView {
                TasksSection(
                    groups: CommanderTasks.groups(rows, showsProject: false),
                    emptyMessage: CommanderTasks.emptyMessage(rows),
                    open: { _ in }
                )
                .padding(16)
            }
            .background(Tokens.side)
        )
    }

    static func pane(isGeneral: Bool) -> some View {
        let rows = isGeneral ? generalSummaries : summaries
        let steps: [Int64: String] = [22: "Checker 28 · Ran tests", 31: "Builder 4 · Edited 3 files"]
        let groups = CommanderTasks.groups(rows, showsProject: isGeneral) { $0.chat.id.flatMap { steps[$0] } }
        return ProjectPaneFixtures.injected(
            CommanderContent(
                groups: groups,
                queue: isGeneral ? nil : queue,
                origin: isGeneral ? nil : origin,
                spend: CommanderSpend(today: 3.42, week: isGeneral ? 61.9 : 24.15),
                limits: limits,
                runProject: isGeneral ? nil : saturn
            )
            .background(Tokens.side)
        )
    }
}

@MainActor
enum RunCardFixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static var crowd: [AppInstance] {
        [dashboard(.running), api(.running), storybook(.starting)] + ["marketing-site", "admin-console", "worker"].map {
            instance($0, command: "npm run dev", branch: "main", state: .running, port: 3000, framework: "Next", memory: 96, up: 60, log: "ready")
        }
    }

    static func card(_ instances: [AppInstance], host: String? = nil, isFolded: Bool = false) -> some View {
        RunCard(
            instances: instances,
            host: host,
            actions: RunCardActions(),
            now: now,
            isFolded: isFolded,
            snapshots: [:],
            knownPorts: ["api": 8000]
        )
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.window)
    }

    static func dashboard(_ state: AppInstanceState) -> AppInstance {
        instance("dashboard", command: "pnpm dev", branch: "main", state: state, port: 5173, framework: "Vite", memory: 128, up: 240, log: state == .stopped ? "Server closed" : "VITE v6.0.3  ready in 412 ms")
    }

    static func api(_ state: AppInstanceState) -> AppInstance {
        let log = switch state {
        case .starting: "python manage.py migrate · 0042_refund_reasons"
        case .failed: "ModuleNotFoundError: No module named 'stripe'"
        default: "Starting development server at http://127.0.0.1:8000/"
        }
        return instance("api", command: "python manage.py runserver", branch: "refunds-v2", state: state, port: 8000, framework: "Django", memory: 212, up: state == .starting ? 18 : 60, log: log)
    }

    static func storybook(_ state: AppInstanceState) -> AppInstance {
        instance("storybook", command: "pnpm storybook", branch: "main", state: state, port: 6006, framework: "Storybook", memory: 310, up: 720, log: state == .starting ? "Building preview · 61%" : "Storybook 8.4 started · 42 stories")
    }

    private static func instance(
        _ name: String, command: String, branch: String, state: AppInstanceState, port: Int, framework: String, memory: Int64, up: TimeInterval, log: String
    ) -> AppInstance {
        let isLive = state == .running
        let logAge: TimeInterval = switch state {
        case .starting: 1
        case .running: up
        case .stopped, .failed: 120
        }
        return AppInstance(
            projectId: 1,
            name: name,
            command: command,
            directory: "/Users/me/\(name)",
            branch: branch,
            state: state,
            ports: isLive ? [port] : [],
            startedAt: now.addingTimeInterval(-up),
            exitCode: state == .failed ? 1 : nil,
            error: state == .failed ? "Exited with code 1." : nil,
            framework: framework,
            memoryBytes: isLive ? memory * 1_048_576 : nil,
            lastLog: AppLogLine(date: now.addingTimeInterval(-logAge), text: log, isError: state == .failed)
        )
    }
}

enum BackgroundJobFixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static let three = [
        LiveBackgroundJob(id: "b1", kind: .shell, title: "Dev server", command: "npm run dev -- --port 5173", startedAt: now.addingTimeInterval(-754)),
        LiveBackgroundJob(id: "b2", kind: .monitor, title: "Watch CI run", command: "gh run watch 8841 --exit-status", startedAt: now.addingTimeInterval(-95)),
        LiveBackgroundJob(id: "b3", kind: .agent, title: "Explore the auth module", command: nil, startedAt: now.addingTimeInterval(-3_900)),
    ]
}

enum OrbitFixtures {
    static let failedReport = OrbitReport(checks: [
        OrbitCheck(kind: .staleSocket, status: .fixed, detail: "Removed the socket left by an Orbit that had stopped, and started it again."),
        OrbitCheck(kind: .hung, status: .ok, detail: "Orbit isn’t running yet."),
        OrbitCheck(kind: .outdatedBuild, status: .ok, detail: "Orbit will start on this app’s build."),
        OrbitCheck(kind: .launchAgent, status: .needsUser, detail: OrbitDoctor.loginItemsGuidance),
        OrbitCheck(kind: .lockedDatabase, status: .failed, detail: "Couldn’t stop the Orbit (pid 8123) holding saturn.sqlite: Orbit (pid 8123) kept running after it was asked to stop."),
        OrbitCheck(kind: .crashLoop, status: .needsUser, detail: "Orbit exited 3 times in the last 3 minutes, so Saturn stopped restarting it.\nsaturnd: fatal: database is locked"),
    ])

    static let repairedReport = OrbitReport(checks: [
        OrbitCheck(kind: .staleSocket, status: .fixed, detail: "Removed the socket left by an Orbit that had stopped, and started it again."),
        OrbitCheck(kind: .lockedDatabase, status: .fixed, detail: "Stopped another Orbit (pid 8123) that held saturn.sqlite."),
        OrbitCheck(kind: .launchAgent, status: .fixed, detail: "Registered Orbit’s login item again."),
    ])
}

@MainActor
enum EnvironmentVariablesFixtures {
    static let populated: [EnvVariable] = [
        EnvVariable(name: "DATABASE_URL", hasValue: true, reason: "Postgres connection for the integration tests"),
        EnvVariable(name: "STRIPE_API_KEY", hasValue: true, reason: "Sandbox key for checkout tests"),
        EnvVariable(name: "SENTRY_DSN", hasValue: true),
        EnvVariable(name: "OPENAI_API_KEY", hasValue: false, requested: true, requestedBy: "Pilot", reason: "Needed to run the embeddings backfill script"),
    ]

    static func view(rows: [EnvVariable]) -> some View {
        let values = Dictionary(uniqueKeysWithValues: rows.filter(\.hasValue).map { ($0.name, "value-of-\($0.name.lowercased())") })
        let model = EnvironmentVariablesModel(
            projectId: 1, store: InMemoryProjectEnvironmentStore([1: values]), list: { rows }, touch: { _ in },
            rows: EnvVariableRow.merge(rows, values: values)
        )
        return EnvironmentVariablesView(projectName: "Saturn", model: model, onClose: {})
            .background(Theme.windowBackground)
    }
}
