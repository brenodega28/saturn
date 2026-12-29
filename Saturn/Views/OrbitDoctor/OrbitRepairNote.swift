import SaturnCore
import SaturnUI
import SwiftUI

struct OrbitRepairNote: View {
    let report: OrbitReport
    let dismiss: () -> Void

    var title: String {
        report.fixes.isEmpty ? "Orbit needs your attention" : "Saturn repaired Orbit"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            ForEach(Array(report.noteworthy.enumerated()), id: \.offset) { _, check in
                OrbitCheckRow(check: check, showsTitle: false)
            }
        }
        .padding(14)
        .frame(width: 380)
        .card(cornerRadius: 14)
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
    }
}

struct OrbitRepairNoteOverlay: ViewModifier {
    let report: OrbitReport
    @State private var isDismissed = false

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if !isDismissed, !report.noteworthy.isEmpty {
                OrbitRepairNote(report: report) {
                    withAnimation(.easeOut(duration: 0.2)) { isDismissed = true }
                }
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}
