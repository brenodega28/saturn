import SaturnCore
import SaturnUI
import SwiftUI

enum BackgroundJobsText {
    static func summary(count: Int) -> String {
        count == 1 ? "Running 1 background job" : "Running \(count) background jobs"
    }

    static func tooltip(count: Int) -> String {
        count == 1 ? "1 background job running" : "\(count) background jobs running"
    }

    static func elapsed(from start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        return "\(seconds / 60)m \(seconds % 60)s"
    }
}

struct BackgroundJobsRow: View {
    let jobs: [LiveBackgroundJob]
    var fixedNow: Date? = nil
    @State private var isExpanded: Bool

    init(jobs: [LiveBackgroundJob], isExpanded: Bool = false, fixedNow: Date? = nil) {
        self.jobs = jobs
        self.fixedNow = fixedNow
        _isExpanded = State(initialValue: isExpanded)
    }

    var body: some View {
        if !jobs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header
                if isExpanded {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(jobs, id: \.id) { job in
                                BackgroundJobLine(job: job, now: fixedNow ?? context.date)
                            }
                        }
                        .padding(EdgeInsets(top: 2, leading: 12, bottom: 10, trailing: 12))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.fill, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Tokens.hair))
            .accessibilityElement(children: .contain)
        }
    }

    private var header: some View {
        let label = BackgroundJobsText.summary(count: jobs.count)
        return Button {
            withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Tokens.text3)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.text2)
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

private struct BackgroundJobLine: View {
    let job: LiveBackgroundJob
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(job.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(BackgroundJobsText.elapsed(from: job.startedAt, now: now))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Tokens.text3)
                    .fixedSize()
            }
            if let command = job.command {
                Text(command)
                    .font(Tokens.mono(11))
                    .foregroundStyle(Tokens.text2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.leading, 18)
        .accessibilityElement(children: .combine)
    }
}

struct BackgroundJobsBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Tokens.text2)
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 16)
                .background(Tokens.fill, in: Capsule())
                .overlay(Capsule().strokeBorder(Tokens.hair))
                .fixedSize()
                .help(BackgroundJobsText.tooltip(count: count))
                .accessibilityLabel(BackgroundJobsText.tooltip(count: count))
        }
    }
}
