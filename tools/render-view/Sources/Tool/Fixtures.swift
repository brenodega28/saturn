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
