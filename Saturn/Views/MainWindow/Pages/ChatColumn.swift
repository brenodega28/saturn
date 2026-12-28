import SaturnCore
import SaturnUI
import SwiftUI

struct ChatColumn: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    var draftID: UUID?
    @State private var clearedHistoryChat: Chat?

    var body: some View {
        if workspace.isShowingRequestPage(in: project) {
            ToolScreen(title: "Chats", project: project) {
                RequestListView(project: project)
                    .padding(EdgeInsets(top: 4, leading: 22, bottom: 20, trailing: 20))
            }
        } else {
            chatSession
        }
    }

    private func shows(_ alert: SystemAlert) -> Bool {
        if case .hostDisconnected = alert, workspace.isRemote { return false }
        return alert.affects(project)
    }

    private var chatSession: some View {
        let selected = draftID == nil ? workspace.selectedRequest(in: project) : nil
        let newRequestDelivering = selected == nil ? workspace.sendsDelivering(to: workspace.chatSendTarget(for: nil, draft: draftID, in: project)) : []
        return VStack(spacing: 0) {
            ForEach(model.systemAlerts.filter(shows)) { alert in
                ChatAlertBanner(alert: alert)
                    .frame(maxWidth: Tokens.Size.transcript)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 6)
            }
            if let machine = workspace.awayMachine(of: selected, in: project) {
                CommanderMachineCaption(machineName: machine.name)
                    .frame(maxWidth: Tokens.Size.transcript, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
            }
            if let selected, selected.isMainChat {
                PlanLimitBanner()
                    .frame(maxWidth: Tokens.Size.transcript)
                    .padding(.horizontal, 28)
                    .padding(.top, 8)
            }
            if let selected, selected.isTask {
                HStack {
                    TaskParentLink(chat: selected)
                    Spacer()
                    ProviderBadges(selected.badgeProviders)
                }
                .frame(maxWidth: Tokens.Size.transcript)
                .padding(.horizontal, 28)
                .padding(.top, 8)
            }
            if let selected, selected.canClear, selected.hasClearedHistory {
                HStack {
                    Spacer()
                    ClearedHistoryButton { clearedHistoryChat = selected }
                }
                .frame(maxWidth: Tokens.Size.transcript)
                .padding(.horizontal, 28)
                .padding(.top, 8)
            }
            Group {
                if let selected {
                    RequestChat(task: selected, project: project)
                        .id(selected.id)
                } else if !newRequestDelivering.isEmpty {
                    NewRequestDeliveringSends(delivering: newRequestDelivering)
                } else {
                    NewRequestIntro(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 10) {
                    if model.isAppOutputShown, selected != nil {
                        AppOutputPanel(project: project)
                            .padding(.horizontal, 28)
                    }
                    if selected.map({ $0.isMainChat && $0.isArchived }) != true {
                        ChatComposer(project: project, request: selected, draftID: draftID)
                            .frame(maxWidth: Tokens.Size.transcript)
                            .padding(.horizontal, 28)
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .sheet(item: $clearedHistoryChat) { ClearedHistorySheet(chat: $0) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(selected.map { "Chat: \($0.title)" } ?? draftID.flatMap(workspace.draftStore.newDraft(id:))?.title ?? "New chat")
    }
}
