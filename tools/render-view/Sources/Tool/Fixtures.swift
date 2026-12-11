import SaturnCore
import SaturnUI
import SwiftUI

// To add a fixture, append a ViewFixture: the view's type name, a fixture name, a default size and the view built from sample data.
// App views (Saturn/) and SaturnUI views are both in scope; app views that read AppModel or DaemonWorkspace from the environment need those injected.
@MainActor
enum FixtureCatalog {
    static let all: [ViewFixture] = [
        ViewFixture(view: "EmptyState", name: "default", size: CGSize(width: 520, height: 360)) {
            EmptyState("No tasks yet", message: "Describe what you want built and the Lead plans it.")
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
