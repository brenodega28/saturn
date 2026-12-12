import SaturnCore
import SaturnUI
import SwiftUI

enum ChatLogFilter: String, CaseIterable {
    case all
    case owner
    case workers
    case tools

    func title(owner: String) -> String {
        switch self {
        case .all: "All"
        case .owner: owner
        case .workers: "Crew"
        case .tools: "Tools"
        }
    }

    func matches(_ entry: ChatLogEntry) -> Bool {
        switch self {
        case .all: true
        case .owner: entry.kind == .owner
        case .workers: entry.kind == .worker
        case .tools: entry.kind == .tool
        }
    }
}

struct LogPane: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    let entries: [ChatLogEntry]
    @State private var filter = ChatLogFilter.all

    var body: some View {
        let shown = entries.filter(filter.matches)
        VStack(spacing: 0) {
            LogFilterBar(filter: $filter, owner: workspace.ownerName(of: chat, in: project))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        ChatLogRow(entry: entry, project: project, hasRail: index < shown.count - 1)
                    }
                    if shown.isEmpty {
                        Text("Nothing logged for this filter yet.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Tokens.text2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    }
                }
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 18, trailing: 16))
            }
            .scrollIndicators(.never)
            .accessibilityLabel("Chat progress")
            LogMeter(chat: chat, entries: shown.count, workers: workspace.chatWorkers(chat, in: project).count)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Log")
    }
}

struct LogFilterBar: View {
    @Binding var filter: ChatLogFilter
    let owner: String
    @State private var isPulsing = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ChatLogFilter.allCases, id: \.self) { option in
                let isOn = filter == option
                Button { filter = option } label: {
                    Text(option.title(owner: owner))
                        .font(.system(size: 12))
                        .foregroundStyle(isOn ? Tokens.accent : Tokens.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(isOn ? Tokens.selection : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(isOn ? Tokens.accent.opacity(0.34) : Tokens.hair))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show \(option.title(owner: owner).lowercased()) entries")
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Circle()
                    .fill(Tokens.done)
                    .frame(width: 6, height: 6)
                    .opacity(isPulsing ? 1 : 0.35)
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: isPulsing)
                    .onAppear { isPulsing = true }
                Text("Live")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Tokens.text2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Updates live")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }
}

struct LogMeter: View {
    let chat: Chat
    let entries: Int
    let workers: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(spacing: 14) {
                metric(ElapsedTime.label(since: chat.createdAt, now: context.date), "elapsed")
                metric("\(entries)", entries == 1 ? "entry" : "entries")
                if workers > 0 { metric("\(workers)", workers == 1 ? "worker" : "workers") }
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .hairlineAbove()
        .accessibilityElement(children: .combine)
    }

    private func metric(_ value: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(value).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text)
            Text(title)
        }
    }
}

struct ChatLogRow: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let entry: ChatLogEntry
    let project: Project
    let hasRail: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            avatar.frame(width: 23, height: 23).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(entry.who).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text).lineLimit(1)
                    Text(entry.tag)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(entry.tone.color)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .frame(height: 17)
                        .background(entry.tone.background, in: .rect(cornerRadius: 5, style: .continuous))
                    Spacer(minLength: 4)
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(Tokens.mono(11))
                        .foregroundStyle(Tokens.text3)
                }
                Text(entry.text)
                    .font(.system(size: 12.5))
                    .lineSpacing(2)
                    .foregroundStyle(Tokens.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let detail = entry.detail {
                    Text(detail)
                        .font(Tokens.mono(11))
                        .lineSpacing(2)
                        .foregroundStyle(entry.tone == .stuck ? Tokens.stuck : Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(EdgeInsets(top: 6, leading: 9, bottom: 6, trailing: 9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Tokens.code, in: .rect(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Tokens.hair))
                }
            }
        }
        .padding(.bottom, 14)
        .background(alignment: .topLeading) {
            if hasRail {
                Rectangle().fill(Tokens.hair2).frame(width: 1).frame(maxHeight: .infinity).padding(EdgeInsets(top: 26, leading: 11, bottom: 0, trailing: 0))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var avatar: some View {
        if entry.kind == .tool {
            Image(systemName: entry.isCheck ? "checkmark.seal" : "wrench.and.screwdriver")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(entry.tone.color)
                .frame(width: 23, height: 23)
                .background(entry.tone.background, in: .rect(cornerRadius: 7, style: .continuous))
        } else {
            AgentAvatar(size: 23, appearance: RoleAppearance(role: entry.agent.flatMap { workspace.role(for: $0, in: project) } ?? workspace.ownerRole(in: project)))
        }
    }
}
