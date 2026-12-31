import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerFullPage: View {
    let tree: ExplorerTree
    let item: ExplorerItemInfo
    let onBack: () -> Void
    let onSelect: (String) -> Void
    let onOpenFile: () -> Void
    let onAskCommander: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            Divider().overlay(Tokens.hair)
            HStack(spacing: 0) {
                outline
                Divider().overlay(Tokens.hair)
                ScrollView { article.padding(.horizontal, 36).padding(.vertical, 28).frame(maxWidth: .infinity) }
                Divider().overlay(Tokens.hair)
                aside
            }
        }
        .background(Tokens.window)
    }

    private var breadcrumb: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Tokens.text2)
                    .frame(width: 26, height: 26)
                    .background(Tokens.fill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to graph")
            Text(trail)
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text2)
                .lineLimit(1)
            Text("Edited by \(editor)")
                .font(.system(size: 11.5))
                .foregroundStyle(Tokens.text3)
                .lineLimit(1)
            Spacer(minLength: 8)
            ExplorerSecondaryButton(title: "Open file", symbol: "doc.text", action: onOpenFile)
                .disabled(item.path == nil)
            ExplorerPrimaryButton(title: "Ask Commander", symbol: "sparkles", action: onAskCommander)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var trail: String {
        [item.part, tree.group(of: item)?.name, item.level == .item ? item.name : nil]
            .compactMap { $0 }
            .joined(separator: " › ")
    }

    private var editor: String {
        let when = item.updatedAt.formatted(.relative(presentation: .named))
        guard let latest = item.latestWork else { return "Explorer · \(when)" }
        return "Task \(latest.taskId) · \(when)"
    }

    private var outline: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text((tree.group(of: item)?.name ?? item.part).uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                ForEach(tree.siblings(of: item)) { sibling in
                    Button { onSelect(sibling.id) } label: {
                        HStack(spacing: 7) {
                            ExplorerKindChip(label: sibling.kindLabel, tone: sibling.tone)
                            Text(sibling.name)
                                .font(Tokens.mono(11, weight: sibling.id == item.id ? .semibold : .regular))
                                .foregroundStyle(Tokens.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if let change = sibling.latestWork?.change { ExplorerChangeDot(change: change) }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(sibling.id == item.id ? Tokens.selection : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .frame(width: 230)
        .background(Tokens.side)
    }

    private var article: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                ExplorerKindChip(label: item.kindLabel, tone: item.tone)
                if let path = item.path {
                    Text(item.line.map { "\(path):\($0)" } ?? path)
                        .font(Tokens.mono(11))
                        .foregroundStyle(Tokens.text3)
                }
            }
            Text(item.name)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Tokens.text)
            Text(item.page.about)
                .font(.system(size: 14))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
            if let work = item.latestWork { changeCallout(work) }
            ForEach(item.page.sections) { section in
                ExplorerSectionView(section: section)
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func changeCallout(_ work: ExplorerItemWork) -> some View {
        HStack(spacing: 8) {
            ExplorerChangeDot(change: work.change)
            Text("\(work.change.verb) in Task \(work.taskId)")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Tokens.text)
            Text(work.title)
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(work.change == .new ? Tokens.doneBackground : Tokens.reviewBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var aside: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !item.page.sections.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        asideTitle("On this page")
                        ForEach(item.page.sections) { section in
                            Text(section.title)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Tokens.link)
                        }
                    }
                }
                if let stored = item.page.storedIn {
                    VStack(alignment: .leading, spacing: 4) {
                        asideTitle("Stored in")
                        Text(stored.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Tokens.text)
                        Text(stored.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Tokens.text3)
                    }
                }
                if !item.page.usedBy.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        asideTitle("Used by")
                        ForEach(item.page.usedBy, id: \.itemId) { use in
                            Button { onSelect(use.itemId) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(tree.item(use.itemId)?.name ?? use.itemId)
                                        .font(Tokens.mono(11.5, weight: .medium))
                                        .foregroundStyle(Tokens.text)
                                    Text(use.how)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Tokens.text3)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !item.work.isEmpty { ExplorerRecentWork(work: item.work) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 250)
        .background(Tokens.side)
    }

    private func asideTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Tokens.text3)
    }
}

struct ExplorerSectionView: View {
    let section: ExplorerPage.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Tokens.text)
            switch section.kind {
            case .table: table
            case .list: list
            case .text:
                Text(section.text ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
            case .code:
                Text(section.text ?? "")
                    .font(Tokens.mono(11.5))
                    .foregroundStyle(Tokens.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Tokens.code, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Tokens.hair))
            }
        }
    }

    private var table: some View {
        let columns = section.columns ?? []
        let rows = section.rows ?? []
        return VStack(spacing: 0) {
            tableRow(columns, header: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Divider().overlay(Tokens.hair)
                tableRow(row, header: false)
            }
        }
        .background(Tokens.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Tokens.hair))
    }

    private func tableRow(_ cells: [String], header: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .font(header ? .system(size: 10.5, weight: .semibold) : (index == 0 ? Tokens.mono(11.5, weight: .medium) : .system(size: 12.5)))
                    .foregroundStyle(header ? Tokens.text3 : (index == 0 ? Tokens.text : Tokens.text2))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array((section.items ?? []).enumerated()), id: \.offset) { _, entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(Tokens.text3).frame(width: 4, height: 4).offset(y: -2)
                    Text(entry)
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
