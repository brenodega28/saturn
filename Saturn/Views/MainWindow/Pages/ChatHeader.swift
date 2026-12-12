import SaturnCore
import SaturnUI
import SwiftUI

struct ClosedChatBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let chat: Chat

    var body: some View {
        if chat.isMainChat, chat.isArchived {
            historyBanner
        } else {
            closedBanner
        }
    }

    private var historyBanner: some View {
        HStack(spacing: 12) {
            Text("This Commander chat moved to history on \((chat.closedAt ?? chat.updatedAt).formatted(.dateTime.month(.abbreviated).day())). Its tasks keep running and still report here.")
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let project = workspace.project(withID: chat.projectId) {
                Button("Open current Commander chat") { workspace.openMainChat(in: project) }.buttonStyle(SecondaryPillStyle())
            }
        }
        .padding(12)
        .background(Tokens.fill, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private var closedBanner: some View {
        HStack(spacing: 12) {
            Text("Closed as \(chat.closeReason?.title.lowercased() ?? "closed") on \((chat.closedAt ?? chat.updatedAt).formatted(.dateTime.month(.abbreviated).day())). Reopen it to keep talking.")
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            ActionButton("Reopen", key: ActionKey.reopen(chat)) { workspace.reopenChat(chat) }.buttonStyle(SecondaryPillStyle())
        }
        .padding(12)
        .background(Tokens.fill, in: .rect(cornerRadius: 12, style: .continuous))
    }
}
