import SaturnCore
import SaturnUI
import SwiftUI

struct SpendSection: View {
    let spend: CommanderSpend
    let limits: CommanderLimits
    let refresh: () async -> Void
    @State private var isRefreshing: Bool

    init(spend: CommanderSpend, limits: CommanderLimits, refresh: @escaping () async -> Void, isRefreshing: Bool = false) {
        self.spend = spend
        self.limits = limits
        self.refresh = refresh
        _isRefreshing = State(initialValue: isRefreshing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Spend") {
                Spacer(minLength: 0)
                refreshButton
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    figure("Today", spend.today)
                    figure("This week", spend.week)
                }
                ForEach(limits.bars) { LimitBarRow(bar: $0) }
                if let note = limits.note { Text(note).font(.system(size: 11.5)).foregroundStyle(Tokens.text3) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideCard()
        }
    }

    private var refreshButton: some View {
        Button {
            Task {
                isRefreshing = true
                await refresh()
                isRefreshing = false
            }
        } label: {
            ZStack {
                if isRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                }
            }
            .frame(width: 16, height: 16)
            .foregroundStyle(Tokens.text3)
        }
        .buttonStyle(.plain)
        .disabled(isRefreshing)
        .accessibilityLabel("Refresh spend")
        .help("Refresh spend")
    }

    private func figure(_ title: String, _ amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(Tokens.text3)
            Text(amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(2))))
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(Tokens.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LimitBarRow: View {
    let bar: LimitBar

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(bar.title).foregroundStyle(Tokens.text2)
                Spacer(minLength: 8)
                Text("\(bar.percent)%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(tint)
            }
            .font(.system(size: 11.5))
            Capsule().fill(Tokens.fill2).frame(height: 5).overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(tint).frame(width: proxy.size.width * min(CGFloat(bar.percent), 100) / 100)
                }
            }
            if let caption = bar.caption { Text(caption).font(.system(size: 10.5)).foregroundStyle(Tokens.text3) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(bar.title), \(bar.percent)% used")
    }

    private var tint: Color {
        switch bar.severity {
        case .normal: Tokens.accent
        case .warning: Tokens.need
        case .danger: Tokens.stuck
        }
    }
}
