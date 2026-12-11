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

    @State private var selectedTab: ModelPickerTab
    @State private var searchQuery = ""
    @State private var expandedPinned: Set<String>
    @State private var highlightedRowID: String?
    @State private var hoveredRowID: String?
    @FocusState private var isSearchFocused: Bool
    @Namespace private var railNamespace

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

    private var favorites: Set<String> {
        ModelFavorites.decode(favoritesRaw)
    }

    private var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isDocked: Bool {
        effort != nil
    }

    private var rows: [ModelPickerRow] {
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
            DispatchQueue.main.async {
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

    // MARK: - Company / Provider Rail

    private var companyRail: some View {
        VStack(spacing: 4) {
            railButton(
                tab: .favorites,
                label: "Favorites",
                tooltip: "Favorites",
                isUnavailable: false
            ) {
                Image(systemName: "star.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selectedTab == .favorites ? Tokens.caution : Tokens.text2)
            }

            Rectangle()
                .fill(Tokens.hair)
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)

            ForEach(providers) { provider in
                let unavailable = isProviderUnavailable(provider.id)
                railButton(
                    tab: .provider(provider.id),
                    label: provider.title,
                    tooltip: providerTooltip(provider, unavailable: unavailable),
                    isUnavailable: unavailable
                ) {
                    ProviderIcon(providerID: provider.id, size: 18)
                        .opacity(unavailable ? 0.45 : 1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 5)
        .frame(width: 44)
        .frame(maxHeight: .infinity)
        .background(Tokens.side)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Tokens.hair).frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Model providers")
    }

    private func railButton<Icon: View>(
        tab: ModelPickerTab,
        label: String,
        tooltip: String,
        isUnavailable: Bool,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            withAnimation(.snappy(duration: 0.18)) {
                selectedTab = tab
            }
            isSearchFocused = true
        } label: {
            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Tokens.fill2 : .clear)
                    .frame(width: 34, height: 34)
                    .overlay {
                        icon()
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isUnavailable {
                            Circle()
                                .fill(Tokens.caution)
                                .frame(width: 6, height: 6)
                                .padding(4)
                        }
                    }

                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Tokens.accent)
                        .frame(width: 3, height: 18)
                        .offset(x: 3.5)
                        .matchedGeometryEffect(id: "activeProviderRail", in: railNamespace)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Search & Model List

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

    @ViewBuilder
    private func rowView(_ row: ModelPickerRow) -> some View {
        let isHighlighted = highlightedRowID == row.id
        let isHovered = hoveredRowID == row.id

        switch row {
        case .defaultOption(let title):
            Button {
                onSelect("")
                onDismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.text2)
                        .frame(width: 16, height: 16)
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                    if selection.isEmpty {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Tokens.accent)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(rowFill(isHighlighted: isHighlighted, isHovered: isHovered), in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredRowID = hovering ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID)
                if hovering { highlightedRowID = row.id }
            }

        case .model(let entry):
            modelRow(entry, rowID: row.id, isHighlighted: isHighlighted, isHovered: isHovered)

        case .pinnedToggle(let providerID, let count, let isExpanded):
            Button {
                togglePinned(providerID)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Tokens.text3)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 16)
                    Text(isExpanded ? "Show less" : "Pinned versions (\(count))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(rowFill(isHighlighted: isHighlighted, isHovered: isHovered), in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredRowID = hovering ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID)
                if hovering { highlightedRowID = row.id }
            }
        }
    }

    private func modelRow(
        _ entry: ModelPickerEntry,
        rowID: String,
        isHighlighted: Bool,
        isHovered: Bool
    ) -> some View {
        let isSelected = isOptionSelected(entry.option)
        let isFav = favorites.contains(entry.id)
        let showStarAlways = isFav && (isSearching || selectedTab != .favorites)
        let showStar = showStarAlways || isHovered || isHighlighted
        let subtitle = inlineSubtitle(for: entry)

        return HStack(spacing: 8) {
            Button {
                selectModel(entry.option)
            } label: {
                HStack(spacing: 8) {
                    ProviderIcon(providerID: entry.option.providerID, size: 15)
                    Text(entry.option.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Tokens.accent)
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Tokens.text3)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 32)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.option.title), \(entry.providerTitle)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button {
                toggleFavorite(entry.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isFav ? Tokens.caution : Tokens.text3)
                    .frame(width: 24, height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .opacity(showStar ? 1 : 0)
            .help(isFav ? "Remove from favorites" : "Add to favorites")
            .accessibilityLabel(isFav ? "Remove \(entry.option.title) from favorites" : "Add \(entry.option.title) to favorites")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(rowFill(isHighlighted: isHighlighted, isHovered: isHovered), in: .rect(cornerRadius: 7, style: .continuous))
        .onHover { hovering in
            hoveredRowID = hovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
            if hovering { highlightedRowID = rowID }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: selectedTab == .favorites && !isSearching ? "star" : "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Tokens.text3)
            Text(selectedTab == .favorites && !isSearching ? "No favorites yet" : "No models found")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Tokens.text2)
            Text(selectedTab == .favorites && !isSearching
                 ? "Star models in Claude or Antigravity to pin them here."
                 : "Try searching by model name or company.")
                .font(.system(size: 11.5))
                .foregroundStyle(Tokens.text3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Docked Effort Column

    private func effortColumn(_ effort: Binding<ChatEffort>) -> some View {
        let supportsEffort = ModelCatalog.supportsEffort(selection)
        let activeModelTitle = ModelCatalog.title(for: selection, in: providers)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Effort")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.text2)
                Spacer(minLength: 4)
                Text(activeModelTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Tokens.hair).frame(height: 1)
            }

            if supportsEffort {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ChatEffort.allCases, id: \.self) { level in
                        EffortOptionRow(
                            title: level.title,
                            isSelected: effort.wrappedValue == level,
                            isDefault: level == .medium
                        ) {
                            effort.wrappedValue = level
                            onDismiss()
                        }
                    }
                }
                .padding(6)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No effort levels")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.text2)
                    Text("Effort is encoded in each Antigravity model.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
            }

            Spacer(minLength: 0)
        }
        .frame(width: 164)
        .frame(maxHeight: .infinity)
        .background(Tokens.side.opacity(0.65))
        .overlay(alignment: .leading) {
            Rectangle().fill(Tokens.hair).frame(width: 1)
        }
    }

    // MARK: - Helpers

    private func rowFill(isHighlighted: Bool, isHovered: Bool) -> Color {
        if isHighlighted { return Tokens.selection }
        if isHovered { return Tokens.hover }
        return .clear
    }

    private func inlineSubtitle(for entry: ModelPickerEntry) -> String {
        if !entry.option.detail.isEmpty {
            return entry.option.detail
        }
        if isSearching || selectedTab == .favorites {
            return entry.providerTitle
        }
        return ""
    }

    private func isOptionSelected(_ option: ModelOption) -> Bool {
        if option.id == selection { return true }
        return ModelCatalog.option(for: selection, in: providers)?.id == option.id
    }

    private func selectModel(_ option: ModelOption) {
        onSelect(option.id)
        if !isDocked || !ModelCatalog.supportsEffort(option.id) {
            onDismiss()
        }
    }

    private func toggleFavorite(_ modelID: String) {
        let updated = ModelFavorites.toggle(modelID, in: favorites)
        favoritesRaw = ModelFavorites.encode(updated)
    }

    private func togglePinned(_ providerID: String) {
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

    private func isProviderUnavailable(_ providerID: String) -> Bool {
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

    private func providerTooltip(_ provider: ModelProvider, unavailable: Bool) -> String {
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

private struct EffortOptionRow: View {
    let title: String
    let isSelected: Bool
    let isDefault: Bool
    let action: () -> Void

    @State private var isHovered = false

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

