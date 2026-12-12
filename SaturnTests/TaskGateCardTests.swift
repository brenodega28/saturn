import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct TaskGateCardTests {
    let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "delivery", status: .waitingOnYou, startedAt: .now, title: "Tidy the footer links", baseBranch: "main")

    @Test func outcomeRowsSayWhatHappened() {
        #expect(row(.accepted).label == "Accepted")
        #expect(row(.sentBack).label == "Sent back")
    }

    @Test func threadItemIdUsesRunAndStep() {
        #expect(RequestThread.Item.taskGate(taskId: 5, runId: 7, stepId: 30).id == "task-gate-7-30")
    }

    @Test func rendersTheLiveCardAndOutcomesInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = VStack(alignment: .leading, spacing: 18) {
                TaskGateCardContent(title: "Gate findings need your decision", detail: "New dependency: stripe@14.2.0", run: run, resolve: { _ in })
                row(.accepted)
                row(.sentBack)
            }
            .frame(width: 640)
            let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
            renderer.scale = 2
            var image: CGImage?
            NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
            #expect(try #require(image).height > 80)
        }
    }

    func row(_ state: TaskGateState) -> TaskGateOutcomeRow {
        TaskGateOutcomeRow(title: "Tidy the footer links", state: state, openTask: {})
    }
}
