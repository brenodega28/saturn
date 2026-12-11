import SaturnCore
import SaturnUI
import SwiftUI

struct ProjectMerge: Equatable {
    var queued: [ChatSummary] = []
    var ready: [ChatSummary] = []

    var isEmpty: Bool { queued.isEmpty && ready.isEmpty }

    static func split(_ open: [ChatSummary], key: (ChatSummary) -> String) -> (byProject: [String: ProjectMerge], rest: [ChatSummary]) {
        let groups = ChatGroup.groupedTasks(open, chat: \.chat, stage: \.stage, lastActivity: \.lastActivity, queueEntry: \.queueEntry)
        let queued = groups[.mergeQueue] ?? []
        let ready = groups[.readyToMerge] ?? []
        var byProject: [String: ProjectMerge] = [:]
        for summary in queued { byProject[key(summary), default: ProjectMerge()].queued.append(summary) }
        for summary in ready { byProject[key(summary), default: ProjectMerge()].ready.append(summary) }
        let taken = Set((queued + ready).map(\.id))
        return (byProject, open.filter { !taken.contains($0.id) })
    }

    static func rank(_ base: Int, queuedCount: Int) -> Int {
        queuedCount > 0 ? min(base, 1) : base
    }

    static func sortedByRank<Item>(_ items: [Item], rank: (Item) -> Int) -> [Item] {
        items.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

extension ChatGroup {
    static let sidebarGroups: [ChatGroup] = [.mergeQueue, .readyToMerge, .needsYou, .inProgress, .notStarted]

    var title: String {
        switch self {
        case .mergeQueue: "Merge Queue"
        case .readyToMerge: "Ready to merge"
        case .needsYou: "Needs you"
        case .inProgress: "In progress"
        case .notStarted: "Not started"
        case .finished: "Finished"
        }
    }

    var titleColor: Color {
        switch self {
        case .mergeQueue, .readyToMerge: Tokens.ready
        case .needsYou: Tokens.need
        case .inProgress, .notStarted, .finished: Tokens.text2
        }
    }

    var collapsedKey: String { "sidebar.group.\(rawValue)" }
}

extension MergeQueueState {
    var color: Color {
        switch self {
        case .conflict, .failed: Tokens.stuck
        case .resolving: Tokens.need
        case .held, .removed: Tokens.text2
        case .queued, .merging, .merged: Tokens.ready
        }
    }
}

struct GroupHeader: View {
    let title: String
    var color: Color = Tokens.text2
    let count: Int
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .heavy))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(title).foregroundStyle(color)
                Text("\(count)").font(Tokens.mono(12))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Tokens.text2)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
    }
}

struct MergeSubGroup<Row: View>: View {
    let title: String
    let summaries: [ChatSummary]
    @ViewBuilder let row: (ChatSummary) -> Row

    var body: some View {
        if !summaries.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title).foregroundStyle(Tokens.ready)
                    Text("\(summaries.count)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .padding(EdgeInsets(top: 4, leading: 8, bottom: 2, trailing: 8))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title), \(summaries.count)")
                .accessibilityAddTraits(.isHeader)
                ForEach(summaries) { row($0) }
            }
        }
    }
}

struct ProjectMergeGroups<Row: View>: View {
    let merge: ProjectMerge
    @ViewBuilder let row: (ChatSummary) -> Row

    var body: some View {
        MergeSubGroup(title: "Merge queue", summaries: merge.queued, row: row)
        MergeSubGroup(title: "Ready to merge", summaries: merge.ready, row: row)
    }
}

struct MergeBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.merge").font(.system(size: 10, weight: .semibold))
                Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Tokens.ready)
            .padding(.horizontal, 6)
            .frame(minHeight: 18)
            .background(Tokens.ready.opacity(0.16), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) \(count == 1 ? "task" : "tasks") in the merge queue")
        }
    }
}

struct StatusGroup: View {
    let group: ChatGroup
    let summaries: [ChatSummary]
    @AppStorage private var isCollapsed: Bool

    init(group: ChatGroup, summaries: [ChatSummary]) {
        self.group = group
        self.summaries = summaries
        _isCollapsed = AppStorage(wrappedValue: false, group.collapsedKey, store: AppDefaults.store)
    }

    var body: some View {
        if !summaries.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                GroupHeader(title: group.title, color: group.titleColor, count: summaries.count, isOpen: !isCollapsed) { isCollapsed.toggle() }
                if !isCollapsed {
                    ForEach(summaries) { summary in TaskChatRow(summary: summary).inWorkspace(summary.daemon) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(group.title)
        }
    }
}

struct FinishedHistory: View {
    let finished: [ChatSummary]
    let closed: [ChatSummary]
    @State private var isOpen = false

    var body: some View {
        if !finished.isEmpty || !closed.isEmpty {
            FinishedRow(finished: finished.count, closed: closed.count) { isOpen.toggle() }
                .popover(isPresented: $isOpen, arrowEdge: .trailing) {
                    FinishedHistoryPanel(finished: finished, closed: closed)
                }
        }
    }
}

private struct FinishedHistoryPanel: View {
    static let closedLimit = 24

    let finished: [ChatSummary]
    let closed: [ChatSummary]
    @State private var contentHeight: CGFloat = 200

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if !finished.isEmpty {
                    title("Finished", count: finished.count)
                    ForEach(finished) { summary in TaskChatRow(summary: summary).inWorkspace(summary.daemon) }
                }
                if !closed.isEmpty {
                    title("Closed", count: closed.count).padding(.top, finished.isEmpty ? 0 : 8)
                    ForEach(closed.prefix(Self.closedLimit)) { summary in ClosedChatRow(summary: summary).inWorkspace(summary.daemon) }
                    if closed.count > Self.closedLimit {
                        Text("Older closed chats are in ⌘K search.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Tokens.text3)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                }
            }
            .padding(8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 320, height: min(contentHeight, 480))
        .accessibilityLabel("History")
    }

    private func title(_ text: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(text)
            Text("\(count)").font(Tokens.mono(12)).foregroundStyle(Tokens.text3)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .accessibilityAddTraits(.isHeader)
    }
}

struct StageGlyph: View {
    let stage: ChatStage
    var size: CGFloat = 14

    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 16, y: canvas.height / 16)
            let ring = Path(ellipseIn: CGRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5))
            if let fill { context.fill(ring, with: .color(fill)) }
            context.stroke(ring, with: .color(stage.color), style: StrokeStyle(lineWidth: 1.5, dash: isDashed ? [2.2, 2.2] : []))
            if let pie { context.fill(Self.pie(pie), with: .color(stage.color)) }
            if let mark { context.stroke(mark.path, with: .color(mark.color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)) }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(stage.title)
    }

    private var fill: Color? {
        switch stage {
        case .stuck: Tokens.stuck
        case .finished, .done: Tokens.done
        default: nil
        }
    }

    private var isDashed: Bool { stage == .idle || stage == .dropped }

    private var pie: Double? {
        switch stage {
        case .building: 0.5
        case .inReview: 0.75
        default: nil
        }
    }

    private var mark: (path: Path, color: Color)? {
        switch stage {
        case .readyToMerge: (Self.check, Tokens.ready)
        case .needsYou: (Self.exclamation, Tokens.need)
        case .stuck: (Self.exclamation, Color(hex: 0x1A0806))
        case .finished, .done: (Self.check, Color(hex: 0x04210D))
        default: nil
        }
    }

    private static let exclamation = Path { path in
        path.move(to: CGPoint(x: 8, y: 4.8))
        path.addLine(to: CGPoint(x: 8, y: 8.4))
        path.move(to: CGPoint(x: 8, y: 11))
        path.addLine(to: CGPoint(x: 8.01, y: 11))
    }

    private static let check = Path { path in
        path.move(to: CGPoint(x: 5.3, y: 8.2))
        path.addLine(to: CGPoint(x: 7.2, y: 10.1))
        path.addLine(to: CGPoint(x: 10.8, y: 6.3))
    }

    private static func pie(_ fraction: Double) -> Path {
        Path { path in
            let center = CGPoint(x: 8, y: 8)
            path.move(to: center)
            path.addLine(to: CGPoint(x: 8, y: 4))
            path.addArc(center: center, radius: 4, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            path.closeSubpath()
        }
    }
}
