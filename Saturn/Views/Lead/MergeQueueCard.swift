import SaturnCore
import SaturnUI
import SwiftUI

struct MergeQueueCard: View {
    let entries: [MergeQueueEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Merge queue").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text)
                Text("\(entries.count)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
            }
            ForEach(entries) { entry in
                MergeQueueRow(entry: entry)
            }
            if let conflict = entries.first(where: { !$0.currentConflict.isEmpty }) {
                Text("\(Text("Conflict").foregroundStyle(Tokens.stuck)) in \(Text(conflict.currentConflict.joined(separator: ", ")).font(.system(size: 11.5, design: .monospaced)))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text2)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .frame(maxWidth: Tokens.Size.transcript, alignment: .leading)
        .background(Tokens.raised, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Merge queue")
    }
}

private struct MergeQueueRow: View {
    let entry: MergeQueueEntry

    var body: some View {
        HStack(spacing: 8) {
            Text("\(entry.position)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Tokens.text3)
                .frame(width: 14, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.system(size: 12.5)).foregroundStyle(Tokens.text).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(Tokens.text2).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            MergeQueueChip(state: entry.state)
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

private struct MergeQueueChip: View {
    let state: MergeQueueState

    var body: some View {
        Text(state.chip)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(background, in: .capsule)
    }

    private var color: Color {
        switch state {
        case .queued: Tokens.idle
        case .merging: Tokens.build
        case .conflict, .failed: Tokens.stuck
        case .resolving: Tokens.need
        case .held: Tokens.review
        case .merged: Tokens.done
        }
    }

    private var background: Color {
        switch state {
        case .queued: Tokens.hair
        case .merging: Tokens.buildBackground
        case .conflict, .failed: Tokens.stuckBackground
        case .resolving: Tokens.needBackground
        case .held: Tokens.reviewBackground
        case .merged: Tokens.doneBackground
        }
    }
}
