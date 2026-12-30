import SaturnCore
import SaturnUI
import SwiftUI

struct ExplorerEmptyState: View {
    let onGenerate: () -> Void

    var body: some View {
        ExplorerStateCard(
            symbol: "point.3.connected.trianglepath.dotted",
            title: "No Explorer yet",
            message: "Generate a map of this project's routes, models and tasks, with notes on every piece."
        ) {
            ExplorerPrimaryButton(title: "Generate Explorer", symbol: "sparkles", action: onGenerate)
        }
    }
}

struct ExplorerGeneratingState: View {
    let run: LiveExplorerRun
    let onCancel: () -> Void

    private var fraction: Double {
        run.total > 0 ? min(Double(run.done) / Double(run.total), 1) : 0
    }

    var body: some View {
        ExplorerStateCard(
            title: run.phase.title,
            message: run.progressLabel,
            icon: {
                SaturnMark(style: .orbiting)
                    .frame(width: 64, height: 64)
            }
        ) {
            VStack(spacing: 14) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Tokens.accent)
                    .frame(width: 220)
                ExplorerSecondaryButton(title: "Cancel", symbol: nil, action: onCancel)
                ExplorerActivityLog(activity: run.recent)
                    .padding(.top, 10)
            }
        }
    }
}

struct ExplorerFailedState: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        ExplorerStateCard(
            symbol: "exclamationmark.triangle",
            title: "Explorer run failed",
            message: message,
            symbolColor: Tokens.danger
        ) {
            ExplorerPrimaryButton(title: "Try again", symbol: "arrow.clockwise", action: onRetry)
        }
    }
}

struct ExplorerOutOfDateBanner: View {
    let onGenerate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(Tokens.caution)
            Text("Explorer is out of date. The code has changed since it was generated.")
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text)
            Spacer(minLength: 8)
            ExplorerPrimaryButton(title: "Generate", symbol: "sparkles", action: onGenerate)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Tokens.cautionBackground)
        .overlay(alignment: .bottom) { Divider().overlay(Tokens.cautionLine) }
    }
}

struct ExplorerStateCard<Icon: View, Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let actions: Actions

    init(title: String, message: String, @ViewBuilder icon: () -> Icon, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.icon = icon()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 14) {
            icon
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tokens.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            actions
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ExplorerStateCard where Icon == ExplorerSymbolIcon {
    init(symbol: String, title: String, message: String, symbolColor: Color = Tokens.text3, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, message: message, icon: { ExplorerSymbolIcon(symbol: symbol, color: symbolColor) }, actions: actions)
    }
}

struct ExplorerSymbolIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 30, weight: .light))
            .foregroundStyle(color)
    }
}
