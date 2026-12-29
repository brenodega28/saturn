import SaturnCore
import SaturnUI
import SwiftUI

enum ExplorerArrowSide {
    case leading
    case trailing
}

struct ExplorerNotesPopup: View {
    static let width: CGFloat = 340

    let item: ExplorerItemInfo
    let arrow: ExplorerArrowSide
    let onClose: () -> Void
    let onOpenFullPage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Tokens.hair)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ExplorerNotesBlock.parse(item.notes).enumerated()), id: \.offset) { _, block in
                        ExplorerNotesBlockView(block: block)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(maxHeight: 280)
            Divider().overlay(Tokens.hair)
            footer
        }
        .frame(width: Self.width)
        .background(Tokens.menu, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair2))
        .shadow(color: Tokens.shadow, radius: 18, y: 8)
        .overlay(alignment: arrow == .leading ? .leading : .trailing) {
            ExplorerArrow()
                .fill(Tokens.menu)
                .overlay(ExplorerArrow().stroke(Tokens.hair2))
                .frame(width: 8, height: 14)
                .rotationEffect(arrow == .leading ? .zero : .degrees(180))
                .offset(x: arrow == .leading ? -7 : 7)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            ExplorerKindChip(label: item.kindLabel, tone: item.tone)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                if let path = item.path {
                    Text(path)
                        .font(Tokens.mono(10.5))
                        .foregroundStyle(Tokens.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close notes")
        }
        .padding(12)
    }

    private var footer: some View {
        HStack {
            Text(provenance)
                .font(.system(size: 11))
                .foregroundStyle(Tokens.text3)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Open full page", action: onOpenFullPage)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Tokens.link)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var provenance: String {
        let source = item.latestWork.map { "Task \($0.taskId)" } ?? "Explorer"
        return "\(source) · \(item.updatedAt.formatted(.relative(presentation: .named)))"
    }
}

private struct ExplorerArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

struct ExplorerNotesBlockView: View {
    let block: ExplorerNotesBlock

    var body: some View {
        switch block {
        case .heading(let text):
            Text(text)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Tokens.text)
                .padding(.top, 2)
        case .paragraph(let text):
            Text(markdown(text))
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let key, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(Tokens.text3).frame(width: 3, height: 3).offset(y: -2)
                if let key {
                    Text(key)
                        .font(Tokens.mono(11.5, weight: .medium))
                        .foregroundStyle(Tokens.text)
                }
                Text(markdown(text))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text)
                .font(Tokens.mono(11))
                .foregroundStyle(Tokens.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Tokens.code, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Tokens.hair))
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
