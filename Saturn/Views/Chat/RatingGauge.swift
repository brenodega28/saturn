import SaturnCore
import SaturnUI
import SwiftUI

struct ScoreGauge: View {
    let score: Int
    let potential: Int
    let band: String

    private static let sweep = 0.75
    private static let thresholds = [40, 70, 85]

    var body: some View {
        ZStack {
            arc(to: 1).stroke(Tokens.fill2, style: StrokeStyle(lineWidth: 12, lineCap: .round))
            arc(from: fraction(score), to: fraction(potential)).stroke(RatingStyle.gain, style: StrokeStyle(lineWidth: 12, lineCap: .butt))
            arc(to: fraction(score)).stroke(gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round)).blur(radius: 3).opacity(0.45)
            arc(to: fraction(score)).stroke(gradient, style: StrokeStyle(lineWidth: 12, lineCap: .round))
            ForEach(Self.thresholds, id: \.self) { threshold in
                Tick(fraction: fraction(threshold)).stroke(Tokens.card, lineWidth: 2.5)
            }
            VStack(spacing: 4) {
                Text("\(score)").font(.system(size: 50, weight: .semibold)).tracking(-2).monospacedDigit()
                Text(band).font(.system(size: 13, weight: .semibold)).foregroundStyle(RatingStyle.color(band))
            }
            .offset(y: -6)
            HStack {
                Text("0")
                Spacer()
                Text("100")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Tokens.text3)
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: 180, height: 168)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Agent readiness \(score) out of 100, \(band)")
    }

    private var gradient: LinearGradient {
        LinearGradient(colors: RatingStyle.gaugeGradient, startPoint: .bottomLeading, endPoint: .topTrailing)
    }

    private func fraction(_ value: Int) -> Double { Double(min(max(value, 0), 100)) / 100 }

    private func arc(from start: Double = 0, to end: Double) -> some Shape {
        GaugeArc(start: start, end: end)
    }
}

struct GaugeArc: Shape {
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard end > start else { return path }
        let center = CGPoint(x: rect.midX, y: 90)
        path.addArc(center: center, radius: 72, startAngle: angle(start), endAngle: angle(end), clockwise: false)
        return path
    }

    private func angle(_ fraction: Double) -> Angle { .degrees(135 + 270 * fraction) }
}

struct Tick: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let angle = Angle.degrees(135 + 270 * fraction).radians
        let center = CGPoint(x: rect.midX, y: 90)
        var path = Path()
        path.move(to: CGPoint(x: center.x + 62 * cos(angle), y: center.y + 62 * sin(angle)))
        path.addLine(to: CGPoint(x: center.x + 82 * cos(angle), y: center.y + 82 * sin(angle)))
        return path
    }
}

struct CategoryBars: View {
    let categories: [RatedCategory]
    let projection: RatingProjection

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Where the points come from")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .padding(.bottom, 4)
            ForEach(categories) { category in
                CategoryBar(category: category, gain: projection.gain(in: category.id))
            }
            HStack(spacing: 14) {
                legend(LinearGradient(colors: [Color(hex: 0x8EC5FF), Color(hex: 0x4FD1C5)], startPoint: .leading, endPoint: .trailing), "Today")
                legend(RatingStyle.gain, "With the fixes you picked")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Tokens.text3)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legend(_ style: some ShapeStyle, _ title: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(style).frame(width: 14, height: 6)
            Text(title)
        }
    }
}

struct CategoryBar: View {
    let category: RatedCategory
    let gain: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(category.name).font(.system(size: 13)).lineLimit(1).frame(width: 150, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Tokens.fill)
                    Rectangle().fill(RatingStyle.gain).frame(width: width * share(category.points + gain))
                    Capsule().fill(RatingStyle.color(category)).frame(width: width * share(category.points))
                }
                .clipShape(Capsule())
                .animation(.snappy(duration: 0.2), value: gain)
            }
            .frame(height: 6)
            Text("\(Text("\(category.points)").foregroundStyle(Tokens.text))/\(category.max)")
                .foregroundStyle(Tokens.text3)
                .font(Tokens.mono(12))
                .frame(width: 52, alignment: .trailing)
        }
        .frame(height: 30)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(category.name): \(category.points) of \(category.max)\(gain > 0 ? ", \(gain) more with the picked fixes" : "")")
    }

    private func share(_ points: Int) -> CGFloat {
        CGFloat(min(max(points, 0), category.max)) / CGFloat(max(category.max, 1))
    }
}
