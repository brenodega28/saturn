#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

struct EvalSuiteTab: View {
    @Bindable var model: EvalSuiteModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let message = model.errorMessage { EvalNote(text: message, isError: true) }
                picker
                if model.activeRunID != nil {
                    EvalProgressView(run: model.liveRun) { Task { await model.cancel() } }
                }
                results
            }
            .padding(.trailing, 4)
            .padding(.bottom, 12)
        }
        .sheet(isPresented: estimateBinding) {
            if let estimate = model.estimate {
                EvalEstimateSheet(
                    estimate: estimate, caseCount: model.selection.selectedIDs.count, repeats: model.repeats,
                    confirm: { Task { await model.confirmRun() } }, cancel: { model.dismissEstimate() }
                )
            }
        }
        .task {
            await model.loadCases()
            await model.loadHistory()
        }
        .onDisappear { model.stopPolling() }
    }

    private var estimateBinding: Binding<Bool> {
        Binding(get: { model.estimate != nil }, set: { if !$0 { model.dismissEstimate() } })
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 10) {
            EvalSectionTitle("Cases") {
                Button("Select all") { model.edit { $0.selectAll() } }
                Button("None") { model.edit { $0.selectNone() } }
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            if model.selection.cases.isEmpty {
                Text("No eval cases found. Add some under evals/cases in the Saturn repo.")
                    .font(.system(size: 12.5)).foregroundStyle(Tokens.text2)
            }
            ForEach(model.selection.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(EvalFormat.title(group.kind)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Button("All") { model.edit { $0.selectAll(kind: group.kind) } }
                        Button("None") { model.edit { $0.selectNone(kind: group.kind) } }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    ForEach(group.cases) { item in
                        Toggle(isOn: Binding(get: { model.selection.selected.contains(item.id) }, set: { _ in model.edit { $0.toggle(item.id) } })) {
                            HStack {
                                Text(item.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(EvalFormat.dollars(item.baselineCostUSD)).foregroundStyle(Tokens.text3).monospacedDigit()
                            }
                        }
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))
                    }
                }
            }
            HStack(spacing: 12) {
                Stepper("Repeats: \(model.repeats)", value: $model.repeats, in: 1...10)
                    .font(.system(size: 12.5))
                Text("\(model.selection.selectedIDs.count) selected")
                    .font(.system(size: 12)).foregroundStyle(Tokens.text2)
                Spacer()
                Button {
                    Task { await model.requestEstimate() }
                } label: {
                    if model.phase == .estimating { ProgressView().controlSize(.small) } else { Text("Run…") }
                }
                .buttonStyle(PillButtonStyle(.primary, height: 28))
                .disabled(!model.canRun)
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
        .disabled(model.activeRunID != nil)
    }

    @ViewBuilder
    private var results: some View {
        if model.activeRunID == nil, let run = model.displayedRun {
            VStack(alignment: .leading, spacing: 14) {
                EvalSectionTitle("Results") { historyPicker(selected: run.runID) }
                EvalResultsView(run: run, comparison: model.comparison)
                exportCard
            }
        } else if model.activeRunID == nil {
            EmptyState("No suite runs yet", message: "Pick cases and press Run… to measure the pipeline.")
                .frame(minHeight: 160)
        }
    }

    private func historyPicker(selected: String) -> some View {
        Picker("Run", selection: Binding(get: { selected }, set: { model.viewedRunID = $0 })) {
            ForEach(model.history) { run in
                Text("\(run.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(run.state.rawValue)").tag(run.runID)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 280)
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            EvalSectionTitle("Export to docs/evals…")
            HStack(spacing: 10) {
                TextField("Version", text: $model.exportVersion).frame(width: 120)
                TextField("Repo path", text: $model.exportRepoPath)
                Button {
                    Task { await model.export() }
                } label: {
                    if model.isExporting { ProgressView().controlSize(.small) } else { Text("Export to docs/evals…") }
                }
                .buttonStyle(PillButtonStyle(height: 28))
                .font(.system(size: 12))
                .disabled(model.isExporting || model.exportVersion.isEmpty || model.exportRepoPath.isEmpty || model.displayedRun?.state == .running)
            }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12.5))
            if let exported = model.exported {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Written, not committed:").font(.system(size: 11.5)).foregroundStyle(Tokens.text2)
                    ForEach([exported.indexPath, exported.resultsPath, exported.versionsIndexPath], id: \.self) { path in
                        Text(path).font(Tokens.mono(11.5)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
        .padding(14)
        .card(cornerRadius: 14)
    }
}
#endif
