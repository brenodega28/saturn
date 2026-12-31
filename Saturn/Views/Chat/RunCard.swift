import SaturnCore
import SaturnUI
import SwiftUI

struct RunCardActions {
    var start: (AppInstance) -> Void = { _ in }
    var stop: (AppInstance) -> Void = { _ in }
    var restart: (AppInstance) -> Void = { _ in }
    var stopAll: () -> Void = {}
    var logs: (AppInstance) -> Void = { _ in }
    var askPilotToFix: (AppInstance) -> Void = { _ in }
}

struct RunCard: View {
    private static let visibleRowLimit = 3
    private static let scrollingHeight: CGFloat = 390

    let instances: [AppInstance]
    let host: String?
    let actions: RunCardActions
    private let now: Date?
    private let snapshots: [String: NSImage]?
    private let knownPorts: [String: Int]
    private let askingFix: Set<String>
    @State private var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        instances: [AppInstance],
        host: String?,
        actions: RunCardActions,
        now: Date? = nil,
        isFolded: Bool = false,
        snapshots: [String: NSImage]? = nil,
        knownPorts: [String: Int] = [:],
        askingFix: Set<String> = []
    ) {
        self.instances = instances
        self.host = host
        self.actions = actions
        self.now = now
        self.snapshots = snapshots
        self.knownPorts = knownPorts
        self.askingFix = askingFix
        _isOpen = State(initialValue: !isFolded)
    }

    var body: some View {
        let summary = RunCardSummary(instances)
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.composer, style: .continuous)
        VStack(spacing: 0) {
            header(summary)
            if isOpen { rows }
        }
        .background(alignment: .topLeading) { tint(summary.tone) }
        .background(Tokens.card)
        .overlay(alignment: .top) { if summary.running > 0 { sheen } }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Tokens.hair2))
        .background(shape.fill(Tokens.card).shadow(color: Tokens.shadow.opacity(0.5), radius: 25, y: 18))
        .accessibilityElement(children: .contain)
    }

    private func header(_ summary: RunCardSummary) -> some View {
        HStack(spacing: 12) {
            RunCardTile(tone: summary.tone, pulses: summary.running > 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(summary.title)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(Tokens.text)
                Text(summary.subtitle(host: host))
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.text2)
            }
            .lineLimit(1)
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !isOpen { foldedPills }
            if summary.showsStopAll(isOpen: isOpen) { stopAllButton }
            RunCardIconButton(symbol: "chevron.down", label: isOpen ? "Fold running apps" : "Unfold running apps", rotation: isOpen ? 180 : 0) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { isOpen.toggle() }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 56)
    }

    private var foldedPills: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((0...instances.count).reversed(), id: \.self) { limit in
                HStack(spacing: 4) {
                    ForEach(instances.prefix(limit), id: \.name) { instance in
                        pill {
                            StatusDot(RunCardTone(instance.state).color, size: 6)
                            Text(instance.name)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(instance.name), \(RunCardText.stateLabel(instance))")
                    }
                    if limit < instances.count {
                        pill { Text("+\(instances.count - limit)") }
                            .accessibilityLabel("\(instances.count - limit) more apps")
                    }
                }
            }
        }
    }

    private func pill(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 6, content: content)
            .font(.system(size: 12))
            .foregroundStyle(Tokens.text2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Tokens.fill, in: Capsule())
    }

    private var stopAllButton: some View {
        Button(action: actions.stopAll) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Tokens.stuck).frame(width: 8, height: 8)
                Text("Stop all").font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.text2)
            }
            .padding(.leading, 10)
            .padding(.trailing, 11)
            .frame(height: 28)
            .overlay(Capsule(style: .circular).strokeBorder(Tokens.hair2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Stop every running app")
        .accessibilityLabel("Stop all apps")
    }

    @ViewBuilder private var rows: some View {
        if instances.count > Self.visibleRowLimit {
            ScrollView { rowStack }.frame(height: Self.scrollingHeight)
        } else {
            rowStack
        }
    }

    private var rowStack: some View {
        VStack(spacing: 0) {
            ForEach(instances, id: \.name) { instance in
                RunCardRow(
                    instance: instance,
                    host: host,
                    actions: actions,
                    now: now,
                    snapshots: snapshots,
                    knownPort: knownPorts[instance.name],
                    isAskingFix: askingFix.contains(instance.name)
                )
            }
        }
    }

    @ViewBuilder private func tint(_ tone: RunCardTone) -> some View {
        if tone != .idle {
            EllipticalGradient(colors: [tone.color.opacity(tone == .stuck ? 0.16 : 0.14), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.35)
                .frame(width: 840, height: 180)
                .offset(x: -420, y: -90)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var sheen: some View {
        GeometryReader { geometry in
            let width = geometry.size.width * 0.4
            LinearGradient(colors: [.clear, Tokens.done, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: width, height: 1)
                .runCardLoop(3.2, curve: .easeInOut, isOn: !reduceMotion) { bar, progress in
                    bar.offset(x: (3.6 * progress - 1) * width)
                }
        }
        .frame(height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct RunCardTile: View {
    let tone: RunCardTone
    let pulses: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
        Image(systemName: "display")
            .font(.system(size: 16))
            .foregroundStyle(tone.color)
            .frame(width: 30, height: 30)
            .background(tone.background, in: shape)
            .overlay {
                if pulses, !reduceMotion {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Tokens.done)
                        .padding(-1)
                        .runCardLoop(2.4, curve: .easeOut) { ring, progress in
                            ring.scaleEffect(1 + 0.35 * progress).opacity(0.7 * (1 - progress))
                        }
                }
            }
            .accessibilityHidden(true)
    }
}

struct RunCardIconButton: View {
    let symbol: String
    let label: String
    var rotation: Double = 0
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .rotationEffect(.degrees(rotation))
                .foregroundStyle(isHovered ? Tokens.text : Tokens.text2)
                .frame(width: 30, height: 30)
                .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: Tokens.Radius.row, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

extension RunCardTone {
    var color: Color {
        switch self {
        case .idle: Tokens.idle
        case .build: Tokens.build
        case .done: Tokens.done
        case .stuck: Tokens.stuck
        }
    }

    var background: Color {
        switch self {
        case .idle: Tokens.fill
        case .build: Tokens.buildBackground
        case .done: Tokens.doneBackground
        case .stuck: Tokens.stuckBackground
        }
    }
}

extension View {
    func runCardLoop(
        _ period: TimeInterval,
        curve: UnitCurve = .linear,
        isOn: Bool = true,
        effect: @escaping @Sendable (PlaceholderContentView<Self>, Double) -> some View
    ) -> some View {
        keyframeAnimator(initialValue: 0.0, repeating: isOn, content: effect) { _ in
            LinearKeyframe(1.0, duration: period, timingCurve: curve)
        }
    }
}
