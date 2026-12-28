#if DEBUG
import Charts
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalMetricsTab: View {
    @Bindable var model: EvalMetricsModel
    @State private var exportMessage: String?

    var body: some View {
        let board = model.board
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                filterBar
                if let message = model.errorMessage { EvalNote(text: message, isError: true) }
                if board.isEmpty && !model.isLoading {
                    EmptyState("No runs in this range", message: "Pick a wider date range or another project.")
                        .frame(minHeight: 220)
                } else {
                    tiles(board.headline)
                    trend(board.weeks)
                    projectTable(board)
                    configTable(board.configs)
                }
            }
            .padding(.trailing, 4)
            .padding(.bottom, 12)
        }
        .task(id: model.query) { await model.load() }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("Project", selection: $model.project) {
                Text("All projects").tag(EvalProjectKey?.none)
                ForEach(model.knownProjects) { option in
                    Text(option.title).tag(Optional(option.key))
                }
            }
            .frame(maxWidth: 240)
            Picker("Range", selection: $model.range) {
                ForEach(EvalDateRange.allCases) { Text($0.title).tag($0) }
            }
            .frame(maxWidth: 170)
            if model.range == .custom {
                DatePicker("From", selection: $model.since, displayedComponents: .date)
                DatePicker("To", selection: $model.until, displayedComponents: .date)
            }
            if model.isLoading { ProgressView().controlSize(.small) }
            Spacer(minLength: 8)
            if let exportMessage {
                Text(exportMessage).font(.system(size: 11.5)).foregroundStyle(Tokens.text2).lineLimit(1)
            }
            Button("Export HTML…", action: exportHTML)
                .buttonStyle(PillButtonStyle(height: 28))
                .font(.system(size: 12))
                .disabled(model.reports.isEmpty)
        }
        .labelsHidden()
        .font(.system(size: 12.5))
    }

    private func tiles(_ headline: EvalHeadline) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            EvalStatTile(title: "Runs", value: "\(headline.runs)", detail: "\(headline.approved) merged · \(headline.outcomes.closed) closed · \(headline.outcomes.failed) failed")
            EvalStatTile(title: "First-try rate", value: EvalFormat.percent(headline.firstTryRate))
            EvalStatTile(title: "Rework rate", value: EvalFormat.percent(headline.reworkRate))
            EvalStatTile(title: "Check-fail-first", value: EvalFormat.percent(headline.checkFailFirstRate))
            EvalStatTile(title: "Sent back", value: EvalFormat.percent(headline.sentBackRate))
            EvalStatTile(title: "Cost", value: EvalFormat.dollars(headline.costUSD))
            EvalStatTile(title: "Cost per approved", value: EvalFormat.dollars(headline.costPerApprovedUSD))
            EvalStatTile(title: "Median to merge", value: EvalFormat.minutes(headline.medianMinutesToMerge), detail: "\(headline.userInterventions) interventions")
        }
    }

    private func trend(_ weeks: [EvalWeekMetrics]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            EvalSectionTitle("Weekly trend")
            Chart {
                ForEach(weeks) { week in
                    if let rate = week.firstTryRate {
                        LineMark(x: .value("Week", week.start), y: .value("Rate", rate), series: .value("Series", "First try"))
                            .foregroundStyle(by: .value("Series", "First try"))
                        PointMark(x: .value("Week", week.start), y: .value("Rate", rate))
                            .foregroundStyle(by: .value("Series", "First try"))
                    }
                    if let rate = week.reworkRate {
                        LineMark(x: .value("Week", week.start), y: .value("Rate", rate), series: .value("Series", "Rework"))
                            .foregroundStyle(by: .value("Series", "Rework"))
                        PointMark(x: .value("Week", week.start), y: .value("Rate", rate))
                            .foregroundStyle(by: .value("Series", "Rework"))
                    }
                }
            }
            .chartForegroundStyleScale(["First try": Tokens.done, "Rework": Tokens.caution])
            .chartYScale(domain: 0...1)
            .chartYAxis { AxisMarks(values: [0, 0.25, 0.5, 0.75, 1]) { value in
                AxisGridLine()
                AxisValueLabel { if let rate = value.as(Double.self) { Text(EvalFormat.percent(rate)) } }
            } }
            .frame(height: 170)
            .accessibilityLabel("First-try and rework rate by week")
        }
        .padding(14)
        .card(cornerRadius: 14)
    }

    private func projectTable(_ board: EvalMetricsBoard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            EvalSectionTitle("By project")
            EvalTableRow {
                EvalCell("Project", width: nil, alignment: .leading, muted: true)
                EvalCell("Runs", muted: true)
                EvalCell("First try", muted: true)
                EvalCell("Rework", muted: true)
                EvalCell("Closed / failed", width: 96, muted: true)
                EvalCell("Cost", muted: true)
                EvalCell("$ / approved", width: 90, muted: true)
                EvalCell("Median", muted: true)
            }
            ForEach(board.projects) { row in
                EvalTableRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.metrics.name).lineLimit(1)
                        Text(row.machine.name).font(.system(size: 11)).foregroundStyle(Tokens.text3).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    EvalCell("\(row.metrics.runs)")
                    EvalCell(EvalFormat.percent(row.metrics.firstTryRate))
                    EvalCell(EvalFormat.percent(row.metrics.reworkRate))
                    EvalCell("\(row.metrics.outcomes.closed) / \(row.metrics.outcomes.failed)", width: 96)
                    EvalCell(EvalFormat.dollars(row.metrics.costUSD))
                    EvalCell(EvalFormat.dollars(row.metrics.costPerApprovedUSD), width: 90)
                    EvalCell(EvalFormat.minutes(row.metrics.medianMinutesToMerge))
                }
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }

    private func configTable(_ configs: [EvalConfigMetrics]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            EvalSectionTitle("By config tag")
            EvalTableRow {
                EvalCell("Config", width: nil, alignment: .leading, muted: true)
                EvalCell("Runs", muted: true)
                EvalCell("First try", muted: true)
                EvalCell("Rework", muted: true)
                EvalCell("$ / approved", width: 90, muted: true)
                EvalCell("Median", muted: true)
            }
            ForEach(configs, id: \.label) { config in
                EvalTableRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(config.label).lineLimit(1)
                        if let models = config.configTag?.models, !models.isEmpty {
                            Text(models.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))
                                .font(.system(size: 11)).foregroundStyle(Tokens.text3).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    EvalCell("\(config.runs)")
                    EvalCell(EvalFormat.percent(config.firstTryRate))
                    EvalCell(EvalFormat.percent(config.reworkRate))
                    EvalCell(EvalFormat.dollars(config.costPerApprovedUSD), width: 90)
                    EvalCell(EvalFormat.minutes(config.medianMinutesToMerge))
                }
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }

    private func exportHTML() {
        do {
            if let url = try EvalFileExport.saveHTML(model.exportHTML, suggestedName: "saturn-metrics.html") {
                exportMessage = "Saved \(url.lastPathComponent)"
            }
        } catch {
            exportMessage = error.localizedDescription
        }
    }
}

struct EvalNote: View {
    let text: String
    var isError = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle" : "info.circle").foregroundStyle(isError ? Tokens.caution : Tokens.text2)
            Text(text).font(.system(size: 12.5)).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(isError ? Tokens.cautionBackground : Tokens.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
#endif
