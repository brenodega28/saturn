import SaturnCore
import SaturnUI
import SwiftUI

struct FixRow: View {
    let fix: RepoRatingFix.Summary
    let categoryName: String
    let isPicked: Bool
    let startedChat: Int64?
    let isStarting: Bool
    let toggle: () -> Void
    let start: () -> Void
    let open: (Int64) -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: toggle) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isPicked ? Tokens.accent : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isPicked ? Tokens.accent : Tokens.hair2, lineWidth: 1.5))
                    .overlay {
                        if isPicked {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Tokens.primaryForeground)
                        }
                    }
                    .frame(width: 20, height: 20)
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Include: \(fix.title)")
            .accessibilityValue(isPicked ? "picked" : "not picked")
            .accessibilityAddTraits(.isToggle)
            Text("+\(fix.points)")
                .font(Tokens.mono(12, weight: .semibold))
                .foregroundStyle(Tokens.done)
                .padding(.horizontal, 8)
                .frame(minWidth: 38, minHeight: 24)
                .background(Tokens.doneBackground, in: Capsule())
            VStack(alignment: .leading, spacing: 4) {
                Text(fix.title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if !fix.detail.isEmpty {
                    Text(fix.detail).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    chip(Text(categoryName))
                    if !fix.effort.isEmpty {
                        chip(Text("\(Image(systemName: "clock")) \(fix.effort)"))
                    }
                    if !fix.where.isEmpty {
                        Text(fix.where).font(Tokens.mono(11)).foregroundStyle(Tokens.text3).lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action.padding(.top, 1)
        }
        .padding(10)
        .background(background, in: .rect(cornerRadius: 12, style: .continuous))
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var action: some View {
        if let startedChat {
            Button { open(startedChat) } label: {
                Label("Started", systemImage: "arrow.up.right").labelStyle(TrailingIconLabel())
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Tokens.build)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Tokens.buildBackground, in: Capsule())
            .help("Open the chat that is making this fix")
        } else {
            Button(isStarting ? "Starting…" : "Fix with agent", action: start)
                .buttonStyle(RatingPillStyle(compact: true))
                .disabled(isStarting)
                .help("Start a new chat whose first message is this fix’s prompt")
        }
    }

    private var background: Color {
        if isPicked { return Tokens.accent.opacity(0.05) }
        return isHovered ? Tokens.hover : .clear
    }

    private func chip(_ text: Text) -> some View {
        text.font(.system(size: 11))
            .foregroundStyle(Tokens.text2)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Tokens.fill, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.font(.system(size: 10, weight: .bold))
        }
    }
}
