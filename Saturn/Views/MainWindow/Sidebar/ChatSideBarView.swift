import SaturnCore
import SaturnUI
import SwiftUI

struct ChatSideBar: View {
    static let width = Tokens.Size.sidebar

    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let chat: Chat
    @State private var logSeenAt: [Int64: Date] = [:]

    var body: some View {
        @Bindable var pages = model.pages
        let tab = pages.sideBarTab
        let summary = workspace.summary(of: chat)
        let stage = summary?.stage ?? .idle
        let log: [ChatLogEntry] = tab == .log ? workspace.chatLog(for: chat, in: project) : []
        let latestLogDate = tab == .log ? log.first?.date : summary?.lastActivity
        VStack(spacing: 0) {
            SideBarHeader(selection: $pages.sideBarTab, news: news(stage: stage, latestLogDate: latestLogDate)) { pages.isSideBarOpen = false }
            switch tab {
            case .task:
                if chat.isTask { TaskPane(project: project, chat: chat, stage: stage, waitingOn: summary?.waitingOn ?? []) } else { CommanderPane(project: project, chat: chat) }
            case .project: ProjectPane(project: project)
            case .log: LogPane(project: project, chat: chat, entries: log)
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.side)
        .overlay(alignment: .leading) { Rectangle().fill(Tokens.hair).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chat side bar")
        .onChange(of: tab, initial: true) { markLogSeen(force: tab == .log) }
        .onChange(of: chat.id) { markLogSeen(force: tab == .log) }
        .onChange(of: latestLogDate) { if tab == .log { markLogSeen(force: true) } }
    }

    private func news(stage: ChatStage, latestLogDate: Date?) -> [SideBarTab: Color] {
        var news: [SideBarTab: Color] = [:]
        if [.readyToMerge, .needsYou, .stuck, .inReview].contains(stage) { news[.task] = stage.color }
        if let id = chat.id, let seen = logSeenAt[id], let latest = latestLogDate, latest > seen { news[.log] = Tokens.accent }
        return news
    }

    private func markLogSeen(force: Bool) {
        guard let id = chat.id, force || logSeenAt[id] == nil else { return }
        logSeenAt[id] = .now
    }
}

struct SideBarHeader: View {
    @Binding var selection: SideBarTab
    let news: [SideBarTab: Color]
    let hide: () -> Void
    @State private var isHideHovered = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(SideBarTab.allCases, id: \.self) { tab in
                    segment(tab)
                }
            }
            .padding(3)
            .background(Tokens.fill, in: .rect(cornerRadius: 11, style: .continuous))
            Text(selection.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Tokens.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button(action: hide) {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Tokens.text2)
                    .frame(width: 30, height: 30)
                    .background(isHideHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHideHovered = $0 }
            .help("Hide side bar")
            .accessibilityLabel("Hide side bar")
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }

    private func segment(_ tab: SideBarTab) -> some View {
        let isOn = selection == tab
        let dot = isOn ? nil : news[tab]
        return Button { selection = tab } label: {
            Image(systemName: tab.systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isOn ? Tokens.accent : Tokens.text2)
                .frame(width: 38, height: 30)
                .background(isOn ? Tokens.raised : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    if isOn {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Tokens.accent.opacity(0.34))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let dot {
                        Circle()
                            .fill(dot)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().stroke(Tokens.side, lineWidth: 2))
                            .padding(EdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 7))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tab.title)
        .accessibilityLabel(dot == nil ? tab.title : "\(tab.title), new activity")
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title).accessibilityAddTraits(.isHeader)
            trailing
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Tokens.text2)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct LinkButton: View {
    let title: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Tokens.link)
            .accessibilityLabel(label)
    }
}

struct HoverRow<Content: View>: View {
    var radius: CGFloat = Tokens.Radius.row
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content
                .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: radius, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

extension View {
    func sideCard() -> some View {
        background(Tokens.raised, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair))
    }

    func hairlineAbove(_ isShown: Bool = true) -> some View {
        overlay(alignment: .top) { if isShown { Rectangle().fill(Tokens.hair).frame(height: 1) } }
    }
}

enum ElapsedTime {
    static func label(since start: Date, now: Date = .now) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        let days = minutes / 1440
        let hours = minutes % 1440 / 60
        if days > 0 { return hours > 0 ? "\(days)d \(hours)h" : "\(days)d" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}


struct TopRoundedRectangle: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous).path(in: rect)
    }
}

struct TabOutline: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        path.move(to: CGPoint(x: inset.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: inset.minX, y: inset.minY + radius))
        path.addQuadCurve(to: CGPoint(x: inset.minX + radius, y: inset.minY), control: CGPoint(x: inset.minX, y: inset.minY))
        path.addLine(to: CGPoint(x: inset.maxX - radius, y: inset.minY))
        path.addQuadCurve(to: CGPoint(x: inset.maxX, y: inset.minY + radius), control: CGPoint(x: inset.maxX, y: inset.minY))
        path.addLine(to: CGPoint(x: inset.maxX, y: rect.maxY))
        return path
    }
}
