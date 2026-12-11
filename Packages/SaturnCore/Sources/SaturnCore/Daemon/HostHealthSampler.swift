import Darwin
import Foundation

public struct HostHealthSampler {
    public static let interval: Duration = .seconds(10)
    public static let historyWindow: TimeInterval = 6 * 60

    public let volume: URL
    public private(set) var history: [HostHealthSample] = []
    public private(set) var healthHistory: HealthHistory
    public private(set) var network = MachineNetwork(interface: "")
    private let historyStore: HealthHistoryStore?
    private var previousTicks: CPUTicks?
    private var previousTraffic: NetworkTraffic?

    public init(volume: URL, historyStore: HealthHistoryStore? = nil, now: Date = .now) {
        self.volume = volume
        self.historyStore = historyStore
        healthHistory = historyStore?.load(now: now) ?? HealthHistory(now: now)
        previousTicks = CPUTicks.read()
        previousTraffic = NetworkTraffic.read(at: now)
    }

    public mutating func sample(now: Date = .now) -> HostHealth {
        let traffic = NetworkTraffic.read(at: now)
        if let traffic { network = traffic.rate(since: previousTraffic) }
        previousTraffic = traffic ?? previousTraffic
        return record(read(now: now))
    }

    public mutating func record(_ sample: HostHealthSample) -> HostHealth {
        let health = HostHealth(sample: sample, history: history)
        history.append(sample)
        history.removeAll { sample.sampledAt.timeIntervalSince($0.sampledAt) > Self.historyWindow }
        recordHistory(sample)
        return health
    }

    public mutating func record(network: MachineNetwork) {
        self.network = network
    }

    private mutating func recordHistory(_ sample: HostHealthSample) {
        guard healthHistory.isDue(at: sample.sampledAt) else { return }
        healthHistory.append(HealthPoint(
            at: sample.sampledAt, cpu: sample.cpuPercent, memory: sample.memoryPercent, disk: sample.diskPercent,
            netBytesPerSec: network.totalBytesPerSec
        ))
        historyStore?.save(healthHistory)
    }

    private mutating func read(now: Date) -> HostHealthSample {
        let ticks = CPUTicks.read()
        let cpu = ticks.map { $0.busyPercent(since: previousTicks) } ?? 0
        previousTicks = ticks ?? previousTicks
        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)
        let disk = Self.disk(of: volume)
        return HostHealthSample(
            cpuPercent: cpu, load1: loads[0], load5: loads[1], cores: ProcessInfo.processInfo.activeProcessorCount,
            memoryPercent: Self.memoryPercent(), memoryPressure: Self.memoryPressure(),
            diskPercent: disk.percent, diskFreeBytes: disk.free, sampledAt: now
        )
    }

    static func disk(of url: URL) -> (percent: Double, free: Int64) {
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        guard let total = values?.volumeTotalCapacity, total > 0, let available = values?.volumeAvailableCapacity else { return (0, 0) }
        return (Double(total - available) / Double(total) * 100, Int64(available))
    }

    static func memoryPercent() -> Double {
        var freePercent: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &freePercent, &size, nil, 0) == 0, (1...100).contains(freePercent) {
            return Double(100 - freePercent)
        }
        return vmUsedPercent()
    }

    static func vmUsedPercent() -> Double {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pageSize = Double(getpagesize())
        let appPages = Double(info.internal_page_count) - Double(info.purgeable_count)
        let used = (appPages + Double(info.wire_count) + Double(info.compressor_page_count)) * pageSize
        let physical = Double(ProcessInfo.processInfo.physicalMemory)
        return physical > 0 ? min(max(used / physical * 100, 0), 100) : 0
    }

    static func memoryPressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        switch level {
        case 4: return .critical
        case 2: return .warn
        default: return .normal
        }
    }
}

struct CPUTicks {
    var busy: UInt64
    var total: UInt64

    static func read() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return CPUTicks(busy: user + system + nice, total: user + system + idle + nice)
    }

    func busyPercent(since previous: CPUTicks?) -> Double {
        let base = previous.flatMap { $0.total < total ? $0 : nil } ?? CPUTicks(busy: 0, total: 0)
        let elapsed = total - base.total
        guard elapsed > 0 else { return 0 }
        return Double(busy &- base.busy) / Double(elapsed) * 100
    }
}
