import SaturnCore
import SaturnUI
import SwiftUI

struct TasksSection: View {
    let groups: [CommanderTaskGroup]
    var emptyMessage = CommanderTasks.emptyMessage([])
    let open: (ChatSummary) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Tasks")
            if groups.isEmpty {
                Text(emptyMessage).font(.system(size: 12)).foregroundStyle(Tokens.text3)
            }
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.section.title).foregroundStyle(group.section.color)
                        Text("\(group.rows.count)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.bottom, 2)
                    ForEach(group.rows) { row in
                        HoverRow(action: { open(row.summary) }) { TaskRowLabel(row: row) }
                    }
                }
            }
        }
    }
}

private struct TaskRowLabel: View {
    let row: CommanderTaskRow

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            StageGlyph(stage: row.summary.stage).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.summary.chat.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.text).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(ChatTime.label(row.summary.lastActivity)).font(.system(size: 11)).foregroundStyle(Tokens.text3)
                }
                Text(caption).font(.system(size: 11.5)).foregroundStyle(Tokens.text2).lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        let status = row.step ?? row.summary.statusTitle
        return row.projectName.map { "\($0) · \(status)" } ?? status
    }
}
