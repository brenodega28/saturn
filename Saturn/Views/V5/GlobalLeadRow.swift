import SaturnCore
import SaturnUI
import SwiftUI

struct GlobalLeadRow: View {
    static let title = "Lead"
    static let subtitle = "All projects"

    @Environment(AppModel.self) private var model

    var body: some View {
        let workspace = model.local
        Group {
            if let project = workspace.globalProject {
                PinnedLeadRow(project: project, title: Self.title, subtitle: Self.subtitle)
            }
        }
        .environment(workspace)
        .task(id: workspace.isConnected) { await workspace.ensureGlobalChat() }
    }
}
