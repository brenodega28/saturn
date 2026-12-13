import AppKit
import SaturnCore
import SaturnUI
import SwiftUI

struct CriteriaSection: View {
    let criteria: [CriterionLine]
    @State private var expanded: Set<String>

    init(criteria: [CriterionLine], expanded: Set<String> = []) {
        self.criteria = criteria
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Acceptance criteria") {
                if !criteria.isEmpty {
                    Text("\(criteria.filter { $0.status == .pass }.count)/\(criteria.count)").fontWeight(.regular).foregroundStyle(Tokens.text3)
                }
            }
            if criteria.isEmpty {
                Text("The spec has no criteria yet.").font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
            } else {
                VStack(spacing: 0) {
                    ForEach(criteria) { line in
                        CriterionRow(line: line, isOpen: expanded.contains(line.id)) { toggle(line.id) }
                    }
                }
                .padding(.vertical, 4)
                .sideCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Acceptance criteria")
    }

    private func toggle(_ id: String) {
        if !expanded.insert(id).inserted { expanded.remove(id) }
    }
}

struct CriterionRow: View {
    let line: CriterionLine
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        let evidence = line.evidence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        VStack(alignment: .leading, spacing: 6) {
            HoverRow(radius: 0, action: toggle) {
                HStack(alignment: .top, spacing: 10) {
                    Text(line.status.mark)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Self.color(line.status))
                        .frame(width: 18, height: 18)
                        .background(Self.background(line.status), in: Circle())
                        .accessibilityHidden(true)
                    Text(line.criterion)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .accessibilityLabel("\(line.status.title): \(line.criterion)")
            .accessibilityValue(isOpen ? "expanded" : "collapsed")
            if isOpen {
                Text(evidence.isEmpty ? "No evidence yet." : evidence)
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.text2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 0, leading: 40, bottom: 8, trailing: 12))
            }
        }
    }

    static func color(_ status: CriterionLine.Status) -> Color {
        switch status {
        case .pass: Tokens.done
        case .fail: Tokens.stuck
        case .notVerified: Tokens.need
        case .pending: Tokens.text3
        }
    }

    static func background(_ status: CriterionLine.Status) -> Color {
        switch status {
        case .pass: Tokens.doneBackground
        case .fail: Tokens.stuckBackground
        case .notVerified: Tokens.need.opacity(0.15)
        case .pending: Tokens.fill
        }
    }
}

struct LiveWorkersSection: View {
    let workers: [WorkerLine]
    let hasPlanned: Bool
    var open: (Int64) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Workers") {
                if !workers.isEmpty { Text("\(workers.count)").fontWeight(.regular).foregroundStyle(Tokens.text3) }
            }
            if workers.isEmpty {
                Text(hasPlanned ? "No workers running." : "No workers yet")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.text2)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 0) {
                        ForEach(workers) { worker in
                            LiveWorkerRow(worker: worker, now: context.date) { open(worker.id) }
                        }
                    }
                }
                .padding(.vertical, 4)
                .sideCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workers")
    }
}

struct LiveWorkerRow: View {
    let worker: WorkerLine
    let now: Date
    let action: () -> Void

    var body: some View {
        HoverRow(radius: 0, action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(worker.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.text).lineLimit(1)
                    Text(worker.model).font(.system(size: 11.5)).foregroundStyle(Tokens.text3).lineLimit(1)
                    Spacer(minLength: 4)
                    if worker.state == .working { ProgressView().controlSize(.mini) }
                    Text(WorkerRow.label(worker.state)).font(.system(size: 11.5)).foregroundStyle(WorkerRow.color(worker.state))
                }
                if let command = worker.command {
                    Text(command)
                        .font(Tokens.mono(11))
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(Self.stats(worker, now: now)).font(.system(size: 11.5)).foregroundStyle(Tokens.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .accessibilityLabel("\(worker.name), \(worker.model), \(WorkerRow.label(worker.state))")
    }

    static func stats(_ worker: WorkerLine, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(worker.startedAt)))
        let elapsed = seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(seconds / 60)m \(seconds % 60)s"
        let cost = worker.costUSD.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        return "\(elapsed) · \(cost)"
    }
}

struct FileChangesSection: View {
    static let fileLimit = 8

    let changes: [FileChange]
    let open: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Changes") {
                if !changes.isEmpty {
                    Text("+\(changes.reduce(0) { $0 + $1.added }.formatted())").font(Tokens.mono(12, weight: .medium)).foregroundStyle(Tokens.done)
                    Text("−\(changes.reduce(0) { $0 + $1.deleted }.formatted())").font(Tokens.mono(12, weight: .medium)).foregroundStyle(Tokens.danger)
                    Text("· \(changes.count) file\(changes.count == 1 ? "" : "s")").fontWeight(.regular).foregroundStyle(Tokens.text3)
                }
            }
            if changes.isEmpty {
                Text("No changes yet.").font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
            } else {
                VStack(spacing: 0) {
                    ForEach(changes.prefix(Self.fileLimit)) { change in
                        HoverRow(radius: 0, action: { open(change.path) }) {
                            HStack(spacing: 8) {
                                Text(change.path)
                                    .font(Tokens.mono(11.5))
                                    .foregroundStyle(Tokens.text)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text("+\(change.added)").font(Tokens.mono(11)).foregroundStyle(Tokens.done)
                                Text("−\(change.deleted)").font(Tokens.mono(11)).foregroundStyle(Tokens.danger)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                        }
                        .help(change.path)
                        .accessibilityLabel("Open diff of \(change.path), \(change.added) added, \(change.deleted) removed")
                    }
                    if changes.count > Self.fileLimit {
                        HoverRow(radius: 0, action: { open(nil) }) {
                            Text("\(changes.count - Self.fileLimit) more")
                                .font(.system(size: 12))
                                .foregroundStyle(Tokens.link)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                        }
                        .accessibilityLabel("Show all \(changes.count) files in Changes")
                    }
                }
                .padding(.vertical, 4)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .sideCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changes")
    }
}

struct TaskChecksSection: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let pins: [Pin]
    let checks: ChatChecks
    let screenshots: [Evidence]
    let openPin: () -> Void
    let openRun: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Checks") {
                Spacer(minLength: 4)
                Text(ChecksRow.summary(checks.state)).fontWeight(.medium).foregroundStyle(ChecksRow.color(checks.state))
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(pins) { pin in
                    PinLine(pin: pin, action: openPin)
                }
                ForEach(checks.rows) { row in CheckLine(row: row) }
                if pins.isEmpty && checks.rows.isEmpty {
                    Text(ChecksRow.note(checks.state))
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                if !screenshots.isEmpty {
                    ScreenshotStrip(screenshots: screenshots)
                        .hairlineAbove(!pins.isEmpty || !checks.rows.isEmpty)
                }
                if let openRun {
                    LinkButton(title: "Open run details →", label: "Open run details", action: openRun)
                        .padding(EdgeInsets(top: 6, leading: 12, bottom: 8, trailing: 12))
                        .hairlineAbove()
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideCard()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Checks")
    }
}

struct PinLine: View {
    let pin: Pin
    let action: () -> Void

    var body: some View {
        HoverRow(radius: 0, action: action) {
            HStack(spacing: 10) {
                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Tokens.need).frame(width: 16).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pin.title).font(.system(size: 12.5)).foregroundStyle(Tokens.text).lineLimit(1)
                    Text("\(pin.file):\(pin.lineLabel)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 4)
                Text("Open").font(.system(size: 11.5)).foregroundStyle(Tokens.need)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
        }
        .accessibilityLabel("Open pin: \(pin.title)")
    }
}

struct ScreenshotStrip: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let screenshots: [Evidence]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(screenshots) { item in
                    let url = workspace.localURL(forEvidence: item)
                    Button { NSWorkspace.shared.open(url) } label: {
                        thumbnail(url).overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Tokens.hair))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(item.title) full size")
                    .accessibilityLabel("Open screenshot \(item.title) full size")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder
    private func thumbnail(_ url: URL) -> some View {
        if let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFill().frame(width: 96, height: 64).clipShape(.rect(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: "photo").frame(width: 96, height: 64).background(Tokens.fill, in: .rect(cornerRadius: 6, style: .continuous))
        }
    }
}
