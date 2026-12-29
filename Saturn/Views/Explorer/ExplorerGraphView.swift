import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerGraphView: View {
    static let staggerDelay = 0.045

    let tree: ExplorerTree
    let layout: ExplorerLayout
    let selectedID: String?
    let zoom: CGFloat
    let animatesEntrance: Bool
    let popupItem: ExplorerItemInfo?
    let onSelect: (String) -> Void
    let onToggleGroup: (String) -> Void
    let onClosePopup: () -> Void
    let onOpenFullPage: (ExplorerItemInfo) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    private var selectedGroupID: String? {
        guard let selectedID, let item = tree.item(selectedID) else { return nil }
        return tree.group(of: item)?.id
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                scaledContent
                    .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
                    .scaleEffect(zoom, anchor: .topLeading)
                    .frame(width: layout.size.width * zoom, height: layout.size.height * zoom, alignment: .topLeading)
                popup
            }
            .frame(minWidth: layout.size.width * zoom + ExplorerNotesPopup.width, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .onAppear { entered = true }
    }

    private var scaledContent: some View {
        ZStack(alignment: .topLeading) {
            ExplorerEdgeLayer(layout: layout, selectedGroupID: selectedGroupID, animated: !reduceMotion)
            ForEach(layout.nodes) { node in
                if let item = tree.item(node.id) {
                    nodeView(item, node: node)
                        .frame(width: node.frame.width, height: node.frame.height)
                        .position(x: node.frame.midX, y: node.frame.midY)
                        .opacity(opacity(for: item))
                        .scaleEffect(isShown ? 1 : 0.92)
                        .animation(entrance(order: node.order), value: entered)
                        .onTapGesture { onSelect(item.id) }
                }
            }
        }
    }

    private var isShown: Bool { !animatesEntrance || reduceMotion || entered }

    private func entrance(order: Int) -> Animation? {
        guard animatesEntrance, !reduceMotion else { return nil }
        return .easeOut(duration: 0.28).delay(Double(order) * Self.staggerDelay)
    }

    private func opacity(for item: ExplorerItemInfo) -> Double {
        guard isShown else { return 0 }
        guard selectedGroupID != nil, item.level == .group || item.level == .item else { return 1 }
        let inFocus = tree.group(of: item)?.id == selectedGroupID
        return inFocus ? 1 : (item.level == .group ? 0.6 : 0.55)
    }

    @ViewBuilder
    private func nodeView(_ item: ExplorerItemInfo, node: ExplorerNode) -> some View {
        switch item.level {
        case .root:
            ExplorerRootNode(item: item, partCount: tree.groups(in: item.part).count)
        case .group:
            ExplorerGroupNode(
                item: item,
                childCount: tree.children(of: item.id).count,
                changed: tree.children(of: item.id).contains { $0.latestWork != nil },
                selected: item.id == selectedID,
                collapsed: tree.children(of: item.id).isEmpty ? false : layout.node(tree.children(of: item.id)[0].id) == nil,
                onToggle: { onToggleGroup(item.id) }
            )
        case .item:
            ExplorerLeafNode(item: item, selected: item.id == selectedID)
        case .external:
            ExplorerExternalNode(item: item, selected: item.id == selectedID)
        }
    }

    @ViewBuilder
    private var popup: some View {
        if let popupItem, let node = layout.node(popupItem.id) {
            let onRight = popupItem.level == .root || popupItem.level == .group
            let frame = node.frame
            let x = onRight ? frame.maxX * zoom + 16 : frame.minX * zoom - 16 - ExplorerNotesPopup.width
            ExplorerNotesPopup(
                item: popupItem,
                arrow: onRight ? .leading : .trailing,
                onClose: onClosePopup,
                onOpenFullPage: { onOpenFullPage(popupItem) }
            )
            .offset(x: max(x, 8), y: max(frame.midY * zoom - 40, 8))
        }
    }
}

struct ExplorerEdgeLayer: View {
    let layout: ExplorerLayout
    let selectedGroupID: String?
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !animated)) { timeline in
            let time = animated ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, _ in
                for edge in layout.edges {
                    draw(edge, time: time, in: &context)
                }
                if animated, let selectedGroupID {
                    drawPulses(group: selectedGroupID, time: time, in: &context)
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .allowsHitTesting(false)
    }

    private func curve(_ edge: ExplorerEdge) -> (CGPoint, CGPoint, CGPoint, CGPoint)? {
        guard let from = layout.node(edge.from)?.frame, let to = layout.node(edge.to)?.frame else { return nil }
        let start = CGPoint(x: from.maxX, y: from.midY)
        let end = CGPoint(x: to.minX, y: to.midY)
        let mid = (start.x + end.x) / 2
        return (start, CGPoint(x: mid, y: start.y), CGPoint(x: mid, y: end.y), end)
    }

    private func draw(_ edge: ExplorerEdge, time: TimeInterval, in context: inout GraphicsContext) {
        guard let (start, control1, control2, end) = curve(edge) else { return }
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        let highlighted = selectedGroupID != nil && edge.groupID == selectedGroupID
        let color = highlighted ? Tokens.accent : Tokens.hair2
        let dash: [CGFloat] = edge.isExternal ? [2, 5] : [4, 6]
        let period: Double = edge.isExternal ? 2 : (highlighted ? 1.4 : 1.6)
        let phase = CGFloat(time.truncatingRemainder(dividingBy: period) / period) * dash.reduce(0, +)
        let style = StrokeStyle(lineWidth: highlighted ? 1.6 : 1.2, lineCap: .round, dash: dash, dashPhase: -phase)
        context.stroke(path, with: .color(selectedGroupID != nil && !highlighted ? color.opacity(0.5) : color), style: style)
    }

    private func drawPulses(group: String, time: TimeInterval, in context: inout GraphicsContext) {
        let edges = layout.edges.filter { $0.isExternal && $0.groupID == group }
        for (index, edge) in edges.enumerated() {
            guard let (p0, p1, p2, p3) = curve(edge) else { continue }
            let t = CGFloat(((time / 2.4) + Double(index) * 0.23).truncatingRemainder(dividingBy: 1))
            let u = 1 - t
            let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
            let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
            context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(Tokens.accent))
        }
    }
}

struct ExplorerRootNode: View {
    let item: ExplorerItemInfo
    let partCount: Int

    var body: some View {
        HStack(spacing: 10) {
            ExplorerPartTile(letter: String(item.name.prefix(1)).uppercased(), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                Text(item.sub ?? item.kindLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Tokens.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .background(Tokens.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair2))
    }
}

struct ExplorerGroupNode: View {
    let item: ExplorerItemInfo
    let childCount: Int
    let changed: Bool
    let selected: Bool
    let collapsed: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(item.name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Tokens.text)
                .lineLimit(1)
            if changed {
                Circle().fill(Tokens.review).frame(width: 6, height: 6)
            }
            Spacer(minLength: 0)
            Text("\(childCount)")
                .font(Tokens.mono(10.5))
                .foregroundStyle(Tokens.text3)
            Button(action: onToggle) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Tokens.text3)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Expand \(item.name)" : "Collapse \(item.name)")
        }
        .padding(.horizontal, 12)
        .background(selected ? Tokens.selection : Tokens.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Tokens.accent : Tokens.hair2))
    }
}

struct ExplorerLeafNode: View {
    let item: ExplorerItemInfo
    let selected: Bool

    var body: some View {
        HStack(spacing: 7) {
            ExplorerKindChip(label: item.kindLabel, tone: item.tone)
            Text(item.name)
                .font(Tokens.mono(11, weight: .medium))
                .foregroundStyle(Tokens.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let change = item.latestWork?.change {
                ExplorerChangeDot(change: change)
            }
        }
        .padding(.horizontal, 8)
        .background(selected ? Tokens.selection : Tokens.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? Tokens.accent : Tokens.hair))
    }
}

struct ExplorerExternalNode: View {
    let item: ExplorerItemInfo
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Tokens.text)
            if let sub = item.sub {
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Tokens.text3)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .background(selected ? Tokens.selection : Tokens.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Tokens.accent : Tokens.hair2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }
}

struct ExplorerPartTile: View {
    let letter: String
    let size: CGFloat

    var body: some View {
        Text(letter)
            .font(.system(size: size * 0.48, weight: .bold))
            .foregroundStyle(Tokens.primaryForeground)
            .frame(width: size, height: size)
            .background(Tokens.accent.gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}
