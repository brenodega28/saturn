import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct TaskApprovalCardTests {
    let run = Run(id: 7, projectId: 1, taskId: 5, workflow: "small-task", status: .waitingOnYou, startedAt: .now, title: "Tidy the footer links", baseBranch: "main")

    @Test func outcomeRowsSayWhatHappened() {
        #expect(row(.approved(merged: true, error: nil)).label == "Approved · merged")
        #expect(row(.approved(merged: false, error: "Merge conflict")).label == "Merge failed: Merge conflict")
        #expect(row(.approved(merged: false, error: nil)).label == "Approved · merging…")
        #expect(row(.changesRequested).label == "Changes requested")
    }

    @Test func rendersTheLiveAndResolvedCardsInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = VStack(alignment: .leading, spacing: 18) {
                TaskApprovalLiveCard(
                    taskTitle: "Tidy the footer links", run: run, title: "You approve",
                    detail: "Approve “Tidy the footer links” or send it back with changes.", openTask: {}, reload: {}
                )
                row(.approved(merged: true, error: nil))
                row(.approved(merged: false, error: "Merge conflict in package-lock.json"))
                row(.changesRequested)
            }
            .frame(width: 640)
            let image = try #require(render(view, scheme: scheme))
            save(image, name: "task-approval-\(scheme == .dark ? "dark" : "light")")
        }
    }

    func row(_ state: TaskApprovalState) -> TaskApprovalOutcomeRow {
        TaskApprovalOutcomeRow(title: "Tidy the footer links", state: state, openTask: {})
    }

    func render(_ view: some View, scheme: ColorScheme) -> CGImage? {
        let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
        guard let image, image.height > 80 else { return nil }
        return image
    }

    func save(_ image: CGImage, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["SATURN_SCREENSHOT_DIR"] else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
