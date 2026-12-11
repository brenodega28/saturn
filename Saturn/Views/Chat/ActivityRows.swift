import SaturnCore
import SaturnUI
import SwiftUI

struct ActivityLineRow: View {
    let line: TaskActivityLine
    var appearance: RoleAppearance = .claude
    var initiallyExpanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AgentAvatar(size: 16, appearance: appearance).shadow(radius: 0)
                Text(line.agentName)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            .accessibilityElement(children: .combine)
            ForEach(line.actions, id: \.key) { action in
                ActivityActionRow(
                    action: action, tools: line.tools(for: action), isRunning: line.isRunning,
                    startsExpanded: initiallyExpanded.contains(action.key)
                )
            }
            if line.liveLabel != nil {
                ActivityLiveRow(line: line)
            }
        }
    }
}

extension TaskActivityLine {
    var liveLabel: String? {
        guard isRunning else { return nil }
        guard let tool = tools.last(where: { !$0.isFinished }) else { return "Working…" }
        let target = tool.target.trimmingCharacters(in: .whitespacesAndNewlines)
        return target.isEmpty ? tool.name : target
    }
}

struct ActivityLiveRow: View {
    let line: TaskActivityLine

    var body: some View {
        if let label = line.liveLabel {
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                    .frame(width: 26, height: 14, alignment: .leading)
                Text(label)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Running \(label)")
        }
    }
}

struct ActivityActionRow: View {
    let action: ActivityAction
    let tools: [ActivityToolCall]
    var isRunning = false
    @State private var isExpanded: Bool

    init(action: ActivityAction, tools: [ActivityToolCall], isRunning: Bool = false, startsExpanded: Bool = false) {
        self.action = action
        self.tools = tools
        self.isRunning = isRunning
        _isExpanded = State(initialValue: startsExpanded)
    }

    private var failureCount: Int { tools.filter(\.isError).count }
    private var isWorking: Bool { isRunning && tools.contains { !$0.isFinished } }

    private var stateText: String {
        if failureCount > 0 { return "\(failureCount) failed" }
        return isWorking ? "working" : "done"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    status.frame(width: 26, height: 14, alignment: .leading)
                    Text(action.label)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.primaryText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(action.label)
            .accessibilityValue("\(stateText), \(isExpanded ? "expanded" : "collapsed")")
            .accessibilityAddTraits(.isButton)
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tools) { ActivityToolRow(tool: $0) }
                }
                .padding(.leading, 21)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if failureCount > 0 {
            HStack(spacing: 2) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .heavy))
                Text("\(failureCount)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Theme.danger)
        } else if isWorking {
            ProgressView().controlSize(.mini)
        } else {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.successText)
        }
    }
}

private struct ActivityToolRow: View {
    let tool: ActivityToolCall

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: tool.isError ? "xmark" : "circle.fill")
                .font(.system(size: tool.isError ? 9 : 4, weight: .bold))
                .foregroundStyle(tool.isError ? Theme.danger : Theme.tertiaryText)
                .frame(width: 10)
                .accessibilityLabel(tool.isError ? "Failed" : "")
            Text(tool.target.isEmpty ? tool.name : tool.target)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(3)
                .truncationMode(.tail)
                .textSelection(.enabled)
        }
    }
}
