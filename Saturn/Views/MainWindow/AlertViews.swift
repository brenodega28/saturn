import SaturnCore
import SaturnUI
import SwiftUI

private struct AlertStyle {
    let tint: Color
    let background: Color
    let line: Color
    let icon: String

    init(_ alert: SystemAlert) {
        let caution = alert.isCaution
        tint = caution ? Tokens.caution : Tokens.stuck
        background = caution ? Tokens.cautionBackground : Tokens.stuckBackground
        line = caution ? Tokens.cautionLine : Tokens.stuckLine
        icon = caution ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill"
    }
}

struct SidebarAlertCard: View {
    @Environment(AppModel.self) private var model
    let alert: SystemAlert

    var body: some View {
        let style = AlertStyle(alert)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: style.icon).font(.system(size: 11))
                Text(alert.title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(style.tint)
            Text(alert.message).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
            ActionButton(AlertCopy.action(alert), key: AlertCopy.actionKey(alert)) { model.resolve(alert) }
                .buttonStyle(SecondaryPillStyle())
                .actionTracker(model.local)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.background, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(style.line))
        .accessibilityElement(children: .contain)
    }
}

struct ChatAlertBanner: View {
    @Environment(AppModel.self) private var model
    let alert: SystemAlert

    var body: some View {
        let style = AlertStyle(alert)
        HStack(spacing: 10) {
            Image(systemName: style.icon).foregroundStyle(style.tint)
            Text(AlertCopy.banner(alert)).foregroundStyle(Tokens.text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            ActionButton(AlertCopy.action(alert), key: AlertCopy.actionKey(alert)) { model.resolve(alert) }
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.link)
                .actionTracker(model.local)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(style.background, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(style.line))
    }
}

enum AlertCopy {
    static func actionKey(_ alert: SystemAlert) -> String {
        if case .hostDisconnected(let projectID, _, _, _) = alert { return ActionKey.reconnect(projectID: projectID) }
        return "alert:\(alert.title)"
    }

    static func action(_ alert: SystemAlert) -> String {
        switch alert {
        case .claudeMissing, .claudeBroken: "Fix in Settings"
        case .rateLimited: "Details"
        case .failoverActive: "Settings"
        case .hostDisconnected: "Reconnect"
        }
    }

    static func banner(_ alert: SystemAlert) -> String {
        switch alert {
        case .claudeMissing: "Saturn’s agents can’t reply: the Claude CLI isn’t installed."
        case .claudeBroken(let detail): "Saturn’s agents can’t reply: \(detail)"
        case .rateLimited: "\(alert.message) You can keep writing; messages send when it lifts."
        case .failoverActive: alert.message
        case .hostDisconnected(_, let host, _, _): "\(host) is disconnected. This chat is paused until it reconnects."
        }
    }
}
