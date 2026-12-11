import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct HostCapabilitiesViewTests {
    static let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)

    static let headlessMac = HostCapabilities(
        available: [.headlessBrowser, .xcodebuild, .docker, .networkEgress],
        details: [
            .display: "A trial screenshot failed: grant Screen Recording permission to the app running Saturn in System Settings → Privacy & Security → Screen Recording, or log in to the desktop.",
            .headlessBrowser: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            .xcodebuild: "Xcode 26.6",
            .docker: "/usr/local/bin/docker",
            .networkEgress: "Reached https://github.com",
            .sudo: "sudo needs a password.",
        ],
        checkedAt: checkedAt
    )

    static let downgraded = EffectiveExpectations.resolve(
        testing: TestingExpectations(expectations: [.unit, .screenshots, .useApp, .integration]),
        capabilities: HostCapabilities(available: [.networkEgress], checkedAt: checkedAt)
    )

    @Test func saysJustNowForAFreshCheckAndARelativeAgeAfter() {
        #expect(HostCapabilitiesCard.age(of: Self.checkedAt, at: Self.checkedAt.addingTimeInterval(20)) == "just now")
        #expect(HostCapabilitiesCard.age(of: Self.checkedAt, at: Self.checkedAt.addingTimeInterval(300)).contains("5 minutes"))
    }

    @Test func theNoticeRendersOnlyWhenSomethingWasDowngraded() {
        let kept = EffectiveExpectations.resolve(testing: TestingExpectations(expectations: [.unit, .screenshots]), capabilities: .all())
        #expect(render(ExpectationDowngradeNotice(expectations: kept), scheme: .light) == nil)
        #expect(render(ExpectationDowngradeNotice(expectations: Self.downgraded), scheme: .light) != nil)
    }

    @Test func rendersInLightAndDark() {
        for scheme in [ColorScheme.light, .dark] {
            let card = HostCapabilitiesCard(capabilities: Self.headlessMac, hostName: "This Mac", isChecking: false) {}
            let notice = ExpectationDowngradeNotice(expectations: Self.downgraded)
            #expect(render(card.frame(width: 320), scheme: scheme) != nil)
            #expect(render(notice.frame(width: 560), scheme: scheme) != nil)
        }
    }

    @Test func theNoticeIsAmberNotPink() throws {
        for scheme in [ColorScheme.light, .dark] {
            let image = try #require(render(SpecCardPreview(expectations: Self.downgraded).frame(width: 420), scheme: scheme))
            saveScreenshot(image, name: "spec-card-notice-\(scheme == .dark ? "dark" : "light")")
            let bitmap = NSBitmapImageRep(cgImage: image)
            let caution = resolvedRGB(Tokens.caution, scheme)
            let need = resolvedRGB(Tokens.need, scheme)
            var cautionPixels = 0, needPixels = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let rgb = (pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
                    if distance(rgb, caution) < 0.06 { cautionPixels += 1 }
                    if distance(rgb, need) < 0.06 { needPixels += 1 }
                }
            }
            #expect(cautionPixels > 20, "\(scheme)")
            #expect(needPixels == 0, "\(scheme)")
        }
    }

    func resolvedRGB(_ color: Color, _ scheme: ColorScheme) -> (CGFloat, CGFloat, CGFloat) {
        var rgb: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let c = NSColor(color).usingColorSpace(.sRGB)!
            rgb = (c.redComponent, c.greenComponent, c.blueComponent)
        }
        return rgb
    }

    func distance(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
    }

    func saveScreenshot(_ image: CGImage, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["SATURN_SCREENSHOT_DIR"] else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    func render(_ view: some View, scheme: ColorScheme) -> CGImage? {
        let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
        guard let image, image.height > 80 else { return nil }
        return image
    }
}

private struct SpecCardPreview: View {
    let expectations: EffectiveExpectations

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Spec", systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                Text("v2").font(.system(size: 12)).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
                Text("Run 62 started").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.done)
            }
            Text("Show testing adapted to this host").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text)
            Text("5 acceptance criteria").font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
            ExpectationDowngradeNotice(expectations: expectations)
            Text("Open spec").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Tokens.link)
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(Tokens.hover, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tokens.hair2))
    }
}
