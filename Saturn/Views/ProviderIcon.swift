import SaturnCore
import SaturnUI
import SwiftUI

struct ProviderIcon: View {
    let providerID: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            switch providerID {
            case ModelCatalog.claudeProviderID:
                ClaudeStarburstShape()
                    .fill(Self.claudeTerracotta)
            case ModelCatalog.antigravityProviderID:
                Self.antigravityFill
                    .mask(AntigravityArchShape())
            default:
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.78, weight: .semibold))
                    .foregroundStyle(Tokens.text2)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let claudeTerracotta = Color(red: 0.851, green: 0.467, blue: 0.341)

    private static let antigravityFill = MeshGradient(
        width: 3,
        height: 3,
        points: [
            [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
            [0.0, 0.5], [0.5, 0.5], [1.0, 0.5],
            [0.0, 1.0], [0.5, 1.0], [1.0, 1.0],
        ],
        colors: [
            Color(red: 0.38, green: 0.78, blue: 0.34),
            Color(red: 0.98, green: 0.60, blue: 0.14),
            Color(red: 0.93, green: 0.27, blue: 0.24),

            Color(red: 0.26, green: 0.72, blue: 0.44),
            Color(red: 0.22, green: 0.54, blue: 0.98),
            Color(red: 0.68, green: 0.38, blue: 0.72),

            Color(red: 0.24, green: 0.60, blue: 0.98),
            Color(red: 0.16, green: 0.48, blue: 0.98),
            Color(red: 0.14, green: 0.44, blue: 0.98),
        ]
    )
}

private struct ClaudeStarburstShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.5
        let rays = 12
        var path = Path()

        let hubRadius = radius * 0.24
        path.addEllipse(in: CGRect(
            x: center.x - hubRadius,
            y: center.y - hubRadius,
            width: hubRadius * 2,
            height: hubRadius * 2
        ))

        for index in 0..<rays {
            let angle = (Double(index) / Double(rays)) * (.pi * 2) - .pi / 2 + 0.14
            let lengthFactor: CGFloat = index.isMultiple(of: 2) ? 0.96 : 0.78
            let tipDistance = radius * lengthFactor
            let baseHalfWidth = radius * 0.065
            let tipHalfWidth = radius * (index.isMultiple(of: 2) ? 0.105 : 0.085)

            let dx = CGFloat(cos(angle))
            let dy = CGFloat(sin(angle))
            let px = -dy
            let py = dx

            let start = CGPoint(x: center.x + dx * hubRadius * 0.6, y: center.y + dy * hubRadius * 0.6)
            let tip = CGPoint(x: center.x + dx * tipDistance, y: center.y + dy * tipDistance)

            let p1 = CGPoint(x: start.x + px * baseHalfWidth, y: start.y + py * baseHalfWidth)
            let p2 = CGPoint(x: tip.x + px * tipHalfWidth, y: tip.y + py * tipHalfWidth)
            let p3 = CGPoint(x: tip.x - px * tipHalfWidth, y: tip.y - py * tipHalfWidth)
            let p4 = CGPoint(x: start.x - px * baseHalfWidth, y: start.y - py * baseHalfWidth)

            path.move(to: p1)
            path.addLine(to: p2)
            path.addQuadCurve(
                to: p3,
                control: CGPoint(x: tip.x + dx * tipHalfWidth * 0.85, y: tip.y + dy * tipHalfWidth * 0.85)
            )
            path.addLine(to: p4)
            path.closeSubpath()
        }

        return path
    }
}

private struct AntigravityArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * side, y: oy + y * side)
        }

        var path = Path()
        // Outer apex down to right foot
        path.move(to: pt(0.50, 0.05))
        path.addCurve(to: pt(0.76, 0.48), control1: pt(0.64, 0.05), control2: pt(0.71, 0.25))
        path.addCurve(to: pt(0.95, 0.90), control1: pt(0.81, 0.70), control2: pt(0.90, 0.82))
        // Right foot rounded tip
        path.addCurve(to: pt(0.86, 0.94), control1: pt(0.99, 0.94), control2: pt(0.93, 0.98))
        // Inner arch up to center bridge
        path.addCurve(to: pt(0.50, 0.54), control1: pt(0.73, 0.84), control2: pt(0.65, 0.54))
        // Inner arch down to left foot
        path.addCurve(to: pt(0.14, 0.94), control1: pt(0.35, 0.54), control2: pt(0.27, 0.84))
        // Left foot rounded tip
        path.addCurve(to: pt(0.05, 0.90), control1: pt(0.07, 0.98), control2: pt(0.01, 0.94))
        // Left leg back up to apex
        path.addCurve(to: pt(0.24, 0.48), control1: pt(0.10, 0.82), control2: pt(0.19, 0.70))
        path.addCurve(to: pt(0.50, 0.05), control1: pt(0.29, 0.25), control2: pt(0.36, 0.05))
        path.closeSubpath()
        return path
    }
}
