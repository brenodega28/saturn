#if DEBUG
import AppKit
import SaturnUI
import SwiftUI

struct DemoStopButton: View {
    let startedAt: Date
    let stop: () -> Void

    var body: some View {
        Button(action: stop) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Tokens.stuck)
                    .frame(width: 8, height: 8)
                Text("Stop Demo Recording")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tokens.text)
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    Text(Self.elapsed(from: startedAt, to: context.date))
                        .font(Tokens.mono(12))
                        .foregroundStyle(Tokens.text2)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background {
                Capsule()
                    .fill(Tokens.menu)
                    .overlay(Capsule().strokeBorder(Tokens.stuckLine))
                    .shadow(color: Tokens.shadow, radius: 10, y: 4)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("Stop the demo and save the movie")
        .padding(12)
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
final class DemoStopPanel {
    private var panel: NSPanel?

    func show(startedAt: Date, stop: @escaping () -> Void) {
        hide()
        let host = NSHostingView(rootView: DemoStopButton(startedAt: startedAt, stop: stop))
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
#endif
