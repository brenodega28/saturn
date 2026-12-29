import SwiftUI

public enum GlowBorder {
    public static let period: Double = 6
    public static let ringWidth: CGFloat = 1.5
    public static let glowBlur: CGFloat = 18

    public static let darkPalette: [Color] = [
        Color(red: 0xA9 / 255, green: 0x9B / 255, blue: 0xFF / 255),
        Color(red: 0x8E / 255, green: 0xC5 / 255, blue: 0xFF / 255),
        Color(red: 0xC9 / 255, green: 0xA7 / 255, blue: 0xFF / 255),
        Color(red: 0x8E / 255, green: 0xC5 / 255, blue: 0xFF / 255),
        Color(red: 0xA9 / 255, green: 0x9B / 255, blue: 0xFF / 255),
    ]

    public static let lightPalette: [Color] = [
        Color(red: 0x8A / 255, green: 0x7D / 255, blue: 0xE0 / 255),
        Color(red: 0x74 / 255, green: 0xA9 / 255, blue: 0xE0 / 255),
        Color(red: 0xAE / 255, green: 0x8F / 255, blue: 0xE0 / 255),
        Color(red: 0x74 / 255, green: 0xA9 / 255, blue: 0xE0 / 255),
        Color(red: 0x8A / 255, green: 0x7D / 255, blue: 0xE0 / 255),
    ]

    public static let darkGlowOpacity: Double = 0.45
    public static let lightGlowOpacity: Double = 0.25

    public static func palette(isDark: Bool) -> [Color] {
        isDark ? darkPalette : lightPalette
    }

    public static func glowOpacity(isDark: Bool) -> Double {
        isDark ? darkGlowOpacity : lightGlowOpacity
    }

    public static func angle(at elapsed: TimeInterval, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        let phase = elapsed.truncatingRemainder(dividingBy: period) / period
        return phase * 360
    }

    public static func isAnimating(isActive: Bool, reduceMotion: Bool) -> Bool {
        isActive && !reduceMotion
    }
}

private struct GlowBorderModifier: ViewModifier {
    let isActive: Bool
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if isActive {
                ring
            }
        }
    }

    private var ring: some View {
        let isDark = colorScheme == .dark
        let palette = GlowBorder.palette(isDark: isDark)
        let glowOpacity = GlowBorder.glowOpacity(isDark: isDark)
        return TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            let angle = GlowBorder.angle(at: context.date.timeIntervalSinceReferenceDate, reduceMotion: reduceMotion)
            let gradient = AngularGradient(colors: palette, center: .center, angle: .degrees(angle))
            let shape = RoundedRectangle(cornerRadius: cornerRadius + GlowBorder.ringWidth, style: .continuous)
            ZStack {
                shape
                    .fill(gradient)
                    .blur(radius: GlowBorder.glowBlur)
                    .opacity(glowOpacity)
                    .padding(-2)
                shape.fill(gradient)
            }
            .padding(-GlowBorder.ringWidth)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    public func glowBorder(isActive: Bool, cornerRadius: CGFloat) -> some View {
        modifier(GlowBorderModifier(isActive: isActive, cornerRadius: cornerRadius))
    }
}
