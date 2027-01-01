import SaturnCore
import SaturnUI
import SwiftUI

extension ExplorerTone {
    var foreground: Color {
        switch self {
        case .accent: Tokens.accent
        case .build: Tokens.build
        case .done: Tokens.done
        case .review: Tokens.review
        case .need: Tokens.need
        case .neutral: Tokens.text2
        }
    }

    var background: Color {
        switch self {
        case .accent: Tokens.selection
        case .build: Tokens.buildBackground
        case .done: Tokens.doneBackground
        case .review: Tokens.reviewBackground
        case .need: Tokens.needBackground
        case .neutral: Tokens.fill2
        }
    }
}

extension ExplorerItemWork.Change {
    var color: Color { self == .new ? Tokens.done : Tokens.review }
    var verb: String { self == .new ? "New" : "Changed" }
}

extension ChatStatus {
    var explorerColor: Color {
        switch self {
        case .running, .incoming: Tokens.build
        case .waitingOnYou: Tokens.need
        case .done: Tokens.done
        case .failed: Tokens.danger
        case .dismissed: Tokens.idle
        }
    }
}

struct ExplorerKindChip: View {
    let label: String
    let tone: ExplorerTone

    var body: some View {
        Text(label)
            .font(Tokens.mono(10, weight: .semibold))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tone.background, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct ExplorerChangeDot: View {
    let change: ExplorerItemWork.Change

    var body: some View {
        Circle().fill(change.color).frame(width: 6, height: 6)
    }
}

struct ExplorerPrimaryButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(title)
            }
        }
        .buttonStyle(SmallPillStyle(isPrimary: true))
    }
}

struct ExplorerSecondaryButton: View {
    let title: String
    let symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                Text(title)
            }
        }
        .buttonStyle(SmallPillStyle())
    }
}
