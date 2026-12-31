import SaturnCore
import CoreGraphics
import Foundation

enum ExplorerPageState: Equatable {
    case empty
    case generating(LiveExplorerRun)
    case failed(String)
    case outOfDate
    case ready

    static func resolve(snapshot: ExplorerSnapshotInfo?, run: LiveExplorerRun?) -> ExplorerPageState {
        if let run {
            if let error = run.error { return .failed(error) }
            return .generating(run)
        }
        guard let snapshot, snapshot.commit != nil, !snapshot.items.isEmpty else { return .empty }
        return snapshot.outOfDate ? .outOfDate : .ready
    }
}

struct ExplorerPart: Hashable, Identifiable {
    var name: String
    var kindLabel: String
    var id: String { name }
    var letter: String { String(name.prefix(1)).uppercased() }
}

struct ExplorerFilter: Equatable {
    var query = ""
    var hiddenKinds: Set<String> = []
    var collapsedGroups: Set<String> = []

    func matches(_ item: ExplorerItemInfo) -> Bool {
        guard !hiddenKinds.contains(item.kind) else { return false }
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return true }
        return [item.name, item.sub, item.path, item.kindLabel]
            .compactMap { $0?.lowercased() }
            .contains { $0.contains(needle) }
    }
}

struct ExplorerKindCount: Hashable, Identifiable {
    var kind: String
    var label: String
    var tone: ExplorerTone
    var count: Int
    var id: String { kind }
}

struct ExplorerNode: Identifiable, Equatable {
    var id: String
    var level: ExplorerLevel
    var frame: CGRect
    var order: Int
}

struct ExplorerEdge: Identifiable, Equatable {
    var from: String
    var to: String
    var isExternal: Bool
    var groupID: String?
    var id: String { "\(from)>\(to)" }
}

struct ExplorerLayout: Equatable {
    var nodes: [ExplorerNode]
    var edges: [ExplorerEdge]
    var size: CGSize

    static let rootX: CGFloat = 24
    static let groupX: CGFloat = 236
    static let leafX: CGFloat = 470
    static let externalX: CGFloat = 724
    static let rootWidth: CGFloat = 180
    static let groupWidth: CGFloat = 176
    static let leafWidth: CGFloat = 196
    static let externalWidth: CGFloat = 186
    static let slot: CGFloat = 34
    static let top: CGFloat = 62
    static let groupGap: CGFloat = 14
    static let externalSpacing: CGFloat = 86

    func node(_ id: String) -> ExplorerNode? { nodes.first { $0.id == id } }
}

struct ExplorerTree {
    let items: [ExplorerItemInfo]
    private let byID: [String: ExplorerItemInfo]

    init(snapshot: ExplorerSnapshotInfo) {
        items = snapshot.items
        byID = Dictionary(snapshot.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func item(_ id: String) -> ExplorerItemInfo? { byID[id] }

    var parts: [ExplorerPart] {
        var seen = Set<String>()
        var result: [ExplorerPart] = []
        for item in items where item.level != .external && seen.insert(item.part).inserted {
            let root = items.first { $0.part == item.part && $0.level == .root }
            result.append(ExplorerPart(name: item.part, kindLabel: root?.kindLabel ?? item.kindLabel))
        }
        return result
    }

    func items(in part: String, level: ExplorerLevel) -> [ExplorerItemInfo] {
        items.filter { $0.part == part && $0.level == level }
    }

    func root(of part: String) -> ExplorerItemInfo? { items(in: part, level: .root).first }

    func groups(in part: String) -> [ExplorerItemInfo] { items(in: part, level: .group) }

    func children(of groupID: String) -> [ExplorerItemInfo] {
        items.filter { $0.parentId == groupID && $0.level == .item }
    }

    func siblings(of item: ExplorerItemInfo) -> [ExplorerItemInfo] {
        items.filter { $0.parentId == item.parentId && $0.level == item.level && $0.part == item.part }
    }

    func group(of item: ExplorerItemInfo) -> ExplorerItemInfo? {
        switch item.level {
        case .group: item
        case .item: item.parentId.flatMap(self.item)
        case .root, .external: nil
        }
    }

    func externals(of item: ExplorerItemInfo) -> [ExplorerItemInfo] {
        item.links.compactMap { self.item($0.to) }.filter { $0.level == .external }
    }

    func groupExternals(_ group: ExplorerItemInfo) -> [ExplorerItemInfo] {
        var seen = Set<String>()
        let direct = externals(of: group)
        let fromChildren = children(of: group.id).flatMap(externals)
        return (direct + fromChildren).filter { seen.insert($0.id).inserted }
    }

    func kindCounts(in part: String, filter: ExplorerFilter) -> [ExplorerKindCount] {
        var counts: [String: ExplorerKindCount] = [:]
        var order: [String] = []
        for item in items(in: part, level: .item) {
            var probe = ExplorerFilter()
            probe.query = filter.query
            guard probe.matches(item) else { continue }
            if var existing = counts[item.kind] {
                existing.count += 1
                counts[item.kind] = existing
            } else {
                order.append(item.kind)
                counts[item.kind] = ExplorerKindCount(kind: item.kind, label: item.kindLabel, tone: item.tone, count: 1)
            }
        }
        return order.compactMap { counts[$0] }
    }

    func visibleItems(in part: String, filter: ExplorerFilter) -> [ExplorerItemInfo] {
        items(in: part, level: .item).filter(filter.matches)
    }

    func searchResults(in part: String, filter: ExplorerFilter) -> [ExplorerItemInfo] {
        let needle = filter.query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        return items.filter { $0.part == part && $0.level != .root && filter.matches($0) }
    }

    func layout(part: String, filter: ExplorerFilter) -> ExplorerLayout {
        typealias L = ExplorerLayout
        guard let root = root(of: part) else { return ExplorerLayout(nodes: [], edges: [], size: .zero) }
        let searching = !filter.query.trimmingCharacters(in: .whitespaces).isEmpty
        var nodes: [ExplorerNode] = []
        var edges: [ExplorerEdge] = []
        var visibleLeaves: [ExplorerItemInfo] = []
        var cursor = L.top
        var groupCenters: [CGFloat] = []

        for group in groups(in: part) {
            let leaves = children(of: group.id).filter(filter.matches)
            if searching && leaves.isEmpty && !filter.matches(group) { continue }
            let collapsed = filter.collapsedGroups.contains(group.id) && !searching
            if collapsed || leaves.isEmpty {
                let center = cursor + L.slot / 2
                nodes.append(ExplorerNode(id: group.id, level: .group, frame: CGRect(x: L.groupX, y: center - 20, width: L.groupWidth, height: 40), order: nodes.count))
                groupCenters.append(center)
                edges.append(ExplorerEdge(from: root.id, to: group.id, isExternal: false, groupID: group.id))
                cursor += L.slot + L.groupGap
                continue
            }
            let first = cursor + L.slot / 2
            for (index, leaf) in leaves.enumerated() {
                let center = cursor + CGFloat(index) * L.slot + L.slot / 2
                nodes.append(ExplorerNode(id: leaf.id, level: .item, frame: CGRect(x: L.leafX, y: center - 13, width: L.leafWidth, height: 26), order: nodes.count))
                edges.append(ExplorerEdge(from: group.id, to: leaf.id, isExternal: false, groupID: group.id))
                visibleLeaves.append(leaf)
            }
            let last = cursor + CGFloat(leaves.count - 1) * L.slot + L.slot / 2
            let center = (first + last) / 2
            nodes.append(ExplorerNode(id: group.id, level: .group, frame: CGRect(x: L.groupX, y: center - 20, width: L.groupWidth, height: 40), order: nodes.count))
            groupCenters.append(center)
            edges.append(ExplorerEdge(from: root.id, to: group.id, isExternal: false, groupID: group.id))
            cursor += CGFloat(leaves.count) * L.slot + L.groupGap
        }

        let rootCenter = groupCenters.isEmpty ? L.top + 28 : (groupCenters.first! + groupCenters.last!) / 2
        nodes.append(ExplorerNode(id: root.id, level: .root, frame: CGRect(x: L.rootX, y: rootCenter - 28, width: L.rootWidth, height: 56), order: nodes.count))

        var externalIDs: [String] = []
        for leaf in visibleLeaves {
            for external in externals(of: leaf) {
                if !externalIDs.contains(external.id) { externalIDs.append(external.id) }
                edges.append(ExplorerEdge(from: leaf.id, to: external.id, isExternal: true, groupID: leaf.parentId))
            }
        }
        let span = CGFloat(max(externalIDs.count - 1, 0)) * L.externalSpacing
        let midpoint = (L.top + max(cursor - L.groupGap, L.top)) / 2
        let firstExternal = midpoint - span / 2
        for (index, id) in externalIDs.enumerated() {
            let center = firstExternal + CGFloat(index) * L.externalSpacing
            nodes.append(ExplorerNode(id: id, level: .external, frame: CGRect(x: L.externalX, y: center - 24, width: L.externalWidth, height: 48), order: nodes.count))
        }

        let width = L.externalX + L.externalWidth + 24
        let bottom = nodes.map(\.frame.maxY).max() ?? 0
        return ExplorerLayout(nodes: nodes, edges: edges, size: CGSize(width: width, height: bottom + 40))
    }
}

enum ExplorerZoom {
    static let range: ClosedRange<CGFloat> = 0.4...1.6
    static let step: CGFloat = 0.1

    static func clamp(_ value: CGFloat) -> CGFloat { min(max(value, range.lowerBound), range.upperBound) }
    static func zoomIn(_ value: CGFloat) -> CGFloat { clamp((value + step).rounded(toPlaces: 2)) }
    static func zoomOut(_ value: CGFloat) -> CGFloat { clamp((value - step).rounded(toPlaces: 2)) }

    static func fit(content: CGSize, in viewport: CGSize) -> CGFloat {
        guard content.width > 0, content.height > 0 else { return 1 }
        return clamp(min(viewport.width / content.width, viewport.height / content.height, 1))
    }

    static func percent(_ value: CGFloat) -> String { "\(Int((value * 100).rounded()))%" }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = CGFloat(pow(10.0, Double(places)))
        return (self * factor).rounded() / factor
    }
}

enum ExplorerAskCommander {
    static func prefill(for item: ExplorerItemInfo) -> String {
        "About \(item.kindLabel) \(item.name) (\(item.path ?? item.name)): "
    }
}

extension ExplorerItemInfo: @retroactive Identifiable {}

extension ExplorerPage.Section: @retroactive Identifiable {}

extension ExplorerItemWork: @retroactive Identifiable {
    public var id: Int64 { taskId }
}

extension ExplorerItemInfo {
    var latestWork: ExplorerItemWork? { work.max { $0.at < $1.at } }

    var changeLabel: String? {
        guard let latest = latestWork else { return nil }
        return "\(latest.change == .new ? "New" : "Changed") in Task \(latest.taskId)"
    }
}

extension LiveExplorerRun {
    var progressLabel: String { "\(done) of \(total)" }
}

typealias ExplorerPhase = LiveExplorerRun.Phase

extension ExplorerPhase {
    var title: String {
        switch self {
        case .mapping: "Mapping the code"
        case .writing: "Writing pages"
        case .saving: "Saving"
        }
    }
}

enum ExplorerNotesBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case listItem(key: String?, text: String)
    case code(String)

    static func parse(_ markdown: String) -> [ExplorerNotesBlock] {
        var blocks: [ExplorerNotesBlock] = []
        var codeLines: [String]?
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph = []
        }

        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = codeLines {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    codeLines = nil
                } else {
                    flushParagraph()
                    codeLines = []
                }
                continue
            }
            if codeLines != nil {
                codeLines?.append(raw)
                continue
            }
            if line.isEmpty {
                flushParagraph()
            } else if line.hasPrefix("#") {
                flushParagraph()
                blocks.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flushParagraph()
                blocks.append(listItem(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        if let lines = codeLines { blocks.append(.code(lines.joined(separator: "\n"))) }
        flushParagraph()
        return blocks
    }

    private static func listItem(_ text: String) -> ExplorerNotesBlock {
        guard text.hasPrefix("`"), let close = text.dropFirst().firstIndex(of: "`") else {
            return .listItem(key: nil, text: text)
        }
        let key = String(text[text.index(after: text.startIndex)..<close])
        let rest = text[text.index(after: close)...].trimmingCharacters(in: CharacterSet(charactersIn: " -–—:"))
        return .listItem(key: key, text: rest)
    }
}
