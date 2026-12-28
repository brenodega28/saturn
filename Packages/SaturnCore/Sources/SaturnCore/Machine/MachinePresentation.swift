import Foundation

public enum MeterLevel: Sendable, Hashable {
    case normal, warm, hot

    public static let warmPercent: Double = 55
    public static let hotPercent: Double = 80

    public init(percent: Double) {
        self = percent >= Self.hotPercent ? .hot : percent >= Self.warmPercent ? .warm : .normal
    }
}

public struct MachineFact: Sendable, Hashable, Identifiable {
    public var label: String
    public var value: String
    public var isMono: Bool
    public var tag: String?

    public init(label: String, value: String, isMono: Bool, tag: String? = nil) {
        self.label = label
        self.value = value
        self.isMono = isMono
        self.tag = tag
    }

    public var id: String { label }
}

public struct ResourceCard: Sendable, Hashable, Identifiable {
    public var title: String
    public var value: String
    public var subline: String
    public var level: MeterLevel
    public var bars: [Double]

    public var id: String { title }
}

public enum Sparkline {
    public static let barCount = 24

    public static func bars(_ values: [Double], scale: Double = 100, count: Int = barCount) -> [Double] {
        guard !values.isEmpty, scale > 0 else { return Array(repeating: 0, count: count) }
        let size = Double(values.count) / Double(count)
        return (0..<count).map { index in
            let from = Int((Double(index) * size).rounded(.down))
            let to = max(from + 1, Int((Double(index + 1) * size).rounded(.down)))
            let slice = values[min(from, values.count - 1)..<min(to, values.count)]
            let mean = slice.reduce(0, +) / Double(max(slice.count, 1))
            return min(max(mean / scale * 100, 0), 100)
        }
    }
}

extension MachineDetail {
    public var facts: [MachineFact] {
        var facts = [
            MachineFact(label: "Connection", value: connection.text, isMono: false),
            MachineFact(label: "Model", value: model, isMono: false),
            MachineFact(label: "OS", value: os, isMono: false),
            MachineFact(label: "Up", value: MachineFormat.duration(uptimeSeconds), isMono: false),
            daemonFact,
        ]
        if connection.kind == .ssh, let latencyMs {
            facts.append(MachineFact(label: "Latency", value: "\(Int(latencyMs.rounded())) ms", isMono: true))
        }
        return facts
    }

    public var daemonFact: MachineFact {
        MachineFact(
            label: "Daemon", value: daemonVersion.isEmpty ? saturnVersion : daemonVersion, isMono: true,
            tag: daemonUpdateAvailable == true ? "Update available" : nil
        )
    }

    public var resources: [ResourceCard] {
        let netPeak = max(1, history.map(\.netBytesPerSec).max() ?? 0, network.totalBytesPerSec)
        let memoryLine = memoryTopApp.map { "\($0.name) \(MachineFormat.bytes($0.bytes))" } ?? "Pressure \(health.memoryPressure.rawValue)"
        let diskTotal = health.diskPercent < 100 ? Double(health.diskFreeBytes) / max(0.01, 1 - health.diskPercent / 100) : 0
        let diskLine = diskTotal > 0
            ? "\(MachineFormat.bytes(health.diskFreeBytes)) free of \(MachineFormat.bytes(Int64(diskTotal)))"
            : "\(MachineFormat.bytes(health.diskFreeBytes)) free"
        return [
            ResourceCard(
                title: "CPU", value: Self.percent(health.cpuPercent), subline: "\(health.cores) cores · load \(String(format: "%.1f", health.load1))",
                level: MeterLevel(percent: health.cpuPercent), bars: Sparkline.bars(history.map(\.cpu))
            ),
            ResourceCard(
                title: "Memory", value: Self.percent(health.memoryPercent), subline: memoryLine,
                level: MeterLevel(percent: health.memoryPercent), bars: Sparkline.bars(history.map(\.memory))
            ),
            ResourceCard(
                title: "Disk", value: Self.percent(health.diskPercent), subline: diskLine,
                level: MeterLevel(percent: health.diskPercent), bars: Sparkline.bars(history.map(\.disk))
            ),
            ResourceCard(
                title: "Network", value: MachineFormat.rate(network.totalBytesPerSec),
                subline: "\(network.interface) · ↓ \(MachineFormat.rate(network.inBytesPerSec)) ↑ \(MachineFormat.rate(network.outBytesPerSec))",
                level: .normal, bars: Sparkline.bars(history.map(\.netBytesPerSec), scale: netPeak)
            ),
        ]
    }

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }
}

extension MachineProject {
    public var letter: String {
        name.first.map { String($0).uppercased() } ?? "?"
    }

    public var chatsText: String {
        guard let first = chats.first, let stage = ChatStage(rawValue: first.stage) else { return "No active chats" }
        if chats.count == 1 { return Self.stageText(stage, count: 1) }
        let same = chats.allSatisfy { $0.stage == first.stage }
        return same ? Self.stageText(stage, count: chats.count) : "\(chats.count) active"
    }

    public var workersText: String {
        workers.isEmpty ? "None" : "\(workers.count) working"
    }

    static func stageText(_ stage: ChatStage, count: Int) -> String {
        switch stage {
        case .building: "\(count) building"
        case .inReview: "\(count) in review"
        case .needsYou: count == 1 ? "Needs you" : "\(count) need you"
        case .stuck: count == 1 ? "Stuck" : "\(count) stuck"
        case .readyToMerge: "\(count) ready to merge"
        case .queuedToMerge: "\(count) queued to merge"
        case .waiting: "\(count) waiting"
        default: "\(count) active"
        }
    }
}

extension MachineAgent {
    public var kind: AgentKind? { AgentKind(id: role) }

    public func runningFor(now: Date = .now) -> String {
        MachineFormat.duration(now.timeIntervalSince(startedAt))
    }

    public var cpuText: String { String(format: "%.1f%%", cpuPercent) }

    public var memoryText: String { MachineFormat.bytes(memoryBytes) }
}
