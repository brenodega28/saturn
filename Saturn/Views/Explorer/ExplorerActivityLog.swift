import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerActivityLog: View {
    let activity: [ExplorerActivity]

    static let height: CGFloat = 160

    var body: some View {
        Group {
            if activity.isEmpty {
                Text("Waiting for the first command…")
                    .font(Tokens.mono(11.5))
                    .foregroundStyle(Tokens.text3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                entries
            }
        }
        .frame(maxWidth: 520)
        .frame(height: Self.height)
        .background(Tokens.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tokens.hair2))
    }

    private var entries: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(activity.enumerated()), id: \.offset) { index, entry in
                        ExplorerActivityRow(activity: entry).id(index)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .defaultScrollAnchor(.bottom)
            .onAppear { proxy.scrollTo(activity.count - 1, anchor: .bottom) }
            .onChange(of: activity) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(activity.count - 1, anchor: .bottom) }
            }
        }
    }
}

struct ExplorerActivityRow: View {
    let activity: ExplorerActivity

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(activity.tool)
                .font(Tokens.mono(10, weight: .semibold))
                .foregroundStyle(Tokens.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Tokens.selection, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .frame(minWidth: 52, alignment: .leading)
            Text(activity.detail)
                .font(Tokens.mono(11.5))
                .foregroundStyle(Tokens.text2)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
