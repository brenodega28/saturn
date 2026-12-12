import SaturnCore
import SaturnUI
import SwiftUI

extension ModelPickerPopover {
    @ViewBuilder
    func rowView(_ row: ModelPickerRow) -> some View {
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
            .onHover { trackHover(row.id, $0) }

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
            .onHover { trackHover(row.id, $0) }
        }
    }

    func modelRow(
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
        .onHover { trackHover(rowID, $0) }
    }

    var emptyState: some View {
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
}
