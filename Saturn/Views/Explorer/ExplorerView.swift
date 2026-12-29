import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerActions {
    var generate: () -> Void = {}
    var cancel: () -> Void = {}
    var openFile: (ExplorerItemInfo) -> Void = { _ in }
    var askCommander: (ExplorerItemInfo) -> Void = { _ in }
}

struct ExplorerUIState: Equatable {
    var part: String?
    var filter = ExplorerFilter()
    var selectedID: String?
    var popupID: String?
    var fullPageID: String?
    var zoom: CGFloat = 1
}

struct ExplorerView: View {
    let snapshot: ExplorerSnapshotInfo?
    let run: LiveExplorerRun?
    let actions: ExplorerActions
    let animatesEntrance: Bool

    @State private var ui: ExplorerUIState

    init(snapshot: ExplorerSnapshotInfo?, run: LiveExplorerRun?, actions: ExplorerActions = ExplorerActions(), initial: ExplorerUIState = ExplorerUIState(), animatesEntrance: Bool = true) {
        self.snapshot = snapshot
        self.run = run
        self.actions = actions
        self.animatesEntrance = animatesEntrance
        _ui = State(initialValue: initial)
    }

    private var state: ExplorerPageState { .resolve(snapshot: snapshot, run: run) }

    var body: some View {
        VStack(spacing: 0) {
            switch state {
            case .empty:
                ExplorerEmptyState(onGenerate: actions.generate)
            case .generating(let run):
                ExplorerGeneratingState(run: run, onCancel: actions.cancel)
            case .failed(let message):
                ExplorerFailedState(message: message, onRetry: actions.generate)
            case .outOfDate:
                ExplorerOutOfDateBanner(onGenerate: actions.generate)
                explorer
            case .ready:
                explorer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.window)
    }

    @ViewBuilder
    private var explorer: some View {
        if let snapshot {
            let tree = ExplorerTree(snapshot: snapshot)
            if let item = ui.fullPageID.flatMap(tree.item) {
                ExplorerFullPage(
                    tree: tree,
                    item: item,
                    onBack: { ui.fullPageID = nil },
                    onSelect: { ui.fullPageID = $0 },
                    onOpenFile: { actions.openFile(item) },
                    onAskCommander: { actions.askCommander(item) }
                )
            } else {
                graphPage(tree: tree)
            }
        }
    }

    private func graphPage(tree: ExplorerTree) -> some View {
        let parts = tree.parts
        let part = ui.part.flatMap { name in parts.first { $0.name == name }?.name } ?? parts.first?.name ?? ""
        let layout = tree.layout(part: part, filter: ui.filter)
        let selected = ui.selectedID.flatMap(tree.item)
        return VStack(spacing: 0) {
            topBar(parts: parts, part: part)
            Divider().overlay(Tokens.hair)
            HStack(spacing: 0) {
                graphArea(tree: tree, part: part, layout: layout)
                if let selected {
                    ExplorerDetailsPanel(
                        item: selected,
                        onOpenFile: { actions.openFile(selected) },
                        onAskCommander: { actions.askCommander(selected) }
                    )
                }
            }
        }
    }

    private func topBar(parts: [ExplorerPart], part: String) -> some View {
        HStack(spacing: 8) {
            ForEach(parts) { entry in
                ExplorerPartTab(part: entry, selected: entry.name == part) {
                    ui.part = entry.name
                    ui.selectedID = nil
                    ui.popupID = nil
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Tokens.text3)
                TextField("Find a route, model, task…", text: $ui.filter.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 10)
            .frame(width: 240, height: 28)
            .background(Tokens.fill, in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func graphArea(tree: ExplorerTree, part: String, layout: ExplorerLayout) -> some View {
        let counts = tree.kindCounts(in: part, filter: ui.filter)
        return GeometryReader { proxy in
            ZStack {
                ExplorerGraphView(
                    tree: tree,
                    layout: layout,
                    selectedID: ui.selectedID,
                    zoom: ui.zoom,
                    animatesEntrance: animatesEntrance,
                    popupItem: ui.popupID.flatMap(tree.item),
                    onSelect: select,
                    onToggleGroup: toggle,
                    onClosePopup: { ui.popupID = nil },
                    onOpenFullPage: { ui.fullPageID = $0.id }
                )
                .id(part)
                VStack {
                    HStack {
                        ExplorerKindFilters(counts: counts, hidden: ui.filter.hiddenKinds, onToggle: toggleKind)
                        Spacer()
                    }
                    Spacer()
                    HStack(alignment: .bottom) {
                        ExplorerZoomControl(
                            zoom: ui.zoom,
                            onOut: { ui.zoom = ExplorerZoom.zoomOut(ui.zoom) },
                            onIn: { ui.zoom = ExplorerZoom.zoomIn(ui.zoom) },
                            onFit: { ui.zoom = ExplorerZoom.fit(content: layout.size, in: proxy.size) }
                        )
                        Spacer()
                        ExplorerLegend(counts: counts)
                    }
                }
                .padding(14)
            }
        }
    }

    private func select(_ id: String) {
        ui.selectedID = id
        ui.popupID = id
    }

    private func toggle(_ groupID: String) {
        if ui.filter.collapsedGroups.contains(groupID) {
            ui.filter.collapsedGroups.remove(groupID)
        } else {
            ui.filter.collapsedGroups.insert(groupID)
        }
    }

    private func toggleKind(_ kind: String) {
        if ui.filter.hiddenKinds.contains(kind) {
            ui.filter.hiddenKinds.remove(kind)
        } else {
            ui.filter.hiddenKinds.insert(kind)
        }
    }
}

struct ExplorerPartTab: View {
    let part: ExplorerPart
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                ExplorerPartTile(letter: part.letter, size: 20)
                Text(part.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                Text(part.kindLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text3)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(selected ? Tokens.tabOn : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Tokens.hair2 : Tokens.hair))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ExplorerKindFilters: View {
    let counts: [ExplorerKindCount]
    let hidden: Set<String>
    let onToggle: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(counts) { entry in
                let isOff = hidden.contains(entry.kind)
                Button { onToggle(entry.kind) } label: {
                    HStack(spacing: 5) {
                        Text(entry.label)
                        Text("\(entry.count)").foregroundStyle(Tokens.text3)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isOff ? Tokens.text3 : entry.tone.foreground)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(isOff ? Tokens.fill : entry.tone.background, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ExplorerZoomControl: View {
    let zoom: CGFloat
    let onOut: () -> Void
    let onIn: () -> Void
    let onFit: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            control("minus", "Zoom out", onOut)
            Text(ExplorerZoom.percent(zoom))
                .font(Tokens.mono(11))
                .foregroundStyle(Tokens.text2)
                .frame(width: 42)
            control("plus", "Zoom in", onIn)
            Divider().frame(height: 14).overlay(Tokens.hair)
            control("arrow.up.left.and.down.right.magnifyingglass", "Fit to window", onFit)
        }
        .padding(3)
        .background(Tokens.menu, in: Capsule())
        .overlay(Capsule().strokeBorder(Tokens.hair2))
    }

    private func control(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ExplorerLegend: View {
    let counts: [ExplorerKindCount]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(counts.prefix(3)) { entry in
                HStack(spacing: 5) {
                    Circle().fill(entry.tone.foreground).frame(width: 7, height: 7)
                    Text(entry.label)
                }
            }
            HStack(spacing: 5) {
                Circle().fill(Tokens.review).frame(width: 7, height: 7)
                Text("Changed")
            }
            HStack(spacing: 5) {
                Capsule().stroke(Tokens.text3, style: StrokeStyle(lineWidth: 1.2, dash: [2, 3])).frame(width: 16, height: 2)
                Text("calls")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Tokens.menu, in: Capsule())
        .overlay(Capsule().strokeBorder(Tokens.hair2))
    }
}
