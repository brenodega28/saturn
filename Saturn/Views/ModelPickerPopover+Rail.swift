import SaturnCore
import SaturnUI
import SwiftUI

extension ModelPickerPopover {
    var companyRail: some View {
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

    func railButton<Icon: View>(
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
}
