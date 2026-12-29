import SaturnCore
import SaturnUI
import SwiftUI

struct ProviderIcon: View {
    let providerID: String
    var size: CGFloat = 16

    var body: some View {
        if let provider = badgeProvider {
            ProviderMark(provider, size: size)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.78, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private var badgeProvider: BadgeProvider? {
        switch providerID {
        case ModelCatalog.claudeProviderID: .claude
        case ModelCatalog.antigravityProviderID: .antigravity
        default: nil
        }
    }
}
