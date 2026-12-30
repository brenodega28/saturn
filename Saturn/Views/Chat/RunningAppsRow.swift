import SaturnCore
import SaturnUI
import SwiftUI

enum RunningAppsText {
    static func summary(count: Int) -> String {
        count == 1 ? "Currently running 1 app" : "Currently running \(count) apps"
    }

    static func url(port: Int) -> URL? {
        URL(string: "http://localhost:\(port)")
    }
}

struct RunningAppsRow: View {
    let instances: [AppInstance]
    var stop: (AppInstance) -> Void = { _ in }
    @State private var isExpanded: Bool

    init(instances: [AppInstance], isExpanded: Bool = true, stop: @escaping (AppInstance) -> Void = { _ in }) {
        self.instances = instances.filter(\.isActive)
        self.stop = stop
        _isExpanded = State(initialValue: isExpanded)
    }

    var body: some View {
        if !instances.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header
                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(instances, id: \.name) { instance in
                            RunningAppLine(instance: instance) { stop(instance) }
                        }
                    }
                    .padding(EdgeInsets(top: 2, leading: 12, bottom: 10, trailing: 12))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.spaceGreenBackground, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tokens.spaceGreen.opacity(0.35)))
            .accessibilityElement(children: .contain)
        }
    }

    private var header: some View {
        let label = RunningAppsText.summary(count: instances.count)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Tokens.spaceGreen)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.spaceGreen)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
    }
}

private struct RunningAppLine: View {
    let instance: AppInstance
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(instance.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Button(action: stop) {
                    Label("Stop", systemImage: "stop.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Tokens.stuck)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Tokens.stuckBackground, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Stop \(instance.name) and every process it started")
                .accessibilityLabel("Stop \(instance.name)")
            }
            HStack(spacing: 8) {
                if let branch = instance.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .font(Tokens.mono(11))
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let port = instance.ports.first, let url = RunningAppsText.url(port: port) {
                    Link(url.absoluteString, destination: url)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.link)
                        .pointerStyle(.link)
                        .lineLimit(1)
                } else {
                    Text("Starting…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text3)
                }
            }
        }
        .padding(.leading, 18)
        .accessibilityElement(children: .contain)
    }
}
