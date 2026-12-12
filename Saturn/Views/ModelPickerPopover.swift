import SaturnCore
import SaturnUI
import SwiftUI

struct ModelPickerPopover: View {
    @Environment(AppModel.self) private var appModel: AppModel?
    @AppStorage(ModelFavorites.storageKey, store: AppDefaults.store) private var favoritesRaw = "[]"

    let selection: String
    let providers: [ModelProvider]
    let onSelect: (String) -> Void
    let effort: Binding<ChatEffort>?
    let defaultOptionTitle: String?
    let onDismiss: () -> Void

    @State var selectedTab: ModelPickerTab
    @State var searchQuery = ""
    @State var expandedPinned: Set<String>
    @State var highlightedRowID: String?
    @State var hoveredRowID: String?
    @FocusState var isSearchFocused: Bool
    @Namespace var railNamespace

    init(
        selection: String,
        providers: [ModelProvider],
        onSelect: @escaping (String) -> Void,
        effort: Binding<ChatEffort>?,
        defaultOptionTitle: String?,
        onDismiss: @escaping () -> Void
    ) {
        self.selection = selection
        self.providers = providers
        self.onSelect = onSelect
        self.effort = effort
        self.defaultOptionTitle = defaultOptionTitle
        self.onDismiss = onDismiss

        let storedFavorites = ModelFavorites.decode(AppDefaults.store.string(forKey: ModelFavorites.storageKey) ?? "[]")
        _selectedTab = State(initialValue: ModelPickerSearch.initialTab(
            selection: selection,
            providers: providers,
            favorites: storedFavorites
        ))
        let initiallyExpanded: Set<String> = {
            guard let provider = providers.first(where: { $0.pinned.contains(where: { $0.id == selection }) }),
                  !storedFavorites.contains(selection) else { return [] }
            return [provider.id]
        }()
        _expandedPinned = State(initialValue: initiallyExpanded)
    }

    var favorites: Set<String> {
        ModelFavorites.decode(favoritesRaw)
    }

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isDocked: Bool {
        effort != nil
    }

    var rows: [ModelPickerRow] {
        ModelPickerSearch.rows(
            providers: providers,
            tab: selectedTab,
            query: searchQuery,
            favorites: favorites,
            expandedPinnedProviderIDs: expandedPinned,
            currentSelection: selection,
            defaultOptionTitle: defaultOptionTitle
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            if !isSearching {
                companyRail
            }
            searchAndListColumn
            if let effort {
                effortColumn(effort)
            }
        }
        .frame(width: isDocked ? 528 : 368, height: 348)
        .background(Tokens.menu)
        .followsAppearance()
        .onAppear {
            syncHighlight(preferSelection: true)
            Task { @MainActor in
                isSearchFocused = true
            }
        }
        .onChange(of: searchQuery) { _, _ in
            syncHighlight(preferSelection: false)
        }
        .onChange(of: selectedTab) { _, _ in
            syncHighlight(preferSelection: true)
        }
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            activateHighlightedRow()
        }
        .onKeyPress(.escape) {
            if !searchQuery.isEmpty {
                searchQuery = ""
                return .handled
            }
            onDismiss()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            guard searchQuery.isEmpty else { return .ignored }
            selectedTab = ModelPickerSearch.adjacentTab(from: selectedTab, direction: -1, providers: providers)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard searchQuery.isEmpty else { return .ignored }
            selectedTab = ModelPickerSearch.adjacentTab(from: selectedTab, direction: 1, providers: providers)
            return .handled
        }
    }

    private var searchAndListColumn: some View {
        VStack(spacing: 0) {
            searchBar
            modelList
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Tokens.text3)
            TextField("Search models...", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text)
                .focused($isSearchFocused)
                .accessibilityLabel("Search models")
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.text3)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Tokens.hair).frame(height: 1)
        }
    }

    private var modelList: some View {
        Group {
            if rows.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(rows) { row in
                                rowView(row)
                                    .id(row.id)
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: highlightedRowID) { _, newID in
                        guard let newID else { return }
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func trackHover(_ rowID: String, _ hovering: Bool) {
        hoveredRowID = hovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
        if hovering { highlightedRowID = rowID }
    }

    // MARK: - Helpers

    func rowFill(isHighlighted: Bool, isHovered: Bool) -> Color {
        if isHighlighted { return Tokens.selection }
        if isHovered { return Tokens.hover }
        return .clear
    }

    func inlineSubtitle(for entry: ModelPickerEntry) -> String {
        if !entry.option.detail.isEmpty {
            return entry.option.detail
        }
        if isSearching || selectedTab == .favorites {
            return entry.providerTitle
        }
        return ""
    }

    func isOptionSelected(_ option: ModelOption) -> Bool {
        if option.id == selection { return true }
        return ModelCatalog.option(for: selection, in: providers)?.id == option.id
    }

    func selectModel(_ option: ModelOption) {
        onSelect(option.id)
        if !isDocked || !ModelCatalog.supportsEffort(option.id) {
            onDismiss()
        }
    }

    func toggleFavorite(_ modelID: String) {
        let updated = ModelFavorites.toggle(modelID, in: favorites)
        favoritesRaw = ModelFavorites.encode(updated)
    }

    func togglePinned(_ providerID: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if expandedPinned.remove(providerID) == nil {
                expandedPinned.insert(providerID)
            }
        }
    }

    private func syncHighlight(preferSelection: Bool) {
        let currentRows = rows
        guard !currentRows.isEmpty else {
            highlightedRowID = nil
            return
        }
        if preferSelection, let selectedRow = currentRows.first(where: { row in
            switch row {
            case .defaultOption: return selection.isEmpty
            case .model(let entry): return isOptionSelected(entry.option)
            case .pinnedToggle: return false
            }
        }) {
            highlightedRowID = selectedRow.id
            return
        }
        highlightedRowID = currentRows.first?.id
    }

    private func moveHighlight(by delta: Int) {
        let currentRows = rows
        guard !currentRows.isEmpty else { return }
        guard let currentID = highlightedRowID,
              let index = currentRows.firstIndex(where: { $0.id == currentID }) else {
            highlightedRowID = delta >= 0 ? currentRows.first?.id : currentRows.last?.id
            return
        }
        let nextIndex = (index + delta + currentRows.count) % currentRows.count
        highlightedRowID = currentRows[nextIndex].id
    }

    private func activateHighlightedRow() -> KeyPress.Result {
        guard let target = rows.first(where: { $0.id == highlightedRowID }) ?? rows.first else {
            return .ignored
        }
        switch target {
        case .defaultOption:
            onSelect("")
            onDismiss()
        case .model(let entry):
            selectModel(entry.option)
        case .pinnedToggle(let providerID, _, _):
            togglePinned(providerID)
        }
        return .handled
    }

    func isProviderUnavailable(_ providerID: String) -> Bool {
        guard let env = appModel?.environment else { return false }
        switch providerID {
        case ModelCatalog.claudeProviderID:
            return !env.isClaudeReady
        case ModelCatalog.antigravityProviderID:
            return !env.isAntigravityReady
        default:
            return false
        }
    }

    func providerTooltip(_ provider: ModelProvider, unavailable: Bool) -> String {
        if unavailable {
            if provider.id == ModelCatalog.antigravityProviderID, let problem = appModel?.environment?.agyProblem {
                return "\(provider.title) · \(problem)"
            }
            return "\(provider.title) · Not ready"
        }
        if provider.id == ModelCatalog.antigravityProviderID {
            return "\(provider.title) · \(provider.models.count) models"
        }
        return provider.title
    }
}

struct EffortOptionRow: View {
    let title: String
    let isSelected: Bool
    let isDefault: Bool
    let action: () -> Void

    @State var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text)
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tokens.accent)
                } else if isDefault {
                    Text("Default")
                        .font(.system(size: 11))
                        .foregroundStyle(Tokens.text3)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(isHovered ? Tokens.hover : (isSelected ? Tokens.selection : .clear), in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

