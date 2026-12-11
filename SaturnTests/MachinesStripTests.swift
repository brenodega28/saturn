import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct MachinesStripTests {
    func entry(_ name: String, health: HostHealth?) -> MachineHealthEntry {
        MachineHealthEntry(id: name, name: name, systemImage: "server.rack", health: health)
    }

    @Test func shortNameDropsUserAndDomain() {
        #expect(entry("bgomes@macserver.example.com", health: nil).shortName == "macserver")
        #expect(entry("dev-mbp", health: nil).shortName == "dev-mbp")
    }

    @Test func tooltipGivesFullNameStateAndProblems() {
        let offline = entry("studio.local", health: .offline(since: Date(timeIntervalSince1970: 0)))
        #expect(offline.state == "Offline")
        #expect(offline.tooltip == "studio.local · Offline")
        let unknown = entry("mini", health: nil)
        #expect(unknown.state == "No health data")
        #expect(unknown.tooltip.hasPrefix("mini · No health data\n"))
        let busy = HostHealth(sample: HostHealthSample(cpuPercent: 20, load1: 1, load5: 1, cores: 8, memoryPercent: 40, memoryPressure: .normal, diskPercent: 85, diskFreeBytes: 40_000_000_000, sampledAt: .now))
        #expect(entry("mini", health: busy).state == "Under strain")
        #expect(entry("mini", health: busy).tooltip == "mini · Under strain\nDisk 85% used (40 GB free)")
    }
}
