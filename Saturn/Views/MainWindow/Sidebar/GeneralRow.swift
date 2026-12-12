import SaturnCore
import SaturnUI
import SwiftUI

struct GeneralRow: View {
    static let title = AgentKind.general.name
    static let subtitle = "All projects"

    @Environment(AppModel.self) private var model

    var body: some View {
        let workspace = model.local
        Group {
            if let project = workspace.globalProject {
                CommanderRow(project: project, title: Self.title, subtitle: Self.subtitle)
            }
        }
        .environment(workspace).actionTracker(workspace)
        .task(id: workspace.isConnected) { await workspace.ensureGeneralChat() }
    }
}
