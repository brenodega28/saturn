import SaturnCore
import SaturnUI
import SwiftUI

struct MajorTaskRowLabel: View {
    let group: MajorTaskGroup

    var body: some View {
        let stage = group.status.map(MajorTaskRollup.stage(of:)) ?? group.major.stage
        HStack(alignment: .top, spacing: 9) {
            StageGlyph(stage: stage).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if group.major.isUnread {
                        Circle().fill(Tokens.accent).frame(width: 7, height: 7).accessibilityLabel("New activity")
                    }
                    TaskChatTitle(summary: group.major).frame(maxWidth: .infinity, alignment: .leading)
                    Text(ChatTime.label(group.major.lastActivity))
                        .font(.system(size: 11))
                        .foregroundStyle(Tokens.text3)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    if let status = group.status {
                        Text(MajorTaskRollup.title(of: status)).fontWeight(.semibold).foregroundStyle(stage.color).fixedSize()
                        Text("·").foregroundStyle(Tokens.text3)
                    }
                    Text(group.progressLabel).lineLimit(1).fixedSize()
                    if let cost = ChatCost.label(group.costUSD) {
                        Text("·").foregroundStyle(Tokens.text3)
                        Text(cost).font(Tokens.mono(11)).fixedSize()
                    }
                    Spacer(minLength: 4)
                }
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text2)
            }
        }
        .padding(EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8))
    }
}

struct MajorTaskNest<Row: View>: View {
    let group: MajorTaskGroup
    let isSelected: Bool
    @Binding var isOpen: Bool
    let open: () -> Void
    @ViewBuilder let row: (ChatSummary) -> Row
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: open) {
                    MajorTaskRowLabel(group: group).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.major.chat.title), \(group.status.map(MajorTaskRollup.title(of:)) ?? group.major.statusTitle), \(group.progressLabel)\(ChatCost.label(group.costUSD).map { ", \($0) spent" } ?? "")")
                .accessibilityHint("Opens the major task’s Pilot chat")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                Button { withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() } } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Tokens.text3)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 24, height: 30)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .help(isOpen ? "Collapse tasks" : "Expand tasks")
                .accessibilityLabel(isOpen ? "Collapse \(group.major.chat.title)" : "Expand \(group.major.chat.title)")
            }
            .background(isSelected ? Tokens.selection : isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
            .onHover { isHovered = $0 }
            if isOpen {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(group.tasks) { row($0) }
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Tokens.hair2).frame(width: 1) }
                .padding(.leading, 14)
            }
        }
    }
}

struct MajorTaskRow: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let group: MajorTaskGroup
    @AppStorage private var isOpen: Bool

    init(group: MajorTaskGroup) {
        self.group = group
        _isOpen = AppStorage(wrappedValue: true, "sidebar.majorTaskOpen.\(group.id)", store: AppDefaults.store)
    }

    var body: some View {
        let isSelected = group.major.chat.id.map { model.activePage?.kind.shows(chat: $0, on: group.major.daemon) == true } ?? false
        MajorTaskNest(group: group, isSelected: isSelected, isOpen: $isOpen, open: { workspace.openChat(group.major.chat) }) { TaskChatRow(summary: $0) }
            .contextMenu { ChatRowMenu(chat: group.major.chat, rename: {}) }
    }
}
