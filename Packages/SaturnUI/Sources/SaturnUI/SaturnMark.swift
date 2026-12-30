import SwiftUI

public struct SaturnMark: View {
    public enum Style: Sendable {
        case icon
        case orbiting
    }

    private let style: Style
    private let tint: Color?
    private let animated: Bool

    public init(style: Style = .icon, tint: Color? = nil, animated: Bool = true) {
        self.style = style
        self.tint = tint
        self.animated = animated
    }

    public var body: some View {
        switch style {
        case .icon:
            Canvas { context, size in
                let scale = min(size.width, size.height) / 100
                context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                Self.draw(in: context, glowRadius: 2.2 * scale)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityLabel("Saturn")
        case .orbiting:
            OrbitingMark(tint: tint, animated: animated)
        }
    }

    struct Palette {
        static let eclipse = Palette(tint: nil)

        let rim: Gradient
        let ringBack: Color
        let ringFront: Color
        let glintBack: Color
        let glintGlow: Color
        let halo: Color

        init(tint: Color?) {
            let edge = tint ?? Color(hex: 0x9CC6FF)
            rim = Gradient(stops: [
                .init(color: Color(hex: 0xFFFFFF), location: 0),
                .init(color: edge.opacity(0.6), location: 0.45),
                .init(color: edge.opacity(0), location: 1),
            ])
            ringBack = edge.opacity(0.5)
            ringFront = tint ?? Color(hex: 0xCFE3FF)
            glintBack = tint ?? Color(hex: 0xE6F1FF)
            glintGlow = edge
            halo = tint ?? Color(hex: 0x8EC5FF)
        }
    }

    static let planet = Path(ellipseIn: CGRect(x: 30, y: 30, width: 40, height: 40))

    static func ring(front: Bool) -> Path {
        Path { path in
            path.addArc(center: .zero, radius: 1, startAngle: .degrees(180), endAngle: .degrees(front ? 0 : 360), clockwise: front)
        }
        .applying(CGAffineTransform(translationX: 50, y: 50).scaledBy(x: 38, y: 11))
    }

    static let orbit = Path { path in
        path.addArc(center: .zero, radius: 1, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        path.addArc(center: .zero, radius: 1, startAngle: .degrees(0), endAngle: .degrees(-180), clockwise: true)
    }
    .applying(CGAffineTransform(translationX: 50, y: 50).scaledBy(x: 38, y: 11))

    static func glint(startingAt start: Double, length: Double = 0.14, frontOnly: Bool = false) -> Path {
        let limit = frontOnly ? 0.5 : 1
        let pieces = [(start, min(start + length, 1)), (0, start + length - 1)]
        var path = Path()
        for (from, to) in pieces where min(to, limit) > from {
            path.addPath(orbit.trimmedPath(from: from, to: min(to, limit)))
        }
        return path
    }

    static func draw(in context: GraphicsContext, glowRadius: CGFloat) {
        let tile = Path(roundedRect: CGRect(x: 2, y: 2, width: 96, height: 96), cornerRadius: 22.5)
        context.fill(tile, with: .linearGradient(Gradient(colors: [Color(hex: 0x17171A), .black]), startPoint: CGPoint(x: 50, y: 2), endPoint: CGPoint(x: 50, y: 98)))
        context.stroke(Path(roundedRect: CGRect(x: 2.5, y: 2.5, width: 95, height: 95), cornerRadius: 22), with: .color(.white.opacity(0.14)), lineWidth: 1)
        drawEclipse(in: context, glowRadius: glowRadius, motion: nil, palette: .eclipse)
    }

    static func drawOrbiting(in context: GraphicsContext, motion: OrbitMotion, palette: Palette = .eclipse) {
        context.drawLayer { halo in
            halo.opacity = motion.haloOpacity
            halo.translateBy(x: 50, y: 50)
            halo.scaleBy(x: motion.haloScale, y: motion.haloScale)
            let glow = Gradient(colors: [palette.halo.opacity(0.12), palette.halo.opacity(0)])
            halo.fill(Path(ellipseIn: CGRect(x: -60, y: -60, width: 120, height: 120)), with: .radialGradient(glow, center: .zero, startRadius: 0, endRadius: 60))
        }
        drawEclipse(in: context, glowRadius: 2.2, motion: motion, palette: palette)
    }

    private static func drawEclipse(in context: GraphicsContext, glowRadius: CGFloat, motion: OrbitMotion?, palette: Palette) {
        var tilted = context
        tilted.translateBy(x: 50, y: 50)
        tilted.rotate(by: .degrees(-18))
        tilted.translateBy(x: -50, y: -50)
        let rimShading = GraphicsContext.Shading.linearGradient(palette.rim, startPoint: CGPoint(x: 70, y: 30), endPoint: CGPoint(x: 30, y: 70))
        let glintStroke = StrokeStyle(lineWidth: 2.2, lineCap: .round)

        tilted.stroke(ring(front: false), with: .color(palette.ringBack), lineWidth: 1.6)
        if let motion {
            tilted.drawLayer { back in
                back.opacity = 0.55
                back.addFilter(.blur(radius: glowRadius * 1.2 / 2.2))
                back.stroke(glint(startingAt: motion.glintStart), with: .color(palette.glintBack), style: glintStroke)
            }
        }
        tilted.drawLayer { glow in
            if let motion { glow.opacity = motion.rimOpacity }
            glow.addFilter(.blur(radius: glowRadius))
            glow.stroke(planet, with: rimShading, lineWidth: 3)
        }
        tilted.fill(planet, with: .color(.black))
        tilted.stroke(planet, with: rimShading, lineWidth: 1.4)
        tilted.stroke(ring(front: true), with: .color(palette.ringFront), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

        guard let motion else { return }
        let path = glint(startingAt: motion.glintStart, frontOnly: true)
        tilted.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        tilted.drawLayer { glow in
            glow.opacity = 0.4
            glow.addFilter(.blur(radius: glowRadius))
            glow.stroke(path, with: .color(palette.glintGlow), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
    }
}

struct OrbitMotion: Equatable {
    static let period = 2.4
    static let still = OrbitMotion(haloOpacity: 1, haloScale: 1, rimOpacity: 1, glintStart: 0.4)

    var haloOpacity: Double
    var haloScale: Double
    var rimOpacity: Double
    var glintStart: Double

    init(haloOpacity: Double, haloScale: Double, rimOpacity: Double, glintStart: Double) {
        self.haloOpacity = haloOpacity
        self.haloScale = haloScale
        self.rimOpacity = rimOpacity
        self.glintStart = glintStart
    }

    init(time: TimeInterval) {
        let breath = CubicBezier.pulse(time, period: Self.period)
        haloOpacity = 0.6 + 0.4 * breath
        haloScale = 0.98 + 0.04 * breath
        rimOpacity = 0.35 + 0.2 * breath
        glintStart = CubicBezier.phase(time, period: Self.period)
    }
}

struct OrbitingMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tint: Color? = nil
    var animated = true

    private var isStill: Bool { reduceMotion || !animated }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    TimelineView(.animation(paused: isStill)) { timeline in
                        let motion = isStill ? OrbitMotion.still : OrbitMotion(time: timeline.date.timeIntervalSinceReferenceDate)
                        Canvas { context, size in
                            let scale = side / 100
                            context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                            context.scaleBy(x: scale, y: scale)
                            SaturnMark.drawOrbiting(in: context, motion: motion, palette: SaturnMark.Palette(tint: tint))
                        }
                    }
                    .frame(width: side * 1.5, height: side * 1.5)
                    .shadow(color: .black.opacity(tint == nil ? 0.9 : 0), radius: side * 30 / 260, y: side * 30 / 260)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Saturn")
            .accessibilityAddTraits(.isImage)
    }
}

struct CubicBezier {
    static let easeInOut = CubicBezier(0.42, 0, 0.58, 1)

    let x1, y1, x2, y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    func callAsFunction(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<40 {
            let value = Self.point(t, x1, x2)
            if abs(value - x) < 1e-6 { break }
            if value < x { low = t } else { high = t }
            t = (low + high) / 2
        }
        return Self.point(t, y1, y2)
    }

    private static func point(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }

    static func phase(_ time: TimeInterval, period: Double) -> Double {
        let value = (time / period).truncatingRemainder(dividingBy: 1)
        return value < 0 ? value + 1 : value
    }

    static func pulse(_ time: TimeInterval, period: Double) -> Double {
        let p = phase(time, period: period)
        return easeInOut(p < 0.5 ? p * 2 : 2 - p * 2)
    }
}

public struct SaturnWordmark: View {
    private let size: CGFloat
    private let weight: Font.Weight

    public init(size: CGFloat = 34, weight: Font.Weight = .bold) {
        self.size = size
        self.weight = weight
    }

    public var body: some View {
        Text("Saturn")
            .font(.system(size: size, weight: weight))
            .tracking(-0.03 * size)
    }
}
