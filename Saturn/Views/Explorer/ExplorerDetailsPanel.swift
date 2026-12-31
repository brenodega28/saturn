import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerDetailsPanel: View {
    static let width: CGFloat = 310

    let item: ExplorerItemInfo
    let onOpenFile: () -> Void
    let onAskCommander: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Text(item.page.about)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.page.stats.isEmpty { statsGrid }
                    ForEach(item.page.sections.filter { $0.kind == .list || $0.kind == .table }.prefix(1)) { section in
                        keyValueList(section)
                    }
                    if !item.work.isEmpty { recentWork }
                }
                .padding(16)
            }
            Divider().overlay(Tokens.hair)
            HStack(spacing: 8) {
                ExplorerSecondaryButton(title: "Open file", symbol: "doc.text", action: onOpenFile)
                    .disabled(item.path == nil)
                ExplorerPrimaryButton(title: "Ask Commander", symbol: "sparkles", action: onAskCommander)
            }
            .padding(12)
        }
        .frame(width: Self.width)
        .background(Tokens.side)
        .overlay(alignment: .leading) { Divider().overlay(Tokens.hair) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ExplorerKindChip(label: item.kindLabel, tone: item.tone)
                Text(item.kindLabel.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
            }
            Text(item.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tokens.text)
            if let path = item.path {
                Text(item.line.map { "\(path):\($0)" } ?? path)
                    .font(Tokens.mono(10.5))
                    .foregroundStyle(Tokens.text3)
                    .textSelection(.enabled)
            }
        }
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(Array(item.page.stats.prefix(4).enumerated()), id: \.offset) { _, stat in
                VStack(alignment: .leading, spacing: 2) {
                    Text(stat.v)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                    Text(stat.k)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Tokens.text3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Tokens.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func keyValueList(_ section: ExplorerPage.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Tokens.text3)
            ForEach(Array(section.keyValueRows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.key)
                        .font(Tokens.mono(11, weight: .medium))
                        .foregroundStyle(Tokens.text)
                    Spacer(minLength: 4)
                    Text(row.value)
                        .font(Tokens.mono(11))
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(1)
                }
            }
        }
    }

    private var recentWork: some View {
        ExplorerRecentWork(work: item.work)
    }
}

struct ExplorerRecentWork: View {
    let work: [ExplorerItemWork]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RECENT WORK HERE")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Tokens.text3)
            ForEach(work) { entry in
                HStack(spacing: 9) {
                    Image(systemName: "cpu")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .frame(width: 26, height: 26)
                        .background(Tokens.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Tokens.text)
                            .lineLimit(1)
                        Text("\(entry.change.verb) in Task \(entry.taskId) · \(entry.stage)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Tokens.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Circle().fill(entry.status.explorerColor).frame(width: 7, height: 7)
                }
            }
        }
    }
}

struct ExplorerKeyValue: Equatable {
    var key: String
    var value: String
}

extension ExplorerPage.Section {
    var keyValueRows: [ExplorerKeyValue] {
        switch kind {
        case .table:
            (rows ?? []).map { ExplorerKeyValue(key: $0.first ?? "", value: $0.dropFirst().first ?? "") }
        case .list:
            (items ?? []).map { entry in
                let parts = entry.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return ExplorerKeyValue(key: parts.first ?? entry, value: parts.count > 1 ? parts[1] : "")
            }
        case .text, .code:
            []
        }
    }
}
