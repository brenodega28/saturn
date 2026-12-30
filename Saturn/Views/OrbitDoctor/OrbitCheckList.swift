import SaturnCore
import SaturnUI
import SwiftUI

struct OrbitCheckList: View {
    let checks: [OrbitCheck]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                if index > 0 { Divider().overlay(Theme.hairline) }
                OrbitCheckRow(check: check)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
            }
        }
        .card(cornerRadius: 12)
    }
}

struct OrbitCheckRow: View {
    let check: OrbitCheck
    var showsTitle = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            OrbitStatusGlyph(status: check.status)
            VStack(alignment: .leading, spacing: 2) {
                if showsTitle {
                    HStack(spacing: 6) {
                        Text(check.kind.title).font(.system(size: 12.5, weight: .semibold))
                        Text(check.status.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(OrbitStatusGlyph.color(check.status))
                    }
                }
                Text(check.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
    }
}

struct OrbitStatusGlyph: View {
    let status: OrbitCheck.Status

    var body: some View {
        Image(systemName: Self.symbol(status))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Self.color(status))
            .frame(width: 16)
            .accessibilityLabel(status.label)
    }

    static func symbol(_ status: OrbitCheck.Status) -> String {
        switch status {
        case .ok: "checkmark.circle.fill"
        case .fixed: "wrench.and.screwdriver.fill"
        case .needsUser: "exclamationmark.triangle.fill"
        case .failed: "xmark.octagon.fill"
        }
    }

    static func color(_ status: OrbitCheck.Status) -> Color {
        switch status {
        case .ok: Theme.success
        case .fixed: Theme.accent
        case .needsUser: Theme.warning
        case .failed: Theme.danger
        }
    }
}
