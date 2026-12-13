import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct PlanLimitNoticeTests {
    private let reset = Date(timeIntervalSince1970: 1_765_702_800)

    @Test func messageNamesProviderWindowPercentAndReset() {
        let notice = PlanLimitNotice(provider: .claude, window: "week", utilization: 0.91, resetsAt: reset)
        #expect(notice.message(timeZone: .gmt) == "Paused: Claude weekly limit at 91% — resumes Dec 14, 09:00")
    }

    @Test func trippedAtThresholdOnly() {
        let limits = PlanLimits(claude: .init(session: .init(utilization: 0.5), week: .init(utilization: 0.91, resetsAt: reset)))
        let notices = PlanLimitNotice.tripped(limits, threshold: 0.9)
        #expect(notices.map(\.window) == ["week"])
        #expect(PlanLimitNotice.tripped(limits, threshold: 0.95).isEmpty)
        #expect(PlanLimitNotice.tripped(nil, threshold: 0.9).isEmpty)
    }

    @Test func thresholdIsClamped() {
        #expect(PlanLimitThreshold.clamped(0.2) == 0.5)
        #expect(PlanLimitThreshold.clamped(1.0) == 0.99)
    }
}
