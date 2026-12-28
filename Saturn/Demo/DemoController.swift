#if DEBUG
import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class DemoController {
    static let shared = DemoController()

    private(set) var isRecording = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let stopPanel = DemoStopPanel()

    func start(model: AppModel) {
        guard !isRecording else { return }
        isRecording = true
        let driver = DemoDriver(model: model)
        stopPanel.show(startedAt: .now) { [weak self] in self?.stop() }
        task = Task { [weak self] in
            let outcome = await driver.run()
            self?.finish(outcome, model: model)
        }
    }

    func stop() {
        task?.cancel()
    }

    private func finish(_ outcome: DemoOutcome, model: AppModel) {
        stopPanel.hide()
        task = nil
        isRecording = false
        switch outcome {
        case .merged(let movie):
            reveal(movie)
        case .stopped(let movie):
            reveal(movie)
        case .failed(let step, let reason, let movie):
            let saved = movie.map { "\n\nThe recording so far was saved to \($0.path)." } ?? ""
            model.alert = AppAlert(title: "The demo stopped at “\(step)”", message: reason + saved)
        }
    }

    private func reveal(_ movie: URL?) {
        guard let movie else { return }
        NSWorkspace.shared.activateFileViewerSelecting([movie])
    }
}
#endif
