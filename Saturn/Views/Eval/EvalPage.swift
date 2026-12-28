#if DEBUG
import SaturnCore
import SaturnUI
import SwiftUI

enum EvalTab: String, CaseIterable, Identifiable {
    case metrics
    case suite

    var id: Self { self }
    var title: String { self == .metrics ? "Metrics" : "Suite" }
}

struct EvalPage: View {
    @State private var tab: EvalTab
    @State private var metrics: EvalMetricsModel
    @State private var suite: EvalSuiteModel
    @State private var progressToken: UUID?

    init(backend: any EvalBackend, tab: EvalTab = .metrics) {
        _tab = State(initialValue: tab)
        _metrics = State(initialValue: EvalMetricsModel(backend: backend))
        _suite = State(initialValue: EvalSuiteModel(backend: backend))
    }

    init(metrics: EvalMetricsModel, suite: EvalSuiteModel, tab: EvalTab) {
        _tab = State(initialValue: tab)
        _metrics = State(initialValue: metrics)
        _suite = State(initialValue: suite)
    }

    var body: some View {
        AppScreen(title: "Eval", subtitle: "Production metrics and the eval suite · Debug builds only") {
            Picker("Tab", selection: $tab) {
                ForEach(EvalTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
        } content: {
            switch tab {
            case .metrics: EvalMetricsTab(model: metrics)
            case .suite: EvalSuiteTab(model: suite)
            }
        }
        .onAppear { subscribeToProgress() }
        .onDisappear { unsubscribeFromProgress() }
    }
}

private extension EvalPage {
    func subscribeToProgress() {
        guard progressToken == nil else { return }
        let model = suite
        progressToken = EvalProgressRelay.shared.subscribe { model.receive($0) }
    }

    func unsubscribeFromProgress() {
        guard let progressToken else { return }
        EvalProgressRelay.shared.unsubscribe(progressToken)
        self.progressToken = nil
    }
}

struct EvalPageHost: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        EvalPage(backend: model.evalBackend)
    }
}
#endif
