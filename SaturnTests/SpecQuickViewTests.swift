import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct SpecQuickViewTests {
    static let brief = "Lead replies now show above their spec cards, and each card gets a quick view of the brief and criteria."
    static let criteria = [
        "The Lead’s reply shows above the spec card from the same turn",
        "Two specs drafted in one turn both sit below the reply, in draft order",
        "The quick view starts closed and lists every criterion",
    ]

    @Test func expandingShowsTheBriefAndCriteria() throws {
        for scheme in [ColorScheme.light, .dark] {
            let closed = try #require(render(card(isExpanded: false), scheme: scheme, name: "closed"))
            let open = try #require(render(card(isExpanded: true), scheme: scheme, name: "open"))
            #expect(open.height > closed.height + 80)
        }
    }

    func card(isExpanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Spec", systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                Text("v1").font(.system(size: 12)).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
                Text("Draft").font(.system(size: 12, weight: .semibold)).foregroundStyle(SpecStatus.draft.color)
            }
            Text("Spec card: reply above it, collapsible quick view").font(.system(size: 14, weight: .semibold))
            Text("3 acceptance criteria").font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
            SpecQuickView(brief: Self.brief, criteria: Self.criteria, isExpanded: isExpanded)
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .frame(width: 520, alignment: .leading)
        .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tokens.hair2))
    }

    func render(_ view: some View, scheme: ColorScheme, name: String) -> CGImage? {
        let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
        if let image, let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            let url = URL(filePath: folder).appending(path: "spec-quick-view-\(name)-\(scheme == .dark ? "dark" : "light").png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        }
        return image
    }
}
