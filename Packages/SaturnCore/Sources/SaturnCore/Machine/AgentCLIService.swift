import Foundation

public actor AgentCLIService {
    public static let refreshAge: TimeInterval = 6 * 3600
    public static let defaultUpdateTimeout: Duration = .seconds(600)
    public static let versionTimeout: Duration = .seconds(15)
    static let outputTailLength = 600

    public typealias ChangeHandler = @Sendable ([AgentCLI]) async -> Void

    private let latest: any LatestVersionSource
    private let environment: [String: String]
    private let updateTimeout: Duration
    private let now: @Sendable () -> Date
    private let onChange: ChangeHandler
    private var entries: [AgentCLI.Provider: AgentCLI] = [:]
    private var installs: [AgentCLIInstall] = []
    private var refresh: Task<Void, Never>?

    public init(
        latest: any LatestVersionSource, environment: [String: String], updateTimeout: Duration = AgentCLIService.defaultUpdateTimeout,
        now: @escaping @Sendable () -> Date = { .now }, onChange: @escaping ChangeHandler = { _ in }
    ) {
        self.latest = latest
        self.environment = environment
        self.updateTimeout = updateTimeout
        self.now = now
        self.onChange = onChange
    }

    public var agents: [AgentCLI] {
        installs.compactMap { entries[$0.provider] }
    }

    public func list(_ installs: [AgentCLIInstall]) async -> [AgentCLI] {
        adopt(installs)
        let stale = installs.filter { isStale(entries[$0.provider]) }
        if refresh == nil, !stale.isEmpty {
            beginChecking(stale)
            refresh = Task { await self.finishChecking(stale) }
        }
        return agents
    }

    public func check(_ installs: [AgentCLIInstall]) async -> [AgentCLI] {
        adopt(installs)
        if let refresh {
            await refresh.value
            return agents
        }
        let checkable = installs.filter { entries[$0.provider]?.state != .updating }
        beginChecking(checkable)
        let task = Task { await self.finishChecking(checkable) }
        refresh = task
        await task.value
        return agents
    }

    public func update(_ providerID: String, installs: [AgentCLIInstall]) async throws -> AgentCLI {
        guard let provider = AgentCLI.Provider(rawValue: providerID) else {
            let known = AgentCLI.Provider.allCases.map(\.rawValue).joined(separator: " or ")
            throw CommandFailure(code: .invalidArguments, message: "Saturn doesn’t know an agent CLI called “\(providerID)”. Use \(known).")
        }
        guard let install = installs.first(where: { $0.provider == provider }) else {
            throw CommandFailure(code: .notFound, message: "\(provider.name) isn’t installed and signed in on this machine, so Saturn can’t update it.")
        }
        adopt(installs)
        guard entries[provider]?.state != .updating else {
            throw CommandFailure(code: .failed, message: "\(provider.name) is already updating. Wait for that update to finish.")
        }
        set(provider) { $0.state = .updating; $0.error = nil }
        await onChange(agents)
        let outcome = await Self.runUpdate(install, environment: environment, timeout: updateTimeout)
        let installed = await Self.installedVersion(install, environment: environment)
        set(provider) { entry in
            entry.installedVersion = installed.version ?? entry.installedVersion
            entry.recomputeUpdateAvailable()
            entry.checkedAt = now()
            let problem = outcome ?? installed.problem
            entry.state = problem == nil ? .idle : .failed
            entry.error = problem
        }
        await onChange(agents)
        return entries[provider]!
    }

    private func adopt(_ installs: [AgentCLIInstall]) {
        let ordered = AgentCLI.Provider.allCases.compactMap { provider in installs.first { $0.provider == provider } }
        self.installs = ordered
        let current = Set(ordered.map(\.provider))
        entries = entries.filter { current.contains($0.key) }
        for install in ordered where entries[install.provider] == nil {
            entries[install.provider] = AgentCLI(provider: install.provider)
        }
    }

    private func isStale(_ entry: AgentCLI?) -> Bool {
        guard let entry, entry.state != .checking, entry.state != .updating else { return false }
        guard let checkedAt = entry.checkedAt else { return true }
        return now().timeIntervalSince(checkedAt) >= Self.refreshAge
    }

    private func beginChecking(_ installs: [AgentCLIInstall]) {
        for install in installs { set(install.provider) { $0.state = .checking } }
    }

    private func finishChecking(_ installs: [AgentCLIInstall]) async {
        await onChange(agents)
        let results = await Self.readVersions(installs, latest: latest, environment: environment)
        for result in results {
            set(result.provider) { entry in
                entry.latestVersion = result.latest
                guard entry.state == .checking else { return }
                entry.installedVersion = result.installed.version
                entry.recomputeUpdateAvailable()
                entry.state = result.installed.problem == nil ? .idle : .failed
                entry.error = result.installed.problem
                entry.checkedAt = now()
            }
        }
        refresh = nil
        await onChange(agents)
    }

    private func set(_ provider: AgentCLI.Provider, _ change: (inout AgentCLI) -> Void) {
        guard var entry = entries[provider] else { return }
        change(&entry)
        entries[provider] = entry
    }

    struct CheckResult: Sendable {
        var provider: AgentCLI.Provider
        var installed: InstalledVersion
        var latest: String?
    }

    struct InstalledVersion: Sendable {
        var version: String?
        var problem: String?
    }

    static func readVersions(_ installs: [AgentCLIInstall], latest: any LatestVersionSource, environment: [String: String]) async -> [CheckResult] {
        await withTaskGroup(of: CheckResult.self) { group in
            for install in installs {
                group.addTask {
                    async let installed = installedVersion(install, environment: environment)
                    async let newest = latest.latestVersion(of: install.provider)
                    return CheckResult(provider: install.provider, installed: await installed, latest: await newest)
                }
            }
            var results: [CheckResult] = []
            for await result in group { results.append(result) }
            return results
        }
    }

    static func installedVersion(_ install: AgentCLIInstall, environment: [String: String]) async -> InstalledVersion {
        let name = install.provider.name
        do {
            let result = try await AgentCLIProcess.run(install.executable, ["--version"], environment: environment, timeout: versionTimeout)
            if let version = AgentCLIVersion.display(in: result.standardOutput + "\n" + result.standardError), result.succeeded {
                return InstalledVersion(version: version)
            }
            return InstalledVersion(problem: "Couldn’t read the \(name) version" + detail(of: result))
        } catch AntigravityUsageError.timedOut {
            return InstalledVersion(problem: "\(install.provider.command) --version didn’t answer within \(describe(versionTimeout)).")
        } catch {
            return InstalledVersion(problem: "Couldn’t run \(install.provider.command): \(error.localizedDescription)")
        }
    }

    static func runUpdate(_ install: AgentCLIInstall, environment: [String: String], timeout: Duration) async -> String? {
        let command = "\(install.provider.command) update"
        do {
            let result = try await AgentCLIProcess.run(install.executable, ["update"], environment: environment, timeout: timeout)
            return result.succeeded ? nil : "\(command) failed with exit code \(result.exitCode)" + detail(of: result)
        } catch AntigravityUsageError.timedOut {
            return "\(command) didn’t finish within \(describe(timeout)) and was stopped."
        } catch {
            return "Couldn’t run \(command): \(error.localizedDescription)"
        }
    }

    static func detail(of result: CommandResult) -> String {
        let tail = outputTail(result.standardOutput + "\n" + result.standardError)
        return tail.isEmpty ? "." : ": \(tail)"
    }

    static func outputTail(_ output: String) -> String {
        let plain = output.replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "")
        let lines = plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let text = lines.suffix(6).joined(separator: "\n")
        return text.count > outputTailLength ? "…" + String(text.suffix(outputTailLength)) : text
    }

    static func describe(_ duration: Duration) -> String {
        let seconds = Int(duration.components.seconds)
        if seconds >= 60, seconds % 60 == 0 { return seconds == 60 ? "1 minute" : "\(seconds / 60) minutes" }
        return seconds == 1 ? "1 second" : "\(seconds) seconds"
    }
}
