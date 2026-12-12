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
