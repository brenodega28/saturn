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
            symbol: "arrow.triangle.2.circlepath",
            title: run.phase.title,
            message: run.progressLabel
        ) {
            VStack(spacing: 14) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Tokens.accent)
                    .frame(width: 220)
                ExplorerSecondaryButton(title: "Cancel", symbol: nil, action: onCancel)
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

struct ExplorerStateCard<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    var symbolColor: Color = Tokens.text3
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(symbolColor)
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
