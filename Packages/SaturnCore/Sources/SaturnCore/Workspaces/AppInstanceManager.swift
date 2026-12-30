import Darwin
import Foundation
import Observation

public enum AppInstanceState: String, Codable, Sendable, Hashable {
    case starting
    case running
    case stopped
    case failed
}

public struct AppInstance: Codable, Sendable, Hashable {
    public var projectId: Int64
    public var name: String
    public var command: String
    public var directory: String
    public var branch: String?
    public var state: AppInstanceState
    public var ports: [Int]
    public var startedAt: Date?
    public var exitCode: Int32?
    public var error: String?
    public var framework: String?
    public var memoryBytes: Int64?
    public var lastLog: AppLogLine?

    public init(projectId: Int64, name: String, command: String, directory: String, branch: String? = nil, state: AppInstanceState, ports: [Int] = [], startedAt: Date? = nil, exitCode: Int32? = nil, error: String? = nil, framework: String? = nil, memoryBytes: Int64? = nil, lastLog: AppLogLine? = nil) {
        self.projectId = projectId
        self.name = name
        self.command = command
        self.directory = directory
        self.branch = branch
        self.state = state
        self.ports = ports
        self.startedAt = startedAt
        self.exitCode = exitCode
        self.error = error
        self.framework = framework
        self.memoryBytes = memoryBytes
        self.lastLog = lastLog
    }

    public var isActive: Bool { state == .starting || state == .running }

    var withoutLiveDetails: AppInstance {
        var instance = self
        instance.memoryBytes = nil
        instance.lastLog = nil
        return instance
    }
}

public struct AppLogLine: Codable, Sendable, Hashable {
    public var date: Date
    public var text: String
    public var isError: Bool

    public init(date: Date, text: String, isError: Bool) {
        self.date = date
        self.text = text
        self.isError = isError
    }
}

public enum AppInstanceError: LocalizedError, Equatable {
    case missingName
    case missingCommand
    case alreadyRunning(String)
    case unknown(String)
    case nothingToRestart(String)

    public var errorDescription: String? {
        switch self {
        case .missingName: "Give the app a name."
        case .missingCommand: "There’s no command to run. Pass one, or set the project’s run command in its settings."
        case .alreadyRunning(let name): "An app named “\(name)” is already running. Stop it first or pick another name."
        case .unknown(let name): "There’s no app named “\(name)”."
        case .nothingToRestart(let name): "No app named \(name)"
        }
    }
}

@MainActor
public final class AppInstanceManager {
    public static let defaultLogLimit = 200

    struct Key: Hashable {
        let projectId: Int64
        let name: String
    }

    final class Entry {
        let runner: AppRunner
        let log: ActivityLog
        let command: String
        let directory: URL
        let port: Int?
        let framework: String?
        let order: Int
        let redactor: OutputRedactor

        init(runner: AppRunner, log: ActivityLog, command: String, directory: URL, port: Int?, framework: String?, order: Int, redactor: OutputRedactor) {
            self.runner = runner
            self.log = log
            self.command = command
            self.directory = directory
            self.port = port
            self.framework = framework
            self.order = order
            self.redactor = redactor
        }
    }

    public var onChange: (@MainActor (Int64, [AppInstance]) -> Void)?
    public var environment: [String: String]
    public var projectEnvironment: (any ProjectEnvironmentStore)?
    public var killGracePeriod: Duration
    public var portWait: Duration
    public var portPollInterval: Duration
    public var memorySampleInterval: Duration
    public var detailPublishInterval: Duration

    private var entries: [Key: Entry] = [:]
    private var published: [Int64: [AppInstance]] = [:]
    private var publishedAt: [Int64: ContinuousClock.Instant] = [:]
    private var pendingPublishes: [Int64: Task<Void, Never>] = [:]
    private var nextOrder = 0

    public init(
        environment: [String: String],
        killGracePeriod: Duration = .seconds(5),
        portWait: Duration = .seconds(30),
        portPollInterval: Duration = .seconds(1),
        memorySampleInterval: Duration = .seconds(5),
        detailPublishInterval: Duration = .seconds(1)
    ) {
        self.environment = AppRunner.environment(from: environment)
        self.killGracePeriod = killGracePeriod
        self.portWait = portWait
        self.portPollInterval = portPollInterval
        self.memorySampleInterval = memorySampleInterval
        self.detailPublishInterval = detailPublishInterval
    }

    public func instances(projectId: Int64) -> [AppInstance] {
        entries
            .filter { $0.key.projectId == projectId }
            .sorted { $0.value.order < $1.value.order }
            .map { instance(for: $0.key, $0.value) }
    }

    public func instance(projectId: Int64, name: String) -> AppInstance? {
        let key = Key(projectId: projectId, name: name)
        return entries[key].map { instance(for: key, $0) }
    }

    @discardableResult
    public func start(projectId: Int64, name: String, command: String, directory: URL, branch: String, port: Int?) async throws -> AppInstance {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AppInstanceError.missingName }
        guard !command.isEmpty else { throw AppInstanceError.missingCommand }
        let key = Key(projectId: projectId, name: name)
        if let existing = entries[key], existing.runner.state.isActive { throw AppInstanceError.alreadyRunning(name) }
        let log = ActivityLog()
        let variables = (try projectEnvironment?.variables(projectId: projectId)) ?? [:]
        let runner = AppRunner(projectId: projectId, log: log, environment: environment.merging(variables) { _, project in project }, killGracePeriod: killGracePeriod, portWait: portWait, portPollInterval: portPollInterval, memorySampleInterval: memorySampleInterval)
        let order = entries[key]?.order ?? nextOrder
        nextOrder += 1
        let entry = Entry(runner: runner, log: log, command: command, directory: directory, port: port, framework: AppFramework.detect(command: command, directory: directory), order: order, redactor: OutputRedactor(values: variables))
        entries[key] = entry
        await runner.start(command: command, label: name, in: directory, branch: branch, port: port)
        observe(key, runner)
        publish(projectId)
        return instance(for: key, entry)
    }

    @discardableResult
    public func stop(projectId: Int64, name: String) async throws -> AppInstance {
        let key = Key(projectId: projectId, name: name)
        guard let entry = entries[key] else { throw AppInstanceError.unknown(name) }
        await entry.runner.stop()
        publish(projectId)
        return instance(for: key, entry)
    }

    @discardableResult
    public func restart(projectId: Int64, name: String, branch: String? = nil) async throws -> AppInstance {
        guard let entry = entries[Key(projectId: projectId, name: name)] else { throw AppInstanceError.nothingToRestart(name) }
        await entry.runner.stop()
        return try await start(projectId: projectId, name: name, command: entry.command, directory: entry.directory, branch: branch ?? entry.runner.branch ?? "", port: entry.port)
    }

    public func forgetInactive(projectId: Int64) {
        let inactive = entries.filter { $0.key.projectId == projectId && !$0.value.runner.state.isActive }.keys
        guard !inactive.isEmpty else { return }
        inactive.forEach { entries[$0] = nil }
        publish(projectId)
    }

    public func logs(projectId: Int64, name: String, limit: Int? = nil) throws -> [AppLogLine] {
        guard let entry = entries[Key(projectId: projectId, name: name)] else { throw AppInstanceError.unknown(name) }
        let lines = entry.log.entries.map { logLine($0, entry.redactor) }
        let limit = max(0, limit ?? Self.defaultLogLimit)
        return Array(lines.suffix(limit))
    }

    public func stopAll() async {
        let runners = entries.values.map(\.runner).filter(\.isActive)
        await withTaskGroup(of: Void.self) { group in
            for runner in runners {
                group.addTask { await runner.stop() }
            }
        }
        for projectId in Set(entries.keys.map(\.projectId)) { publish(projectId) }
    }

    func processGroup(projectId: Int64, name: String) -> pid_t? {
        entries[Key(projectId: projectId, name: name)]?.runner.processGroup
    }

    private func observe(_ key: Key, _ runner: AppRunner) {
        withObservationTracking {
            _ = (runner.state, runner.memoryBytes, runner.lastOutput)
        } onChange: { [weak self, weak runner] in
            Task { @MainActor [weak self, weak runner] in
                guard let self, let runner, self.entries[key]?.runner === runner else { return }
                self.observe(key, runner)
                self.publish(key.projectId)
            }
        }
    }

    private func publish(_ projectId: Int64) {
        let current = instances(projectId: projectId)
        let previous = published[projectId]
        guard previous != current else { return }
        let onlyDetailsChanged = previous?.map(\.withoutLiveDetails) == current.map(\.withoutLiveDetails)
        if onlyDetailsChanged, let next = publishedAt[projectId]?.advanced(by: detailPublishInterval), next > .now {
            schedulePublish(projectId, at: next)
            return
        }
        pendingPublishes.removeValue(forKey: projectId)?.cancel()
        published[projectId] = current
        publishedAt[projectId] = .now
        onChange?(projectId, current)
    }

    private func schedulePublish(_ projectId: Int64, at instant: ContinuousClock.Instant) {
        guard pendingPublishes[projectId] == nil else { return }
        pendingPublishes[projectId] = Task { [weak self] in
            try? await Task.sleep(until: instant, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            self.pendingPublishes[projectId] = nil
            self.publish(projectId)
        }
    }

    private func logLine(_ entry: LogEntry, _ redactor: OutputRedactor) -> AppLogLine {
        AppLogLine(date: entry.date, text: redactor.redact(entry.message), isError: entry.level == .error)
    }

    private func instance(for key: Key, _ entry: Entry) -> AppInstance {
        let runner = entry.runner
        var instance = AppInstance(projectId: key.projectId, name: key.name, command: entry.command, directory: entry.directory.path, branch: runner.branch, state: .stopped, startedAt: runner.startedAt, framework: entry.framework, memoryBytes: runner.memoryBytes, lastLog: runner.lastOutput.map { logLine($0, entry.redactor) })
        switch runner.state {
        case .idle:
            instance.state = .stopped
        case .starting:
            instance.state = .starting
        case .running(let ports, _):
            instance.state = .running
            instance.ports = ports
        case .stopped(let code):
            instance.exitCode = code
            if let code, code != 0 {
                instance.state = .failed
                instance.error = "Exited with code \(code)."
            } else {
                instance.state = .stopped
            }
        case .failed(let message):
            instance.state = .failed
            instance.error = entry.redactor.redact(message)
        }
        return instance
    }
}
