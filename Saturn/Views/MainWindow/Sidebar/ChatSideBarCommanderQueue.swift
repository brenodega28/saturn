import SaturnCore
import SaturnUI
import SwiftUI

enum QueueOrderCommands {
    struct Reorder: DaemonCommand {
        static let name = "mergeQueue.reorder"
        var projectId: Int64
        var taskIds: [Int64]
    }
}

struct QueueActions {
    var remove: (MergeQueueEntry) -> Void = { _ in }
    var reorder: ([Int64]) -> Void = { _ in }
}

struct QueueSection: View {
    let entries: [MergeQueueEntry]
    let actions: QueueActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Merge queue") {
                Text("\(entries.count)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
            }
            if entries.isEmpty {
                Text("Nothing is waiting to merge.").font(.system(size: 12)).foregroundStyle(Tokens.text3)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        QueueRow(entry: entry, ids: ids, actions: actions)
                    }
                }
                .padding(.vertical, 4)
                .sideCard()
            }
        }
    }

    private var ids: [Int64] { entries.map(\.taskId) }
}

private struct QueueRow: View {
    let entry: MergeQueueEntry
    let ids: [Int64]
    let actions: QueueActions
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("\(entry.position)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3).frame(width: 14, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.system(size: 12.5)).foregroundStyle(Tokens.text).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Tokens.text2).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text(entry.state.chip)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(entry.state.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(entry.state.color.opacity(0.14), in: Capsule())
                mover
                if entry.state.isRemovable { removeButton }
            }
            if !entry.currentConflict.isEmpty {
                Text("\(Text("Conflict").foregroundStyle(Tokens.stuck)) in \(Text(entry.currentConflict.joined(separator: ", ")).font(Tokens.mono(11)))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text2)
                    .lineLimit(2)
                    .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .draggable(String(entry.taskId))
        .dropDestination(for: String.self) { items, _ in
            guard let moved = items.first.flatMap(Int64.init), let target = ids.firstIndex(of: entry.taskId) else { return false }
            actions.reorder(CommanderQueue.reordered(ids, moving: moved, to: target))
            return true
        }
        .accessibilityElement(children: .contain)
    }

    private var mover: some View {
        VStack(spacing: 0) {
            moveButton("chevron.up", label: "Move \(entry.title) up", offset: -1, isEnabled: ids.first != entry.taskId)
            moveButton("chevron.down", label: "Move \(entry.title) down", offset: 1, isEnabled: ids.last != entry.taskId)
        }
    }

    private func moveButton(_ symbol: String, label: String, offset: Int, isEnabled: Bool) -> some View {
        Button { actions.reorder(CommanderQueue.shifted(ids, moving: entry.taskId, by: offset)) } label: {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).frame(width: 16, height: 9)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? Tokens.text2 : Tokens.text3.opacity(0.4))
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private var removeButton: some View {
        ActionButton(key: ActionKey.removeFromQueue(entry), role: .destructive) {
            isConfirming = true
        } label: {
            Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Tokens.text3)
        .frame(width: 18, height: 18)
        .contentShape(.rect)
        .help("Remove from queue")
        .accessibilityLabel("Remove \(entry.title) from queue")
        .confirmationDialog("Remove “\(entry.title)” from the merge queue?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Remove from Queue", role: .destructive) { actions.remove(entry) }
            Button("Keep in Queue", role: .cancel) {}
        } message: {
            Text("Its run is cancelled and its worktrees are cleaned up. The delivery branch is kept.")
        }
    }

    private var detail: String? {
        switch entry.state {
        case .held: entry.holdUntilTitle.map { "after \($0)" }
        case .failed: entry.error
        default: nil
        }
    }
}
