import SaturnCore
import SaturnUI
import SwiftUI

struct TaskCardRow<Content: View>: View {
    let task: Chat
    let openTask: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.text3)
                    .accessibilityHidden(true)
                Text(task.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text2).lineLimit(1)
                Button("Open task", action: openTask)
                    .buttonStyle(.plain)
                    .foregroundStyle(Tokens.link)
                    .font(.system(size: 12.5))
                    .help("Open the task’s chat")
            }
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("From task \(task.title)")
    }
}
