import Foundation
import Testing
@testable import SaturnCore

@Suite struct EffectiveExpectationsTests {
    typealias Resolution = EffectiveExpectations.Resolution

    let everything = TestingExpectations(expectations: TestingExpectations.Expectation.allCases, notes: "Run make test.")

    func host(_ capabilities: HostCapability...) -> HostCapabilities {
        HostCapabilities(available: Set(capabilities), checkedAt: Date(timeIntervalSince1970: 1_000))
    }

    func resolve(_ expectation: TestingExpectations.Expectation, on host: HostCapabilities) -> Resolution? {
        EffectiveExpectations.resolve(testing: TestingExpectations(expectations: [expectation]), capabilities: host).resolution(of: expectation)
    }

    @Test func aFullyCapableHostKeepsEveryExpectationAndTheExactTestingYamlPrompts() {
        let effective = EffectiveExpectations.resolve(testing: everything, capabilities: .all())
        #expect(effective.entries.allSatisfy { $0.resolution == .kept })
        #expect(!effective.isDowngraded)
        #expect(effective.promptBlock == everything.promptBlock)
        #expect(effective.qaGuide == everything.qaGuide)
    }

    @Test func aHostWithJustTheNeededCapabilitiesAlsoMatchesTestingYamlExactly() {
        let testing = TestingExpectations(expectations: [.unit, .screenshots, .integration])
        let effective = EffectiveExpectations.resolve(testing: testing, capabilities: host(.display, .docker))
        #expect(effective.promptBlock == testing.promptBlock)
        #expect(effective.qaGuide == testing.qaGuide)
    }

    @Test func yoloStaysYoloOnAnyHost() {
        let yolo = TestingExpectations(expectations: [])
        let effective = EffectiveExpectations.resolve(testing: yolo, capabilities: host())
        #expect(effective.promptBlock == yolo.promptBlock)
        #expect(effective.qaGuide == yolo.qaGuide)
    }

    @Test func unitTestsAreAlwaysKept() {
        #expect(resolve(.unit, on: host()) == .kept)
        #expect(resolve(.unit, on: .all()) == .kept)
    }

    @Test func screenshotsNeedADisplayThenFallBackToAHeadlessBrowserThenARecordingOrLog() {
        #expect(resolve(.screenshots, on: host(.display)) == .kept)
        #expect(resolve(.screenshots, on: host(.display, .headlessBrowser)) == .kept)
        #expect(resolve(.screenshots, on: host(.headlessBrowser)) == .fallback("headless-browser screenshots"))
        #expect(resolve(.screenshots, on: host()) == .fallback("recording or terminal log"))
        #expect(resolve(.screenshots, on: host(.docker, .networkEgress, .sudo, .xcodebuild)) == .fallback("recording or terminal log"))
    }

    @Test func usingTheAppNeedsADisplayRunsHeadlessWithABrowserAndIsDroppedWithNeither() {
        #expect(resolve(.useApp, on: host(.display)) == .kept)
        #expect(resolve(.useApp, on: host(.headlessBrowser)) == .fallback("headless browser or curl"))
        #expect(resolve(.useApp, on: host(.xcodebuild, .docker)) == .dropped(reason: "no display and no headless browser on this host"))
    }

    @Test func integrationNeedsDockerFallsBackToReachableServicesAndIsDroppedOffline() {
        #expect(resolve(.integration, on: host(.docker)) == .kept)
        #expect(resolve(.integration, on: host(.docker, .networkEgress)) == .kept)
        #expect(resolve(.integration, on: host(.networkEgress)) == .fallback("services already on the host"))
        #expect(resolve(.integration, on: host(.display, .headlessBrowser)) == .dropped(reason: "no docker and no network access on this host"))
    }

    @Test func endToEndNeedsABrowserOrDisplayAndOtherwiseRunsAtTheCLIOrAPILevel() {
        #expect(resolve(.e2e, on: host(.display)) == .kept)
        #expect(resolve(.e2e, on: host(.headlessBrowser)) == .kept)
        #expect(resolve(.e2e, on: host(.docker, .networkEgress)) == .fallback("CLI/API-level end-to-end tests"))
    }

    @Test func aHeadlessHostTellsAgentsWhatToDoInsteadForEachDowngrade() {
        let testing = TestingExpectations(expectations: [.unit, .screenshots, .useApp, .integration, .e2e], notes: "Run make test.")
        let effective = EffectiveExpectations.resolve(testing: testing, capabilities: host())
        let block = effective.promptBlock

        #expect(block.hasPrefix("## Testing expectations\nEvery change must include:\n- Unit tests for new logic.\nThis host can’t meet every expectation, so Saturn adapted them:\n"))
        #expect(block.contains("- Screenshots → recording or terminal log. This host has no display and no headless browser. For UI changes, attach a screen recording or the terminal/test log"))
        #expect(block.contains("as `recording` or `log` evidence"))
        #expect(block.contains("- Using the app dropped: no display and no headless browser on this host. Don’t try to open the app’s UI."))
        #expect(block.contains("- Integration tests dropped: no docker and no network access on this host. Real dependencies can’t be started or reached here."))
        #expect(block.contains("- End-to-end tests → CLI/API-level end-to-end tests. "))
        #expect(block.hasSuffix("\nRun make test."))
        #expect(!block.contains(TestingExpectations.Expectation.screenshots.requirement))
        #expect(effective.downgrades.map(\.expectation) == [.screenshots, .useApp, .integration, .e2e])

        let guide = effective.qaGuide
        #expect(guide.hasPrefix(block))
        #expect(guide.contains("don’t fail the check for an expectation that was dropped"))
        #expect(guide.contains("Accept the fallbacks above in place of the original expectations"))
    }

    @Test func aHeadlessBrowserHostSaysScreenshotsComeFromTheBrowser() {
        let testing = TestingExpectations(expectations: [.unit, .screenshots])
        let block = EffectiveExpectations.resolve(testing: testing, capabilities: host(.headlessBrowser)).promptBlock
        #expect(block.contains("- Screenshots → headless-browser screenshots. This host has no display. For UI changes, take screenshots with a headless browser"))
    }

    @Test func summariesReadAsArrowsAndDrops() {
        let effective = EffectiveExpectations.resolve(testing: TestingExpectations(expectations: [.screenshots, .useApp]), capabilities: host())
        #expect(effective.downgrades.map(\.summary) == [
            "Screenshots → recording or terminal log",
            "Using the app dropped: no display and no headless browser on this host",
        ])
    }

    @Test func roundTripsThroughJSONWithAFlatShape() throws {
        var effective = EffectiveExpectations.resolve(testing: everything, capabilities: host(.headlessBrowser))
        effective.note = "The check failed."
        let data = try JSONEncoder().encode(effective)
        #expect(try JSONDecoder().decode(EffectiveExpectations.self, from: data) == effective)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try #require(json["entries"] as? [[String: Any]])
        let screenshots = try #require(entries.first { $0["expectation"] as? String == "screenshots" })
        #expect(screenshots["status"] as? String == "fallback")
        #expect(screenshots["detail"] as? String == "headless-browser screenshots")
        #expect(entries.first { $0["expectation"] as? String == "unit" }?["status"] as? String == "kept")
    }

    @Test func hostCapabilitiesEncodeAsTheWebProtocolDescribes() throws {
        let capabilities = HostCapabilities(available: [.networkEgress], details: [.display: "No display."], checkedAt: Date(timeIntervalSince1970: 0))
        let data = try CommandCoding.encoder.encode(HostCapabilitiesResult(capabilities: capabilities))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encoded = try #require(json["capabilities"] as? [String: Any])
        #expect(encoded["host"] == nil)
        #expect(encoded["available"] as? [String] == ["network_egress"])
        #expect(encoded["details"] as? [String: String] == ["display": "No display."])
        #expect(encoded["checkedAt"] as? String == "1970-01-01T00:00:00Z")
        #expect(try CommandCoding.decoder.decode(HostCapabilitiesResult.self, from: data).capabilities == capabilities)
    }

    @Test func unadaptedKeepsEverythingAndCarriesTheNote() {
        let effective = EffectiveExpectations.unadapted(everything, note: "No probe.")
        #expect(effective.promptBlock == everything.promptBlock)
        #expect(effective.note == "No probe.")
    }

    @Test func screenshotGateEvidenceFollowsTheResolution() {
        let screenshots = TestingExpectations(expectations: [.screenshots])
        #expect(AgentWorkflowDriver.screenshotEvidence(nil) == [.screenshot, .recording])
        #expect(AgentWorkflowDriver.screenshotEvidence(.resolve(testing: screenshots, capabilities: host(.display))) == [.screenshot, .recording])
        #expect(AgentWorkflowDriver.screenshotEvidence(.resolve(testing: screenshots, capabilities: host())) == [.screenshot, .recording, .log])
        #expect(AgentWorkflowDriver.screenshotEvidence(.resolve(testing: TestingExpectations(expectations: [.unit]), capabilities: host())).isEmpty)
        let dropped = EffectiveExpectations(testing: screenshots, entries: [.init(.screenshots, .dropped(reason: "x"))])
        #expect(AgentWorkflowDriver.screenshotEvidence(dropped).isEmpty)
    }
}
