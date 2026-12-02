import SwiftUI

public struct LaunchSplash: View {
    private let status: String
    private let version: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(status: String) {
        self.init(status: status, version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }

    init(status: String, version: String?) {
        self.status = status
        self.version = version
    }

    static func versionLabel(_ version: String?) -> String? {
        guard let version, !version.isEmpty else { return nil }
        return "v" + version
    }

    public var body: some View {
        VStack(spacing: 0) {
            SaturnMark(style: .orbiting)
                .frame(width: 260, height: 260)
            SaturnWordmark(size: 56, weight: .semibold)
                .foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xCFE3FF)], startPoint: .top, endPoint: .bottom))
                .frame(height: 56)
                .padding(.top, 34)
                .accessibilityHidden(true)
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                VStack(spacing: 0) {
                    ShimmerTrack(progress: reduceMotion ? nil : ShimmerTrack.progress(at: time))
                        .padding(.top, 26)
                    Text(status)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: 0xEBEBF5, opacity: 0.6))
                        .opacity(reduceMotion ? 1 : 0.45 + 0.55 * CubicBezier.pulse(time, period: OrbitMotion.period))
                        .padding(.top, 14)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let label = Self.versionLabel(version) {
                Text(label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xEBEBF5, opacity: 0.3))
                    .padding(.bottom, 22)
            }
        }
        .background(LaunchBackdrop())
        .environment(\.colorScheme, .dark)
    }
}

struct ShimmerTrack: View {
    static let width: CGFloat = 180
    static let barWidth: CGFloat = 72
    static let sweep = CubicBezier(0.45, 0, 0.25, 1)

    let progress: Double?

    static func progress(at time: TimeInterval) -> Double {
        sweep(CubicBezier.phase(time, period: 1.6))
    }

    static func barOffset(_ progress: Double?) -> CGFloat {
        guard let progress else { return 0 }
        return barWidth * (-1 + 3.6 * progress)
    }

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.08))
            .frame(width: Self.width, height: 2)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x8EC5FF, opacity: 0), Color(hex: 0x8EC5FF), Color(hex: 0x8EC5FF, opacity: 0)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: Self.barWidth, height: 2)
                    .offset(x: Self.barOffset(progress))
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .accessibilityHidden(true)
    }
}

struct LaunchBackdrop: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            glow(in: context, size: size, at: UnitPoint(x: 1, y: 1.1), radii: CGSize(width: 900, height: 700), color: Color(hex: 0xA99BFF), opacity: 0.10, reach: 0.6)
            glow(in: context, size: size, at: UnitPoint(x: 0.08, y: -0.1), radii: CGSize(width: 900, height: 700), color: Color(hex: 0x8EC5FF), opacity: 0.12, reach: 0.6)
            glow(in: context, size: size, at: UnitPoint(x: 0.5, y: 0.44), radii: CGSize(width: 700, height: 520), color: Color(hex: 0x8EC5FF), opacity: 0.05, reach: 0.65)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(in context: GraphicsContext, size: CGSize, at center: UnitPoint, radii: CGSize, color: Color, opacity: Double, reach: Double) {
        var layer = context
        layer.translateBy(x: center.x * size.width, y: center.y * size.height)
        layer.scaleBy(x: 1, y: radii.height / radii.width)
        let gradient = Gradient(stops: [
            .init(color: color.opacity(opacity), location: 0),
            .init(color: color.opacity(0), location: reach),
        ])
        let r = radii.width
        layer.fill(Path(CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)), with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: r))
    }
}

#Preview("Launch splash") {
    LaunchSplash(status: "Checking your setup…")
        .frame(width: 1280, height: 800)
}
