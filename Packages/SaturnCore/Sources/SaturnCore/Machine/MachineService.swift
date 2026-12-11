import Foundation

@MainActor
public final class MachineService {
    public static let toolsLifetime: TimeInterval = 300
    public static let diskLifetime: TimeInterval = 600
    public static let topAppsLimit = 5

    public var probe: any MachineProbe
    public var onProgress: (@MainActor (DiagnosticsReport) -> Void)?
    public private(set) var lastDiagnostics: DiagnosticsReport?
    private let reportURL: URL
    private var running: Task<DiagnosticsReport, Never>?
    private var tools: (at: Date, value: [MachineTool])?
    private var diskSizes: [String: (at: Date, bytes: Int64)] = [:]

    public init(probe: any MachineProbe, reportURL: URL) {
        self.probe = probe
        self.reportURL = reportURL
        lastDiagnostics = Self.load(reportURL)
    }

    public var isRunning: Bool { running != nil }

    public func runDiagnostics(_ input: MachineDiagnostics.Input) async -> DiagnosticsReport {
        if let running { return await running.value }
        let diagnostics = MachineDiagnostics(probe: probe, input: input)
        let task = Task { @MainActor [unowned self] in
            await diagnostics.run { [unowned self] report in await progressed(report) }
        }
        running = task
        let report = await task.value
        running = nil
        lastDiagnostics = report
        save(report)
        return report
    }

    private func progressed(_ report: DiagnosticsReport) {
        lastDiagnostics = report
        onProgress?(report)
    }

    public func fix(_ id: MachineFixID) async throws -> MachineFixResult {
        switch id {
        case .showTopApps:
            return MachineFixResult(topApps: await probe.topMemoryApps(limit: Self.topAppsLimit))
        case .openDocker:
            try await probe.openDocker()
            tools = nil
            return MachineFixResult()
        }
    }

    public func installedTools(now: Date = .now) async -> [MachineTool] {
        if let tools, now.timeIntervalSince(tools.at) < Self.toolsLifetime { return tools.value }
        let value = await MachineTools.collect(using: probe)
        tools = (now, value)
        return value
    }

    public func diskSizes(of folders: [URL], now: Date = .now) async -> [String: Int64] {
        let stale = folders.filter { folder in diskSizes[folder.path].map { now.timeIntervalSince($0.at) >= Self.diskLifetime } ?? true }
        let probe = probe
        let fresh = await withTaskGroup(of: (String, Int64?).self) { group in
            for folder in stale { group.addTask { (folder.path, await probe.diskUsage(of: folder)) } }
            var sizes: [String: Int64] = [:]
            for await (path, bytes) in group { if let bytes { sizes[path] = bytes } }
            return sizes
        }
        for (path, bytes) in fresh { diskSizes[path] = (now, bytes) }
        return diskSizes.mapValues(\.bytes)
    }

    private func save(_ report: DiagnosticsReport) {
        guard let data = try? CommandCoding.encoder.encode(report) else { return }
        try? FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: reportURL, options: .atomic)
    }

    private static func load(_ url: URL) -> DiagnosticsReport? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CommandCoding.decoder.decode(DiagnosticsReport.self, from: data)
    }
}
