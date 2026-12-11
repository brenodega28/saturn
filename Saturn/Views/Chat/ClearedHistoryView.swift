import SaturnCore
import SaturnUI
import SwiftUI

struct ClearedHistoryButton: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Label("Cleared history", systemImage: "clock.arrow.circlepath")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Tokens.text2)
        }
        .buttonStyle(.plain)
        .help("Messages from before each /clear")
    }
}

struct ClearedHistorySheet: View {
    @Environment(DaemonWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let chat: Chat
    @State private var sections: [ClearedSection]?
    @State private var error: String?

    var body: some View {
        ClearedHistoryView(sections: sections, ownerName: ownerName, error: error) { dismiss() }
            .frame(width: 640, height: 560)
            .task(id: chat.id) { await load() }
    }

    private var ownerName: String {
        workspace.project(withID: chat.projectId)?.isGlobal == true ? AgentKind.general.name : AgentKind.commander.name
    }

    private func load() async {
        guard let chatID = chat.id else { return }
        do {
            sections = try await workspace.send(ChatCommands.ClearedHistory(chatID: chatID)).sections
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ClearedHistoryView: View {
    let sections: [ClearedSection]?
    let ownerName: String
    var error: String?
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Cleared history").font(.system(size: 15, weight: .semibold)).foregroundStyle(Tokens.text)
                Spacer()
                Button("Done", action: close).buttonStyle(.pill).keyboardShortcut(.cancelAction)
            }
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 20))
            Divider()
            content
        }
        .background(Tokens.window)
    }

    @ViewBuilder
    private var content: some View {
        if let error {
            message(error)
        } else if let sections {
            if sections.isEmpty {
                message("Nothing has been cleared in this chat.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(sections) { section in
                            ClearedSectionView(section: section, ownerName: ownerName)
                        }
                    }
                    .padding(20)
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Tokens.text2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ClearedSectionView: View {
    let section: ClearedSection
    let ownerName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cleared \(section.clearedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tokens.text3)
                .textCase(.uppercase)
            ForEach(section.messages) { message in
                ClearedMessageRow(message: message, ownerName: ownerName)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct ClearedMessageRow: View {
    let message: ChatMessage
    let ownerName: String

    var body: some View {
        switch message.kind {
        case .user:
            RequestBubble(text: message.text, date: message.createdAt, attachments: message.storedAttachments)
        case .agent:
            VStack(alignment: .leading, spacing: 6) {
                Text("\(ownerName) · \(message.createdAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Tokens.text2)
                ChatText(message.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            ChatNote(text: message.text)
        default:
            ChatNote(text: message.title ?? message.kind.rawValue)
        }
    }
}
