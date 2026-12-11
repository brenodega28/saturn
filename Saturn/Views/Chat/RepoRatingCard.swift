import SaturnCore
import SaturnUI
import SwiftUI

struct RepoRatingCard: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let card: ChatMessage
    let task: Chat
    let project: Project

    var body: some View {
        if let rating = card.repoRating {
            RepoRatingCardView(rating: rating, project: project, actions: actions)
        } else {
            Text("Saturn couldn’t read this rating.").font(.system(size: 13)).foregroundStyle(Theme.secondaryText)
        }
    }

    private var actions: RatingActions {
        RatingActions(
            rerateKey: ActionKey.rerate(task),
            rerate: { [task] in workspace.rerateRepo(task) },
            start: { ratingID, fixIDs in await workspace.startFixChats(ratingID: ratingID, fixIDs: fixIDs) },
            openChat: { workspace.openChat(id: $0) },
            loadReport: { await workspace.repoRatingDetail($0) }
        )
    }
}

struct RatingActions {
    var rerateKey = "rerate"
    var rerate: () -> Void = {}
    var start: (Int64, [String]) async -> Void = { _, _ in }
    var openChat: (Int64) -> Void = { _ in }
    var loadReport: (Int64) async -> RepoRatingDetail? = { _ in nil }
}

struct RepoRatingCardView: View {
    let rating: RepoRatingPayload
    let project: Project
    var actions = RatingActions()
    @State var unpicked: Set<String> = []
    @State private var starting: Set<String> = []
    @State private var report: RepoRatingDetail?
    @State private var isLoadingReport = false

    var body: some View {
        let picked = Set(rating.fixes.map(\.id)).subtracting(unpicked)
        let projection = rating.projection(picked: picked)
        VStack(spacing: 0) {
            RatingHeader(rating: rating, project: project)
            Divider().overlay(Tokens.hair)
            HStack(alignment: .top, spacing: 26) {
                RatingSummary(rating: rating, projection: projection)
                    .frame(width: 200)
                CategoryBars(categories: rating.categories, projection: projection)
            }
            .padding(EdgeInsets(top: 20, leading: 22, bottom: 18, trailing: 22))
            if !rating.fixes.isEmpty {
                Divider().overlay(Tokens.hair)
                fixList(picked: picked)
            }
            Divider().overlay(Tokens.hair)
            footer(picked: picked, projection: projection)
        }
        .background(Tokens.card)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Tokens.hair2))
        .shadow(color: Tokens.shadow.opacity(0.5), radius: 25, y: 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Repo rating for \(project.name)")
        .sheet(item: $report) { detail in
            RatingReportSheet(detail: detail, project: project)
        }
    }

    private func fixList(picked: Set<String>) -> some View {
        let allPicked = picked.count == rating.fixes.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("How to raise it").font(.system(size: 13.5, weight: .semibold))
                Text("\(rating.fixes.count) fix\(rating.fixes.count == 1 ? "" : "es") · ordered by points")
                    .font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
                Button(allPicked ? "Clear all" : "Pick all") {
                    unpicked = allPicked ? Set(rating.fixes.map(\.id)) : []
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.link)
            }
            .padding(EdgeInsets(top: 14, leading: 22, bottom: 8, trailing: 22))
            VStack(spacing: 2) {
                ForEach(rating.fixes) { fix in
                    FixRow(
                        fix: fix, categoryName: rating.categoryName(fix.category), isPicked: picked.contains(fix.id),
                        startedChat: rating.started[fix.id], isStarting: starting.contains(fix.id),
                        toggle: { toggle(fix.id) },
                        start: { start([fix.id]) },
                        open: actions.openChat
                    )
                }
            }
            .padding(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
        }
    }

    private func footer(picked: Set<String>, projection: RatingProjection) -> some View {
        let unstarted = rating.fixes.map(\.id).filter { picked.contains($0) && rating.started[$0] == nil }
        return HStack(spacing: 10) {
            if !rating.fixes.isEmpty {
                Text("With \(picked.count) picked: \(Text("\(rating.score) → \(projection.potential)").bold().foregroundStyle(Tokens.text))")
                    .foregroundStyle(Tokens.text2)
                    .font(.system(size: 13))
            }
            Spacer(minLength: 0)
            ActionButton(key: actions.rerateKey, action: actions.rerate) {
                Label("Re-rate", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(RatingPillStyle())
            .help("Run /rate-repo again in this chat")
            Button("Full report", action: openReport)
                .buttonStyle(RatingPillStyle())
                .disabled(isLoadingReport)
            if !rating.fixes.isEmpty {
                Button(unstarted.isEmpty ? "Pick fixes" : "Fix \(unstarted.count) with agent\(unstarted.count == 1 ? "" : "s")") {
                    start(unstarted)
                }
                .buttonStyle(RatingPillStyle(isPrimary: true))
                .disabled(unstarted.isEmpty || !starting.isEmpty)
                .help("Start a new chat for each picked fix, with its prompt")
            }
        }
        .padding(EdgeInsets(top: 14, leading: 22, bottom: 14, trailing: 22))
        .background(Tokens.side)
    }

    private func toggle(_ id: String) {
        if unpicked.remove(id) == nil { unpicked.insert(id) }
    }

    private func start(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        starting.formUnion(ids)
        Task {
            await actions.start(rating.ratingId, ids)
            starting.subtract(ids)
        }
    }

    private func openReport() {
        isLoadingReport = true
        Task {
            report = await actions.loadReport(rating.ratingId)
            isLoadingReport = false
        }
    }
}

extension RepoRatingDetail: @retroactive Identifiable {
    public var id: Int64 { ratingId }
}

enum RatingStyle {
    static let gaugeGradient = [Color(hex: 0xA99BFF), Color(hex: 0x8EC5FF), Color(hex: 0x4FD1C5)]
    static let gain = Color(hex: 0x8EC5FF).opacity(0.28)

    static func color(_ band: String) -> Color {
        switch RatingBand(title: band) {
        case .excellent: Tokens.done
        case .good: Tokens.accent
        case .fair: Tokens.build
        case .hard, nil: Tokens.stuck
        }
    }

    static func color(_ category: RatedCategory) -> Color {
        if category.points >= category.max { return Tokens.done }
        return Double(category.points) / Double(max(category.max, 1)) < 0.65 ? Tokens.build : Tokens.accent
    }

    static func took(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min\(seconds % 60 == 0 ? "" : " \(seconds % 60) s")"
    }

    static func rated(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    static func delta(_ delta: Int) -> String {
        delta > 0 ? "+\(delta)" : delta < 0 ? "−\(-delta)" : "±0"
    }
}

private struct RatingHeader: View {
    let rating: RepoRatingPayload
    let project: Project

    var body: some View {
        HStack(spacing: 10) {
            Text("/rate-repo")
                .font(Tokens.mono(12))
                .foregroundStyle(Tokens.accent)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Tokens.selection, in: .rect(cornerRadius: 6, style: .continuous))
            Text("Agent readiness").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 6) {
                ProjectTile(project: project, size: 14)
                Text("\(project.name) · \(Text(location).font(Tokens.mono(12)))").font(.system(size: 13))
            }
            .foregroundStyle(Tokens.text2)
            .lineLimit(1)
            Spacer(minLength: 8)
            Text("Rated \(RatingStyle.rated(rating.createdAt)) · took \(RatingStyle.took(rating.durationSeconds))")
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text3)
                .lineLimit(1)
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18))
    }

    private var location: String {
        [rating.branch.isEmpty ? nil : rating.branch, rating.commit.isEmpty ? nil : rating.shortCommit]
            .compactMap(\.self).joined(separator: " @ ")
    }
}

private struct RatingSummary: View {
    let rating: RepoRatingPayload
    let projection: RatingProjection

    var body: some View {
        VStack(spacing: 10) {
            ScoreGauge(score: rating.score, potential: projection.potential, band: rating.band)
            if let delta = rating.delta, let previous = rating.previous {
                Label {
                    Text("\(RatingStyle.delta(delta)) since \(previous.createdAt.formatted(.dateTime.day().month(.abbreviated)))")
                } icon: {
                    Image(systemName: delta > 0 ? "arrow.up.right" : delta < 0 ? "arrow.down.right" : "arrow.right").font(.system(size: 11, weight: .bold))
                }
                .font(.system(size: 12.5))
                .foregroundStyle(delta > 0 ? Tokens.done : delta < 0 ? Tokens.stuck : Tokens.text2)
                .accessibilityIdentifier("ratingDelta")
            }
            caption
                .font(.system(size: 12))
                .foregroundStyle(Tokens.text2)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var caption: Text {
        guard !rating.fixes.isEmpty else { return Text(rating.summary) }
        let target = Text("\(projection.potential)").bold().foregroundStyle(Tokens.text)
        return Text("\(rating.summary) Fix the items below to reach \(target).")
    }
}

private struct ScoreGauge: View {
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

private struct GaugeArc: Shape {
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

private struct Tick: Shape {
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

private struct CategoryBars: View {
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

private struct CategoryBar: View {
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

private struct FixRow: View {
    let fix: RepoRatingFix.Summary
    let categoryName: String
    let isPicked: Bool
    let startedChat: Int64?
    let isStarting: Bool
    let toggle: () -> Void
    let start: () -> Void
    let open: (Int64) -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: toggle) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isPicked ? Tokens.accent : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isPicked ? Tokens.accent : Tokens.hair2, lineWidth: 1.5))
                    .overlay {
                        if isPicked {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Tokens.primaryForeground)
                        }
                    }
                    .frame(width: 20, height: 20)
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Include: \(fix.title)")
            .accessibilityValue(isPicked ? "picked" : "not picked")
            .accessibilityAddTraits(.isToggle)
            Text("+\(fix.points)")
                .font(Tokens.mono(12, weight: .semibold))
                .foregroundStyle(Tokens.done)
                .padding(.horizontal, 8)
                .frame(minWidth: 38, minHeight: 24)
                .background(Tokens.doneBackground, in: Capsule())
            VStack(alignment: .leading, spacing: 4) {
                Text(fix.title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if !fix.detail.isEmpty {
                    Text(fix.detail).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    chip(Text(categoryName))
                    if !fix.effort.isEmpty {
                        chip(Text("\(Image(systemName: "clock")) \(fix.effort)"))
                    }
                    if !fix.where.isEmpty {
                        Text(fix.where).font(Tokens.mono(11)).foregroundStyle(Tokens.text3).lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action.padding(.top, 1)
        }
        .padding(10)
        .background(background, in: .rect(cornerRadius: 12, style: .continuous))
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var action: some View {
        if let startedChat {
            Button { open(startedChat) } label: {
                Label("Started", systemImage: "arrow.up.right").labelStyle(TrailingIconLabel())
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Tokens.build)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Tokens.buildBackground, in: Capsule())
            .help("Open the chat that is making this fix")
        } else {
            Button(isStarting ? "Starting…" : "Fix with agent", action: start)
                .buttonStyle(RatingPillStyle(compact: true))
                .disabled(isStarting)
                .help("Start a new chat whose first message is this fix’s prompt")
        }
    }

    private var background: Color {
        if isPicked { return Tokens.accent.opacity(0.05) }
        return isHovered ? Tokens.hover : .clear
    }

    private func chip(_ text: Text) -> some View {
        text.font(.system(size: 11))
            .foregroundStyle(Tokens.text2)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Tokens.fill, in: .rect(cornerRadius: 6, style: .continuous))
    }
}

private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.font(.system(size: 10, weight: .bold))
        }
    }
}

struct RatingPillStyle: ButtonStyle {
    var isPrimary = false
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: isPrimary ? .semibold : .regular))
            .foregroundStyle(isPrimary ? Tokens.primaryForeground : Tokens.text)
            .lineLimit(1)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(height: compact ? 28 : 32)
            .background(isPrimary ? Tokens.primaryBackground.opacity(configuration.isPressed ? 0.8 : 1) : (configuration.isPressed ? Tokens.hover : .clear), in: Capsule())
            .overlay { if !isPrimary { Capsule().strokeBorder(Tokens.hair2) } }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

struct RatingReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let detail: RepoRatingDetail
    let project: Project

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Full report").font(.system(size: 15, weight: .semibold))
                Text("\(project.name) · \(detail.score)/100 · \(detail.band)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.text2)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(RatingPillStyle(isPrimary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(EdgeInsets(top: 16, leading: 22, bottom: 14, trailing: 22))
            Divider().overlay(Tokens.hair)
            ScrollView {
                MarkdownText(text: detail.report ?? "", fontSize: 14)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
            }
        }
        .frame(minWidth: 620, idealWidth: 720, minHeight: 520, idealHeight: 680)
        .background(Tokens.raised)
    }
}
