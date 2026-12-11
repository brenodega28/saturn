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
                ClaudeMark.shape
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

private enum ClaudeMark {
    // Path from the simple-icons `claude` icon (CC0): https://github.com/simple-icons/simple-icons/blob/develop/icons/claude.svg
    static let shape = SVGPathShape(
        "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z",
        viewBox: CGRect(x: 0, y: 0, width: 24, height: 24)
    )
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
