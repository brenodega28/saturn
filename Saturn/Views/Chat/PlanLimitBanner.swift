import SaturnCore
import SaturnUI
import SwiftUI

struct PlanLimitBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        PlanLimitBannerContent(notices: model.planLimitNotices)
    }
}

struct PlanLimitBannerContent: View {
    let notices: [PlanLimitNotice]

    var body: some View {
        if let first = notices.first {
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

    private func text(_ notice: PlanLimitNotice) -> String {
        let reset = notice.resumeLabel().map { " Tasks pause until \($0); this chat keeps working." } ?? " Tasks pause; this chat keeps working."
        return "\(notice.summary).\(reset)"
    }
}
