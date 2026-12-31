import SaturnCore
import SaturnUI
import SwiftUI

struct RunCardRow: View {
    let instance: AppInstance
    let host: String?
    let actions: RunCardActions
    let now: Date?
    let snapshots: [String: NSImage]?
    let knownPort: Int?
    let isAskingFix: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tone: RunCardTone { RunCardTone(instance.state) }
    private var isCrashed: Bool { instance.state == .failed }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    summary
                    Spacer(minLength: 0)
                    controls
                }
                VStack(alignment: .trailing, spacing: 8) {
                    summary.frame(maxWidth: .infinity, alignment: .leading)
                    controls
                }
            }
            logStrip
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 16))
        .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(instance.name), \(RunCardText.stateLabel(instance))")
    }

    private var summary: some View {
        HStack(spacing: 14) {
            RunCardThumbnail(instance: instance, host: host, snapshots: snapshots)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(instance.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let framework = instance.framework { frameworkTag(framework) }
                    stateLabel
                }
                RunCardClock(fixed: now) { meta(RunCardText.meta(instance, now: $0)) }
            }
        }
    }

    private func frameworkTag(_ framework: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5).fill(Self.frameworkColor(framework)).frame(width: 6, height: 6)
            Text(framework).font(.system(size: 10.5)).foregroundStyle(Tokens.text2)
        }
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(Tokens.fill, in: .rect(cornerRadius: 5, style: .continuous))
        .fixedSize()
    }

    static func frameworkColor(_ framework: String) -> Color {
        switch framework {
        case "Vite": Tokens.frameworkVite
        case "Django": Tokens.frameworkDjango
        case "Storybook": Tokens.frameworkStorybook
        default: Tokens.idle
        }
    }

    private var stateLabel: some View {
        HStack(spacing: 5) {
            StatusDot(tone.color, size: 6)
                .runCardLoop(1.6, isOn: instance.isActive && !reduceMotion) { dot, progress in
                    dot.opacity(1 - 0.65 * sin(.pi * progress))
                }
            Text(RunCardText.stateLabel(instance))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(instance.state == .stopped ? Tokens.text2 : tone.color)
        }
        .fixedSize()
    }

    private func meta(_ items: [RunCardMeta]) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 12) {
                    if index > 0 { Circle().fill(Tokens.text3).frame(width: 3, height: 3).accessibilityHidden(true) }
                    switch item {
                    case .branch(let branch):
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.branch").font(.system(size: 12)).accessibilityLabel("Branch")
                            Text(branch).font(Tokens.mono(11.5)).truncationMode(.middle)
                        }
                    case .text(let text):
                        Text(text).fixedSize()
                    }
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Tokens.text2)
        .lineLimit(1)
    }

    private var controls: some View {
        let shown = RunCardAction.shown(for: instance.state)
        return HStack(spacing: 8) {
            address
            HStack(spacing: 2) {
                RunCardIconButton(symbol: "text.alignleft", label: "Show the logs of \(instance.name)") { actions.logs(instance) }
                if shown.contains(.restart) {
                    RunCardIconButton(symbol: "arrow.counterclockwise", label: "Restart \(instance.name)") { actions.restart(instance) }
                }
            }
            if shown.contains(.stop) { stopButton }
            if shown.contains(.start) { startButton }
        }
        .fixedSize()
    }

    @ViewBuilder private var address: some View {
        if instance.state == .running || instance.state == .starting, let port = instance.ports.first ?? knownPort, let url = RunCardText.url(port: port) {
            if instance.state == .running, host == nil {
                Link(destination: url) { addressPill(port: port, isLive: true) }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help("Open \(url.absoluteString)")
                    .accessibilityLabel("Open \(instance.name) at \(RunCardText.address(port: port))")
            } else {
                addressPill(port: port, isLive: false)
            }
        }
    }

    private func addressPill(port: Int, isLive: Bool) -> some View {
        HStack(spacing: 7) {
            Text(RunCardText.address(port: port)).font(Tokens.mono(12))
            Image(systemName: "arrow.up.right").font(.system(size: 12)).accessibilityHidden(true)
        }
        .foregroundStyle(isLive ? Tokens.accent : Tokens.text3)
        .padding(.leading, 11)
        .padding(.trailing, 10)
        .frame(height: 30)
        .background(isLive ? Tokens.selection : Tokens.fill, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(isLive ? Tokens.accentLine : Tokens.hair))
        .contentShape(Capsule())
    }

    private var stopButton: some View {
        Button { actions.stop(instance) } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Tokens.stuck).frame(width: 9, height: 9)
                Text("Stop").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.stuck)
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .frame(height: 30)
            .background(Tokens.stuckBackground, in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(Tokens.stuckLine))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Stop \(instance.name) and every process it started")
        .accessibilityLabel("Stop \(instance.name)")
    }

    private var startButton: some View {
        Button { actions.start(instance) } label: {
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 10))
                Text("Start").font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Tokens.text)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(Capsule(style: .circular).strokeBorder(Tokens.hair2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Start \(instance.name)")
        .accessibilityLabel("Start \(instance.name)")
    }

    private var logStrip: some View {
        let line = RunCardText.logLine(instance)
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
        return HStack(spacing: 10) {
            Text("›").font(Tokens.mono(11)).foregroundStyle(tone.color).accessibilityHidden(true)
            Text(line.text)
                .font(Tokens.mono(11.5))
                .foregroundStyle(isCrashed ? Tokens.stuck : Tokens.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(line.text)
            Spacer(minLength: 0)
            if let date = line.date {
                RunCardClock(fixed: now) {
                    Text(RunCardText.logAge(from: date, to: $0)).font(.system(size: 11)).foregroundStyle(Tokens.text3)
                }
                .fixedSize()
            }
            if instance.state == .starting { buildProgress }
            if isCrashed { askButton }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .frame(minHeight: 30)
        .background(isCrashed ? Tokens.stuckBackground : Tokens.fill, in: shape)
        .overlay { if isCrashed { shape.strokeBorder(Tokens.stuckLine) } }
    }

    private var buildProgress: some View {
        Capsule()
            .fill(Tokens.fill2)
            .frame(width: 80, height: 3)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Tokens.build)
                    .frame(width: 32)
                    .runCardLoop(1.3, curve: .easeInOut, isOn: !reduceMotion) { bar, progress in
                        bar.offset(x: progress == 0 ? 0 : (3.5 * progress - 1) * 32)
                    }
            }
            .clipShape(Capsule())
            .accessibilityElement()
            .accessibilityLabel("Building")
    }

    private var askButton: some View {
        Button { actions.askPilotToFix(instance) } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles").font(.system(size: 11))
                Text("Ask Pilot to fix").font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(Tokens.primaryForeground)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Tokens.primaryBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(isAskingFix)
        .opacity(isAskingFix ? 0.45 : 1)
        .help("Send the error and the last output to this chat")
        .accessibilityLabel("Ask Pilot to fix \(instance.name)")
    }
}

private struct RunCardClock<Content: View>: View {
    let fixed: Date?
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if let fixed {
            content(fixed)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { content($0.date) }
        }
    }
}

private struct RunCardThumbnail: View {
    let instance: AppInstance
    let host: String?
    let snapshots: [String: NSImage]?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: RunSnapshotKey? {
        host == nil && snapshots == nil ? RunSnapshotKey(instance) : nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .frame(width: 92, height: 58)
            .background(Tokens.window)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Tokens.hair2))
            .overlay(alignment: .topTrailing) {
                if instance.state == .running, host == nil { liveBadge.padding(5) }
            }
            .accessibilityHidden(true)
            .task(id: key) {
                if let key { await RunSnapshotStore.shared.keepCurrent(key) }
            }
    }

    private var image: NSImage? {
        guard instance.state == .running, host == nil else { return nil }
        if let snapshots { return snapshots[instance.name] }
        return RunSnapshotKey(instance).flatMap(RunSnapshotStore.shared.image)
    }

    @ViewBuilder private var content: some View {
        switch instance.state {
        case .running:
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 92, height: 58, alignment: .top)
            } else {
                placeholder
            }
        case .starting:
            shimmer
        case .failed:
            Text("!")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Tokens.stuck)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tokens.stuckBackground)
        case .stopped:
            Image(systemName: "play.fill")
                .font(.system(size: 18))
                .foregroundStyle(Tokens.text3)
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(Tokens.fill2).frame(width: 38, height: 6)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).fill(Tokens.fill).frame(height: 14)
                }
            }
            RoundedRectangle(cornerRadius: 3).fill(Tokens.fill).frame(height: 16)
        }
        .padding(7)
    }

    private var shimmer: some View {
        Tokens.fill
            .overlay {
                LinearGradient(colors: [.clear, Tokens.fill2, .clear], startPoint: .leading, endPoint: .trailing)
                    .runCardLoop(1.4, isOn: !reduceMotion) { band, progress in
                        band.offset(x: progress == 0 ? 0 : (2 * progress - 1) * 92)
                    }
            }
    }

    private var liveBadge: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(Tokens.liveBadgeText)
                .frame(width: 4, height: 4)
                .runCardLoop(1.6, isOn: !reduceMotion) { dot, progress in
                    dot.opacity(1 - 0.65 * sin(.pi * progress))
                }
            Text("LIVE").font(.system(size: 8.5, weight: .bold)).tracking(0.5)
        }
        .foregroundStyle(Tokens.liveBadgeText)
        .padding(.horizontal, 5)
        .frame(height: 14)
        .background(Tokens.liveBadge, in: .rect(cornerRadius: 4, style: .continuous))
    }
}
