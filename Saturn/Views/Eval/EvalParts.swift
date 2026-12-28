#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalStatTile: View {
    let title: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.secondaryText)
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(Tokens.text3).lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .card(cornerRadius: 14)
        .accessibilityElement(children: .combine)
    }
}

struct EvalSectionTitle<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension EvalSectionTitle where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title, trailing: { EmptyView() })
    }
}

struct EvalStatusChip: View {
    let status: EvalAttemptStatus
    var label: String?

    var body: some View {
        HStack(spacing: 5) {
            if status == .running {
                ProgressView().controlSize(.mini)
            } else {
                StatusDot(color, size: 7)
            }
            Text(label ?? EvalFormat.title(status)).font(.system(size: 11.5)).foregroundStyle(Tokens.text2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Tokens.fill, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status {
        case .queued: Tokens.text3
        case .running: Tokens.accent
        case .passed: Tokens.done
        case .failed: Tokens.stuck
        case .cancelled: Tokens.caution
        }
    }
}

struct EvalTableRow<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 10) { content }
            .font(.system(size: 12.5))
            .monospacedDigit()
            .padding(.vertical, 7)
            .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }
}

struct EvalCell: View {
    let text: String
    var width: CGFloat?
    var alignment = Alignment.trailing
    var muted = false

    init(_ text: String, width: CGFloat? = 74, alignment: Alignment = .trailing, muted: Bool = false) {
        self.text = text
        self.width = width
        self.alignment = alignment
        self.muted = muted
    }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(muted ? Tokens.text2 : Tokens.text)
            .frame(width: width, alignment: alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
    }
}
#endif
