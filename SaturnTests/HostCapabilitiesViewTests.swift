import AppKit
import SaturnCore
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

    func render(_ view: some View, scheme: ColorScheme) -> CGImage? {
        let renderer = ImageRenderer(content: view.padding(20).background(Tokens.window).environment(\.colorScheme, scheme))
        renderer.scale = 2
        var image: CGImage?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { image = renderer.cgImage }
        guard let image, image.height > 80 else { return nil }
        return image
    }
}
