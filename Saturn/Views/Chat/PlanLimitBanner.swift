import SaturnCore
import SaturnUI
import SwiftUI

struct PlanLimitBanner: View {
    @Environment(DaemonWorkspace.self) private var workspace

    var body: some View {
        PlanLimitBannerContent(limits: workspace.live.planLimitGuards)
    }
}

struct PlanLimitBannerContent: View {
    let limits: [PlanLimitGuard]

    var body: some View {
        if let first = limits.first {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).accessibilityHidden(true)
                Text(text(first)).foregroundStyle(Tokens.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Tokens.needBackground, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.needLine))
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ limit: PlanLimitGuard) -> String {
        "\(PlanLimitNotice.paused(limit)). Tasks pause; this chat keeps working."
    }
}
