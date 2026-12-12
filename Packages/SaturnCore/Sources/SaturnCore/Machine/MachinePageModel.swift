import Foundation
import Observation

@MainActor
@Observable
public final class MachinePageModel {
    public static let refreshInterval: Duration = .seconds(10)

    public private(set) var detail: MachineDetail?
    public private(set) var topApps: [MachineApp]?
    public private(set) var problem: String?
    public private(set) var isFixing: MachineFixID?
    @ObservationIgnored public var cacheURL: URL? {
        didSet { if detail == nil { detail = loadCache() } }
    }
    @ObservationIgnored public var bundledBuild: DaemonBuild?
    @ObservationIgnored private weak var connection: DaemonConnection?
    @ObservationIgnored private var identityFile: String??

    init(connection: DaemonConnection) {
        self.connection = connection
    }

    public var isConnected: Bool { connection?.isConnected ?? false }

    public var shown: MachineDetail? {
        guard let detail = detail?.checkingUpdate(against: bundledBuild) else { return nil }
        return isConnected ? detail : detail.offline()
    }

    public var diagnostics: DiagnosticsReport? { detail?.diagnostics }

    public var isRunningDiagnostics: Bool { diagnostics?.isRunning ?? false }

    public var canRunDiagnostics: Bool { isConnected && !isRunningDiagnostics }

    public var diagnosticsButtonTitle: String {
        if isRunningDiagnostics { return "Running diagnostics…" }
        return diagnostics?.state == .done ? "Run again" : "Run diagnostics"
    }

    public func watch() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: Self.refreshInterval)
        }
    }

    public func refresh() async {
        guard let connection, connection.isConnected else { return }
        do {
            let started = ContinuousClock.now
            var fresh = try await connection.send(MachineCommands.Detail())
            if let destination = connection.destination {
                let latency = try? await roundTrip(connection)
                fresh = fresh.reached(overSSH: destination, identityFile: await sshIdentityFile(destination), latencyMs: latency ?? Self.milliseconds(since: started))
            }
            detail = fresh
            problem = nil
            saveCache(fresh)
        } catch {
            problem = error.localizedDescription
        }
    }

    public func runDiagnostics() async {
        guard let connection, canRunDiagnostics else { return }
        topApps = nil
        receive(MachineDiagnostics.pending(startedAt: .now))
        do {
            receive(try await connection.send(MachineCommands.RunDiagnostics()))
        } catch {
            problem = error.localizedDescription
            detail?.diagnostics = nil
            await refresh()
        }
    }

    public func fix(_ id: MachineFixID) async {
        guard let connection, isFixing == nil else { return }
        isFixing = id
        defer { isFixing = nil }
        do {
            let result = try await connection.send(MachineCommands.Fix(fixID: id))
            if let apps = result.topApps { topApps = apps }
            if id == .openDocker { await refresh() }
        } catch {
            problem = error.localizedDescription
        }
    }

    public func report() async -> String? {
        guard let connection else { return nil }
        if connection.isConnected, let text = try? await connection.send(MachineCommands.Report()).text { return text }
        return shown.map { MachineReport.text(detail: $0) }
    }

    func receive(_ report: DiagnosticsReport) {
        detail?.diagnostics = report
        if report.state == .done, let detail { saveCache(detail) }
    }

    private func roundTrip(_ connection: DaemonConnection) async throws -> Double {
        let started = ContinuousClock.now
        _ = try await connection.send(SettingsCommands.Status())
        return Self.milliseconds(since: started)
    }

    private func sshIdentityFile(_ destination: String) async -> String? {
        if let identityFile { return identityFile }
        let file = await SSHIdentity.file(for: destination)
        identityFile = .some(file)
        return file
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return (Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15).rounded()
    }

    private func loadCache() -> MachineDetail? {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? CommandCoding.decoder.decode(MachineDetail.self, from: data)
    }

    private func saveCache(_ detail: MachineDetail) {
        guard let cacheURL, let data = try? CommandCoding.encoder.encode(detail) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }
}

public enum SSHIdentity {
    public static func file(for destination: String, executable: URL = SSHClient.defaultExecutable) async -> String? {
        let host = SSHDestination.displayName(destination)
        guard let result = try? await TimedCommand.run(executable, ["-G", host], environment: ProcessInfo.processInfo.environment, timeout: .seconds(5)),
              result.succeeded else { return nil }
        return identityFile(inConfig: result.standardOutput)
    }

    public static func identityFile(inConfig text: String, home: String = NSHomeDirectory()) -> String? {
        let files = text.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("identityfile ") else { return nil }
            return String(line.dropFirst("identityfile ".count))
        }
        let existing = files.first { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) }
        guard let file = existing ?? files.first else { return nil }
        return file.hasPrefix(home + "/") ? "~" + file.dropFirst(home.count) : file
    }
}
