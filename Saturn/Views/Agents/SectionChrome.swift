import SaturnUI
import SwiftUI

struct SectionIntro<Actions: View>: View {
    @Environment(\.showsScreenHeader) private var showsHeader
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                if showsHeader {
                    Text(title)
                        .font(.system(size: 22, weight: .semibold))
                        .kerning(-0.3)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Tokens.text2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { actions }
                .fixedSize()
        }
    }
}

struct CompactPrimaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CompactPill(configuration: configuration, isPrimary: true)
    }
}

struct CompactSecondaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CompactPill(configuration: configuration, isPrimary: false)
    }
}

private struct CompactPill: View {
    @Environment(\.isEnabled) private var isEnabled
    let configuration: ButtonStyleConfiguration
    let isPrimary: Bool

    var body: some View {
        configuration.label
            .font(.system(size: 12.5, weight: isPrimary ? .semibold : .regular))
            .foregroundStyle(isPrimary ? Tokens.primaryForeground : Tokens.text)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(isPrimary ? Tokens.primaryBackground : (configuration.isPressed ? Tokens.hover : .clear), in: Capsule())
            .overlay { if !isPrimary { Capsule().strokeBorder(Tokens.hair2) } }
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

extension View {
    func raisedCard(cornerRadius: CGFloat = 14, isSelected: Bool = false) -> some View {
        background(isSelected ? Tokens.selection : Tokens.raised, in: .rect(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(isSelected ? Tokens.accent.opacity(0.34) : Tokens.hair))
    }
}
