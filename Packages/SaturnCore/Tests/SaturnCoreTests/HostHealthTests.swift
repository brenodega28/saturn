import Foundation
import Testing
@testable import SaturnCore

@Suite struct HostHealthTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func sample(
        disk: Double = 50, free: Int64 = 400_000_000_000, load: Double = 1, cores: Int = 10,
        pressure: MemoryPressure = .normal, at offset: TimeInterval = 0
    ) -> HostHealthSample {
        HostHealthSample(
            cpuPercent: 34, load1: load, load5: load, cores: cores, memoryPercent: 71,
            memoryPressure: pressure, diskPercent: disk, diskFreeBytes: free, sampledAt: start.addingTimeInterval(offset)
        )
    }

    static func status(_ sample: HostHealthSample, history: [HostHealthSample] = []) -> (level: HostHealthLevel, problems: [String]) {
        HostHealth.status(sample: sample, history: history, now: sample.sampledAt)
    }

    static func loadHistory(_ load: Double, from start: TimeInterval, to end: TimeInterval) -> [HostHealthSample] {
        stride(from: start, to: end, by: 10).map { sample(load: load, at: $0) }
    }

    @Test func healthyHostIsGreenWithNoProblems() {
        let status = Self.status(Self.sample())
        #expect(status.level == .green)
        #expect(status.problems.isEmpty)
        #expect(HostHealth(sample: Self.sample()).hoverLines == ["Healthy"])
    }

    @Test(arguments: [(84.0, HostHealthLevel.green), (84.4, .green), (85, .amber), (90, .amber), (94.9, .amber), (95, .red), (96, .red)])
    func diskThresholds(percent: Double, level: HostHealthLevel) {
        #expect(Self.status(Self.sample(disk: percent)).level == level)
    }

    @Test func diskUnderTenGigabytesFreeIsRed() {
        #expect(Self.status(Self.sample(disk: 60, free: 9_900_000_000)).level == .red)
        #expect(Self.status(Self.sample(disk: 60, free: 10_000_000_000)).level == .green)
        #expect(Self.status(Self.sample(disk: 0, free: 0)).level == .green)
    }

    @Test func diskProblemNamesPercentAndFreeSpace() {
        let status = Self.status(Self.sample(disk: 92, free: 34_200_000_000))
        #expect(status.problems == ["Disk 92% used (34 GB free)"])
        #expect(Self.status(Self.sample(disk: 99.6, free: 512_000_000)).problems == ["Disk 100% used (512 MB free)"])
    }

    @Test func memoryPressureWarnIsAmberAndCriticalIsRed() {
        let warn = Self.status(Self.sample(pressure: .warn))
        #expect(warn.level == .amber)
        #expect(warn.problems == ["Memory pressure: warning"])
        let critical = Self.status(Self.sample(pressure: .critical))
        #expect(critical.level == .red)
        #expect(critical.problems == ["Memory pressure: critical"])
    }

    @Test func loadAtCoreCountIsAmber() {
        #expect(Self.status(Self.sample(load: 9.9)).level == .green)
        let status = Self.status(Self.sample(load: 10))
        #expect(status.level == .amber)
        #expect(status.problems == ["Load 10 on 10 cores"])
        #expect(Self.status(Self.sample(load: 4, cores: 4)).problems == ["Load 4.0 on 4 cores"])
    }

    @Test func loadAtExactlyTwiceCoresNeverCountsAsOverloaded() {
        let history = Self.loadHistory(20, from: -400, to: 0)
        #expect(Self.status(Self.sample(load: 20), history: history).level == .amber)
    }

    @Test func shortSpikeOverTwiceCoresStaysAmber() {
        let history = Self.loadHistory(5, from: -400, to: -120) + Self.loadHistory(31, from: -120, to: 0)
        let status = Self.status(Self.sample(load: 31), history: history)
        #expect(status.level == .amber)
        #expect(status.problems == ["Load 31 on 10 cores"])
    }

    @Test func spikeJustUnderFiveMinutesStaysAmber() {
        let history = Self.loadHistory(5, from: -400, to: -290) + Self.loadHistory(31, from: -290, to: 0)
        #expect(Self.status(Self.sample(load: 31), history: history).level == .amber)
    }

    @Test func sustainedLoadOverTwiceCoresStaysAmber() {
        let history = Self.loadHistory(31, from: -360, to: 0)
        let status = Self.status(Self.sample(load: 31), history: history)
        #expect(status.level == .amber)
        #expect(status.problems == ["Load 31 on 10 cores for 6 min"])
    }

    @Test func dipBelowTwiceCoresRestartsTheWindow() {
        let history = Self.loadHistory(31, from: -360, to: -60) + [Self.sample(load: 12, at: -60)] + Self.loadHistory(31, from: -50, to: 0)
        #expect(Self.status(Self.sample(load: 31), history: history).level == .amber)
    }

    @Test func everyProblemIsListedAtTheWorstLevel() {
        let status = Self.status(Self.sample(disk: 85, free: 150_000_000_000, load: 12, pressure: .critical))
        #expect(status.level == .red)
        #expect(status.problems == ["Disk 85% used (150 GB free)", "Memory pressure: critical", "Load 12 on 10 cores"])
    }

    @Test func samplerNamesLoadHeldForFiveMinutesWithoutTurningRed() {
        var sampler = HostHealthSampler(volume: URL(fileURLWithPath: NSTemporaryDirectory()))
        var last: HostHealth?
        for offset in stride(from: 0.0, through: 290, by: 10) {
            last = sampler.record(Self.sample(load: 31, at: offset))
        }
        #expect(last?.problems == ["Load 31 on 10 cores"])
        last = sampler.record(Self.sample(load: 31, at: 300))
        #expect(last?.level == .amber)
        #expect(last?.problems == ["Load 31 on 10 cores for 5 min"])
    }

    @Test func samplerKeepsAboutSixMinutesOfHistory() {
        var sampler = HostHealthSampler(volume: URL(fileURLWithPath: NSTemporaryDirectory()))
        for offset in stride(from: 0.0, through: 1200, by: 10) {
            _ = sampler.record(Self.sample(at: offset))
        }
        #expect(sampler.history.count == 37)
        #expect(sampler.history.first?.sampledAt == Self.start.addingTimeInterval(840))
    }

    @Test func samplerReadsThisMac() throws {
        let dataDirectory = FileManager.default.temporaryDirectory
        var sampler = HostHealthSampler(volume: dataDirectory)
        let health = sampler.sample()
        #expect(health.cores == ProcessInfo.processInfo.activeProcessorCount)
        #expect((0...100).contains(health.cpuPercent))
        #expect(health.memoryPercent > 0 && health.memoryPercent <= 100)
        #expect(health.diskPercent > 0 && health.diskPercent < 100)
        let available = try dataDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        #expect(abs(Double(health.diskFreeBytes - Int64(available))) < 2_000_000_000)
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        #expect(abs(health.load1 - loads[0]) < max(2, loads[0] * 0.2))
        var freePercent: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_level", &freePercent, &size, nil, 0)
        #expect(abs(health.memoryPercent - Double(100 - freePercent)) <= 5)
        #expect((0...100).contains(HostHealthSampler.vmUsedPercent()))
    }

    @Test func offlineIsRedWithTheTimeItWentDown() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let since = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 21, minute: 13, second: 40)))
        let health = HostHealth.offline(since: since)
        #expect(health.level == .red)
        #expect(health.problems == ["Offline since 21:13"])
        #expect(health.summary == "Offline")
    }

    @Test func shownHealthTurnsOfflineWhenDisconnectedOrStale() {
        let reported = HostHealth(sample: Self.sample())
        let now = Self.start.addingTimeInterval(20)
        #expect(HostHealth.shown(reported: reported, isConnected: true, disconnectedAt: nil, now: now) == reported)
        #expect(HostHealth.shown(reported: nil, isConnected: true, disconnectedAt: nil, now: now) == nil)
        let down = Self.start.addingTimeInterval(5)
        #expect(HostHealth.shown(reported: reported, isConnected: false, disconnectedAt: down, now: now) == .offline(since: down))
        let stale = HostHealth.shown(reported: reported, isConnected: true, disconnectedAt: nil, now: Self.start.addingTimeInterval(31))
        #expect(stale == .offline(since: Self.start))
        #expect(HostHealth.shown(reported: reported, isConnected: true, disconnectedAt: nil, now: Self.start.addingTimeInterval(30))?.isOffline == false)
    }

    @Test func summaryIsCompact() {
        var sample = Self.sample()
        sample.cpuPercent = 33.6
        sample.memoryPercent = 70.6
        sample.diskPercent = 66.2
        #expect(HostHealth(sample: sample).summary == "CPU 34% · Load 1.0/10 · RAM 71% · Disk 66%")
    }

    @Test func summaryShowsLoadAndMarksMemoryPressure() {
        var sample = Self.sample(load: 14, pressure: .warn)
        sample.cpuPercent = 77
        sample.memoryPercent = 21
        sample.diskPercent = 54
        #expect(HostHealth(sample: sample).summary == "CPU 77% · Load 14/10 · RAM 21% (pressure) · Disk 54%")
        sample.memoryPressure = .critical
        #expect(HostHealth(sample: sample).summary.contains("RAM 21% (pressure)"))
        sample.memoryPressure = .normal
        #expect(HostHealth(sample: sample).summary == "CPU 77% · Load 14/10 · RAM 21% · Disk 54%")
        sample.memoryPressure = .warn
        #expect(HostHealth(sample: sample).wrappingSummary == "CPU\u{00A0}77% · Load\u{00A0}14/10 · RAM\u{00A0}21%\u{00A0}(pressure) · Disk\u{00A0}54%")
    }

    @Test func hostHealthEncodesTheDocumentedShape() throws {
        let health = HostHealth(sample: Self.sample(disk: 96, free: 34_000_000_000))
        let data = try ProtocolMessage.encoder.encode(health)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["cpuPercent", "load1", "load5", "cores", "memoryPercent", "memoryPressure", "diskPercent", "diskFreeBytes", "level", "problems", "sampledAt"])
        #expect(object["level"] as? String == "red")
        #expect(object["memoryPressure"] as? String == "normal")
        #expect(object["sampledAt"] as? String == "2027-01-15T08:00:00Z")
    }

    @Test func liveStateDecodesWithoutHostHealth() throws {
        let message = try ProtocolMessage.decode(Data(LiveStateCompatibilityTests.olderDaemonLiveMessage.utf8))
        guard case .live(let live) = message else {
            Issue.record("Expected a live message")
            return
        }
        #expect(live.hostHealth == nil)
        #expect(live.mergeQueue == nil)
    }

    @Test func liveStateRoundTripsHostHealthAndMergeQueue() throws {
        var live = LiveState()
        live.startedAt = Self.start
        live.hostHealth = HostHealth(sample: Self.sample(disk: 85, pressure: .warn))
        live.mergeQueue = [MergeQueueEntry(id: 1, projectId: 2, taskId: 3, runId: 4, ownerChatId: nil, title: "Ship it", state: .queued, position: 0)]
        guard case .live(let decoded) = try ProtocolMessage.decode(try ProtocolMessage.encode(.live(live))) else {
            Issue.record("Expected a live message")
            return
        }
        #expect(decoded.hostHealth == live.hostHealth)
        #expect(decoded.hostHealth?.level == .amber)
        #expect(decoded.mergeQueue == live.mergeQueue)
        #expect(decoded == live)
    }

    @MainActor @Test func daemonPublishesHostHealthAndClientMarksWhenItWentDown() async throws {
        let h = try await DaemonHarness.make()
        let client = try await h.connectedClient()
        defer { client.stop() }
        #expect(client.disconnectedAt == nil)
        h.host.sampleHostHealth()
        try await waitUntil { client.live.hostHealth != nil }
        let health = try #require(client.live.hostHealth)
        #expect(health.cores == ProcessInfo.processInfo.activeProcessorCount)
        #expect(HostHealth.shown(reported: health, isConnected: client.state.isConnected, disconnectedAt: client.disconnectedAt)?.isOffline == false)
        let before = Date()
        await h.cleanUp()
        try await waitUntil { !client.state.isConnected }
        let downAt = try #require(client.disconnectedAt)
        #expect(downAt >= before.addingTimeInterval(-1))
        let shown = HostHealth.shown(reported: client.live.hostHealth, isConnected: false, disconnectedAt: downAt)
        #expect(shown?.level == .red)
        #expect(shown?.problems == ["Offline since \(HostHealth.clockTime(downAt))"])
    }
}
