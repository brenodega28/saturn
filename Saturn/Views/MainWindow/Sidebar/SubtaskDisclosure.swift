import SaturnCore
import SaturnUI
import SwiftUI

struct SubtaskDisclosure: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let summary: ChatSummary

    var body: some View {
        let workers = workspace.chatWorkers(summary.chat, in: summary.project)
        if !workers.isEmpty, let chatID = summary.chat.id {
            SubtaskList(
                subtasks: workers.map { Subtask(worker: $0) },
                project: summary.project,
                storageKey: Self.storageKey(daemon: summary.daemon, chatID: chatID),
                opensByDefault: SubtaskDefaults.opensByDefault(summary.chat, since: SubtaskDefaults.cutoff())
            )
        }
    }

    static func storageKey(daemon: DaemonID, chatID: Int64) -> String {
        "sidebar.subtasksOpen.\(daemon.uuidString)-\(chatID)"
    }
}

enum SubtaskDefaults {
    static let cutoffKey = "sidebar.subtasksOpenByDefaultSince"

    static func recordCutoff(in store: UserDefaults = AppDefaults.store, now: Date = .now) {
        guard store.object(forKey: cutoffKey) == nil else { return }
        store.set(now.timeIntervalSince1970, forKey: cutoffKey)
    }

    static func cutoff(in store: UserDefaults = AppDefaults.store) -> Date? {
        (store.object(forKey: cutoffKey) as? Double).map(Date.init(timeIntervalSince1970:))
    }

    static func opensByDefault(_ chat: Chat, since cutoff: Date?) -> Bool {
        guard chat.kind == .task, let cutoff else { return false }
        return chat.createdAt >= cutoff
    }
}

struct Subtask {
    let agent: Agent
    let status: SubtaskStatus

    init(worker: ChatWorker) {
        self.init(agent: worker.agent, status: .of(worker.state, isChecker: worker.agent.kind == .checker || worker.agent.readOnly))
    }

    init(agent: Agent, status: SubtaskStatus) {
        self.agent = agent
        self.status = status
    }

    var title: String {
        let line = agent.task.split(whereSeparator: \.isNewline)
            .lazy
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces)) }
            .first { !$0.isEmpty }
        let title = line.map { $0.hasPrefix("Your task:") ? String($0.dropFirst(10)).trimmingCharacters(in: .whitespaces) : $0 }
        return title.flatMap { $0.isEmpty ? nil : $0 } ?? agent.branch ?? agent.name
    }
}

private struct SubtaskList: View {
    let subtasks: [Subtask]
    let project: Project
    @AppStorage private var isOpen: Bool

    init(subtasks: [Subtask], project: Project, storageKey: String, opensByDefault: Bool) {
        self.subtasks = subtasks
        self.project = project
        _isOpen = AppStorage(wrappedValue: opensByDefault, storageKey, store: AppDefaults.store)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SubtaskToggle(subtasks: subtasks, isOpen: $isOpen)
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(subtasks, id: \.agent.id) { SubtaskRow(subtask: $0, project: project) }
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Tokens.hair2).frame(width: 1) }
                .padding(.leading, 36)
            }
        }
        .padding(.bottom, 2)
    }
}

struct SubtaskToggle: View {
    let subtasks: [Subtask]
    @Binding var isOpen: Bool
    @State private var isHovered = false

    var body: some View {
        let label = SubtaskStatus.summary(total: subtasks.count, done: subtasks.filter(\.status.isDone).count)
        Button { withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() } } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.text2)
                    .lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 2) {
                    ForEach(subtasks.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(subtasks[index].status.barColor)
                            .frame(width: 10, height: 4)
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(.leading, 31)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOpen.toggle() }
    }
}

struct SubtaskRow: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let subtask: Subtask
    let project: Project
    @State private var isHovered = false

    var body: some View {
        let role = workspace.role(for: subtask.agent, in: project)
        let roleName = role?.name ?? (subtask.agent.kind ?? .builder).name
        let status = subtask.status
        Button { workspace.openAgentSession(subtask.agent, in: project) } label: {
            HStack(spacing: 7) {
                StageGlyph(stage: status.glyphStage, size: 12)
                AgentAvatar(size: 15, appearance: RoleAppearance(role: role), isFailing: status == .failed)
                Text(subtask.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(status.isDone ? Tokens.text2 : Tokens.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(status.label)
                    .font(.system(size: 11))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Open \(workspace.displayName(of: subtask.agent, in: project))’s session")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(subtask.title), \(status.label), \(roleName)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { workspace.openAgentSession(subtask.agent, in: project) }
    }
}

extension SubtaskStatus {
    var color: Color {
        switch self {
        case .running: Tokens.build
        case .reviewing: Tokens.review
        case .yourCall: Tokens.need
        case .stuck, .failed: Tokens.stuck
        case .done: Tokens.done
        case .queued: Tokens.idle
        case .stopped: Tokens.text3
        }
    }

    var barColor: Color {
        self == .queued ? Tokens.hair2 : color
    }

    var glyphStage: ChatStage {
        switch self {
        case .running: .building
        case .reviewing: .inReview
        case .yourCall: .needsYou
        case .stuck, .failed: .stuck
        case .done: .done
        case .queued: .idle
        case .stopped: .dropped
        }
    }
}
